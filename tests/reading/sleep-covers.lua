-- run-host:
-- covers: patches/2-sleep-screen-crop.lua patches/FernSleepCovers.lua patches/FernAiSides.lua
-- covers: patches/FernStorytellerCover.lua
-- tier: everyday
-- Sleep screen covers prepared ahead (FernSleepCovers.lua): a kept picture shows exactly what drawing it at sleep
-- shows, and only when it still matches; sleep does nothing but look for it; pictures are made one at a time in a
-- child process, while the Kobo is idle; storage stays within its limit. Children, files and drawing are real, on
-- a small screen. Compression, reading a cover's file and the Kobo's clock are stand-ins.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local folder = T.folder()
local HOME, CACHE = folder .. "/books", folder .. "/cache/fern-sleep-covers/"
local k = T.koreader{ settings = {
    screensaver_type = "cover", screensaver_show_message = false, lastfile = HOME .. "/a.epub", home_dir = HOME,
    screensaver_stretch_images = false, legacy_image_scaling = true,
} }
T.use("widgets")
T.module("ui/network/networklistener", {})
local P = T.use("process")
local ffi, BB, prefs = require("ffi"), require("ffi/blitbuffer"), k.settings
local Util, lfs, UI = require("ffi/util"), require("libs/libkoreader-lfs"), k.ui.manager
UI.event_hook = require("ui/hook_container"):new()
local W, H = 79, 105
local sw, sh, rotation = W, H, 0
function k.screen.getWidth() return sw end
function k.screen.getHeight() return sh end
function k.screen.getRotationMode() return rotation end
local warnings = {}
require("logger").warn = function(...) warnings[#warnings + 1] = table.concat({ tostring((...)), tostring((select(2, ...))) }, " ") end

-- ── Files ───────────────────────────────────────────────────────────────
local times, folders, free = {}, { [HOME] = true }, 1e12
local count = { list = 0, open = 0, write = 0, fork = 0, read = 0 } -- what the process at hand did
local open = io.open
function io.open(path, mode)
    if path:sub(1, #folder) == folder then
        count.open = count.open + 1
        if mode and mode:find("w") then count.write = count.write + 1 end
    end
    return open(path, mode)
end
local function run(command) assert(T.run(command), command) end
local function read(path)
    local file = open(path, "rb")
    if not file then return end
    local text = file:read("*a")
    file:close()
    return text
end
local function write(path, text)
    local file = assert(open(path, "wb"))
    file:write(text)
    file:close()
    times[path] = (times[path] or 1000) + 10
end
lfs.attributes = function(path, field)
    local found
    if folders[path] then found = { mode = "directory", modification = 1 }
    else
        local file = open(path, "rb")
        if file and file:read(0) then found = { mode = "file", modification = times[path] or 1, size = file:seek("end") } end
        if file then file:close() end
    end
    if field then return found and found[field] end
    return found
end
lfs.dir = function(path)
    count.list = count.list + 1
    local listing = io.popen("ls -a " .. T.quote(path) .. " 2>/dev/null")
    local text = listing:read("*a")
    listing:close()
    if not text:find("^%.\n") then error("cannot open " .. path .. ": No such file or directory") end -- as the real one
    return text:gmatch("[^\n]+")
end
lfs.touch = function(path) times[path] = 5000 end
require("util").makePath = function(path)
    local there = open(path)
    if there then return there:close() end
    return T.run("mkdir -p " .. T.quote(path))
end
require("datastorage").getDataDir = function() return folder end
run("mkdir -p " .. T.quote(HOME) .. " " .. T.quote(CACHE))
local notes = 0
function os.tmpname()
    notes = notes + 1
    return folder .. "/note" .. notes
end
Util.df = function() return 1e12, free end
for _, name in ipairs({ "isSubProcessDone", "terminateSubProcess" }) do Util[name] = P[name] end
local main = ffi.C.getpid()
local CHILD_READ = folder .. "/read-by-child" -- there once a child has read a cover
local waiting -- a child waits here before it reads a cover, so that a test can act meanwhile
local child
Util.runInSubProcess = function(fn)
    count.fork = count.fork + 1
    child = P.runInSubProcess(fn)
    return child
end
local C = ffi.C
T.module("ffi/zstd", {
    zstd_compress = function(data, size)
        local copy = C.malloc(size)
        ffi.copy(copy, data, size)
        return copy, size
    end,
    zstd_uncompress = function(data, size)
        if ffi.string(data, 4) == "bad!" then error("not compressed") end
        local copy = C.malloc(size)
        ffi.copy(copy, data, size)
        return copy, size
    end,
})

-- ── Books and covers ────────────────────────────────────────────────────
-- A cover file or a book holds "width height bytes seed": what its cover looks like.
local reads = {} -- the covers read in this process, in order
local function drawn(text)
    local w, h, bytes, seed = (text or ""):match("(%d+) (%d+) (%d) (%d+)")
    if not w then return end
    w, h, bytes, seed = tonumber(w), tonumber(h), tonumber(bytes), tonumber(seed)
    local bb = BB.new(w, h, bytes == 4 and BB.TYPE_BBRGB32 or BB.TYPE_BB8)
    local px, stride = ffi.cast("uint8_t*", bb.data), tonumber(bb.stride)
    for y = 0, h - 1 do
        for x = 0, w * bytes - 1 do px[y * stride + x] = bytes == 4 and x % 4 == 3 and 255 or (x * 7 + y * 5 + seed * 31) % 256 end
    end
    return bb
end
local function readCover(path)
    count.read = count.read + 1
    reads[#reads + 1] = path
    if ffi.C.getpid() ~= main then write(CHILD_READ, path) end
    while waiting and ffi.C.getpid() ~= main and read(waiting) do P.usleep(1000) end
    if read(path) == "broken" then error("broken cover") end
    return drawn(read(path))
end
package.loaded["ui/renderimage"] = nil
local RenderImage = require("ui/renderimage")
function RenderImage:renderImageFile(path) return readCover(path) end
local LuaSettings = require("luasettings")
local books = {}
local function settingsOf(path)
    books[path] = books[path] or LuaSettings:wrap({})
    return books[path]
end
T.module("ui/widget/booklist", { hasBookBeenOpened = function(path) return books[path] ~= nil end, getDocSettings = settingsOf })
local custom = {}
T.module("docsettings", { findCustomCoverFile = function(_, path) return custom[path] end })
T.module("version", { rev = "v1", getCurrentRevision = function(self) return self.rev end })
local providers = { epub = "crengine", pdf = "mupdf" }
local Registry = T.module("document/documentregistry", { registry = { [HOME .. "/a.epub"] = "open in Fern" },
    isImageFile = function(_, path) return path:find("%.png$") ~= nil end,
    hasProvider = function(_, path) return providers[path:match("%w+$")] ~= nil or path:find("%.png$") ~= nil end,
    getProvider = function(_, path) return { provider = providers[path:match("%w+$")] } end })
T.module("document/credocument", { engineInit = function() -- a file stands for the folder it fills
    return { initCache = function(path) write(path, "layout") end }
end })
Util.purgeDir = os.remove
-- A picture is on storage before it gets its name: else a dead battery could leave an empty one under that name.
local fsync, rename, synced = Util.fsyncOpenedFile, os.rename, false
Util.fsyncOpenedFile = function(file)
    synced = fsync(file)
    return synced
end
function os.rename(from, to)
    if from:sub(-4) == ".new" then check(synced, "a picture is written to storage before it gets its name") end
    return rename(from, to)
end
T.module("readhistory", { hist = {} })
local BookInfo = T.module("apps/filemanager/filemanagerbookinfo", {})
function BookInfo:getCoverImage(document, file)
    local Storyteller = package.loaded.fern_storyteller_cover
    if Storyteller then Storyteller.wantFull(file) end -- as FernStorytellerCover.render does
    if ffi.C.getpid() ~= main then check(not next(Registry.registry), "a child opens the file itself, not Fern's open book") end
    return readCover(custom[file] or file or document.file)
end
local A, B = HOME .. "/a.epub", HOME .. "/b.epub"
write(A, "75 120 4 1")
write(B, "75 120 4 2")
settingsOf(A)
local reader = { bookinfo = setmetatable({}, { __index = BookInfo }), document = { file = A, provider = "crengine" }, doc_settings = books[A] }
local Reader = T.module("apps/reader/readerui", { instance = reader })
local manager = { bookinfo = setmetatable({}, { __index = BookInfo }) }
T.module("apps/filemanager/filemanager", { instance = manager })
local power, charging = k.device.getPowerDevice(), false
function power:isCharging() return charging end

-- ── The patch, sleep and idle time ──────────────────────────────────────
local SleepScreen = require("ui/screensaver")
local stock_setup = SleepScreen.setup
local Crop
local function startFern()
    k.ui.reset()
    UI.event_hook = require("ui/hook_container"):new()
    SleepScreen.setup = stock_setup
    T.patch("2-sleep-screen-crop")
    Crop = package.loaded.fern_sleep_crop
end
startFern()
Crop.setMode("never")
local function clear() run("rm -f " .. T.quote(CACHE) .. "*") end
local function fresh() clear(); startFern() end
local function files()
    local list = {}
    for name in lfs.dir(CACHE) do if name:sub(1, 1) ~= "." then list[#list + 1] = name end end
    table.sort(list)
    return list
end
local function kept(file) return CACHE .. require("ffi/sha2").md5(file) .. ".cover" end
local function touch()
    UI.event_hook:execute("InputEvent")
end
-- Seconds without a touch, or until `forks` children started. Each gets the real time it needs.
local function idle(seconds, forks)
    local before, left = count.fork, (seconds or 60) * 2
    while left > 0 and (not forks or count.fork - before < forks) do
        k.ui.advance(0.5)
        left = left - 1
        while child and not waiting and not P.isSubProcessDone(child) do P.usleep(200) end
        if #UI._task_queue == 0 then break end
    end
end
-- What reaches the screen at sleep, drawn by KOReader's own widget as Screensaver:show() asks it to.
package.loaded["ui/widget/imagewidget"] = nil
local ImageWidget = require("ui/widget/imagewidget")
local function onScreen(image)
    local options = { image = image, image_disposable = true, width = W, height = H,
        scale_factor = G_reader_settings:isFalse("screensaver_stretch_images") and 0 or nil,
        stretch_limit_percentage = prefs.screensaver_stretch_limit_percentage }
    if prefs.screensaver_rotate_auto_for_best_fit then
        options.rotation_angle = rotation == 3 and 180 or 0
        if image:getWidth() >= image:getHeight() then options.rotation_angle = options.rotation_angle + 90 end
    end
    local screen, widget = BB.new(W, H, BB.TYPE_BBRGB32), ImageWidget:new(options)
    screen:fill(BB.COLOR_WHITE)
    widget:paintTo(screen, 0, 0)
    local pixels = ffi.string(screen.data, tonumber(screen.stride) * H)
    widget:free()
    screen:free()
    return pixels
end
-- One sleep: the pixels, and whether the cover had to be read for them.
local function sleep(event)
    SleepScreen:cleanup()
    count.read = 0
    SleepScreen:setup(event)
    local image = SleepScreen.image
    return image and onScreen(image), count.read > 0, SleepScreen.screensaver_type
end
local function wake() SleepScreen:cleanup(); k.device.screen_saver_mode = false end

-- ── The same pixels, for every choice ───────────────────────────────────
local FILLS = { "black", "white", "color", "blur", "blurdim", "stretch", "mirror", "fadeblack", "fadewhite" }
-- Draws at sleep first, prepares, and sleeps again.
local function compare(what)
    local want, was_read = sleep()
    check(was_read, what .. ": drawn at sleep before a picture is ready")
    wake()
    touch()
    idle(12, 1)
    idle(2)
    local got, again = sleep()
    wake()
    check(not again, what .. ": the kept picture is used")
    return check(got == want, what .. ": the same pixels")
end
for _, turned in ipairs({ false, true }) do
    if turned then sw, sh, rotation = H, W, 1 end
    for _, mode in ipairs({ "home", "always", "never" }) do
        for _, forced in ipairs({ false, true }) do
            for _, shadow in ipairs({ false, true }) do
                for number, fill in ipairs(FILLS) do
                    Crop.setMode(mode)
                    Crop.setForced(books[A], forced)
                    Crop.setShadow(shadow)
                    Crop.setFill(fill)
                    -- A cover with space beside it, one with space above and below (gray), one Match Home crops.
                    write(A, ({ "60 120 4 ", "90 70 1 ", "62 94 4 " })[number % 3 + 1] .. number)
                    compare(("%s, %s%s, %s%s"):format(turned and "sideways" or "upright", mode, forced and ", this book always" or "",
                        fill, shadow and ", shadow" or ""))
                end
            end
        end
    end
end
Crop.setForced(books[A], false)
Crop.setMode("never")
-- KOReader's own fit, and its turn for a wide cover.
for _, case in ipairs({ { "the screen's own shape, larger", "158 210 4 1" }, { "the screen's own size", "79 105 4 1" },
        { "stretched", "75 120 4 1", stretch = true }, { "stretched within the limit", "75 105 1 1", stretch = true, limit = 8 },
        { "past the stretch limit", "75 120 4 1", stretch = true, limit = 8 },
        { "a wide cover, turned", "120 75 4 1", turn = true }, { "a tall cover, not turned", "75 120 4 1", turn = true },
        { "a wide cover on a screen upside down", "120 75 4 1", turn = true, rotation = 3 } }) do
    write(A, case[2])
    sw, sh, rotation = W, H, case.rotation or 0
    prefs.screensaver_stretch_images, prefs.screensaver_stretch_limit_percentage = case.stretch or false, case.limit
    prefs.screensaver_rotate_auto_for_best_fit = case.turn or false
    compare(case[1])
end
prefs.screensaver_stretch_images, prefs.screensaver_stretch_limit_percentage = false, nil
-- A cover that fills the screen by itself while covers are turned: KOReader's turn comes before its scaling.
write(A, "158 210 4 1")
prefs.screensaver_rotate_auto_for_best_fit, rotation = true, 0
clear(); touch(); idle()
local _pixels, was_read = sleep()
check(was_read, "turned covers that fill the screen: drawn at sleep")
wake()
prefs.screensaver_rotate_auto_for_best_fit = false
eq(#warnings, 0, "no warning")

-- ── Only a picture that still matches ───────────────────────────────────
write(A, "60 120 4 1")
Crop.setFill("blur")
Crop.setShadow(false)
local function prepared()
    touch()
    idle()
    local _, drawn_again = sleep()
    wake()
    return not drawn_again
end
check(prepared(), "a picture is ready")
local function stale(what, change, back)
    change()
    local want = sleep()
    local _, drawn_again = sleep()
    wake()
    check(drawn_again, what .. ": the old picture is not shown")
    check(want ~= nil, what .. ": the cover is drawn at sleep, as before")
    check(prepared(), what .. ": a new picture is made")
    local got, still = sleep()
    wake()
    check(not still and got == want, what .. ": and is the right one")
    if back then back() end
    check(prepared(), what .. ": made again for the choice before")
end
stale("another cover", function() write(A, "60 120 4 9") end)
stale("a changed cover of the same size", function() write(A, "60 120 4 8") end)
stale("Around the cover", function() Crop.setFill("mirror") end, function() Crop.setFill("blur") end)
stale("Cropping", function() Crop.setMode("always") end, function() Crop.setMode("never") end)
stale("Cover crop tolerance", function() Crop.setMode("home"); prefs.library_grid_crop_tolerance = 25 end,
    function() Crop.setMode("never"); prefs.library_grid_crop_tolerance = nil end)
stale("Cover shadow", function() Crop.setShadow(true) end, function() Crop.setShadow(false) end)
stale("Blend sides", function() Crop.setBlend(20) end, function() Crop.setBlend(10) end)
stale("Blur", function() Crop.setBlur(200) end, function() Crop.setBlur(100) end)
stale("Always crop this book", function() Crop.setForced(books[A], true) end, function() Crop.setForced(books[A], false) end)
stale("stretching", function() prefs.screensaver_stretch_images = true end, function() prefs.screensaver_stretch_images = false end)
stale("Rotate cover for best fit", function() write(A, "120 60 4 3"); prefs.screensaver_rotate_auto_for_best_fit = true end,
    function() write(A, "60 120 4 1"); prefs.screensaver_rotate_auto_for_best_fit = false end)
stale("the drawing's version", function() Crop.VERSION = Crop.VERSION + 1 end, function() Crop.VERSION = Crop.VERSION - 1 end)
local color = k.screen.isColorEnabled()
stale("the screen's color", function() k.screen.isColorEnabled = function() return not color end end,
    function() k.screen.isColorEnabled = function() return color end end)
stale("KOReader's version", function() require("version").rev = "v2" end)
stale("a cover of the reader's own", function() write(folder .. "/own.jpg", "60 120 4 5"); custom[A] = folder .. "/own.jpg" end,
    function() custom[A] = nil end)
local small_w, small_h = W, H
stale("another screen", function() W, H = 90, 120; sw, sh = W, H end, function() W, H = small_w, small_h; sw, sh = W, H end)
-- The Sleep screen is upright however the book is held, so a turn leaves the picture as good as it was.
count.fork = 0
sw, sh, rotation = H, W, 1
check(prepared() and count.fork == 0, "turning the Kobo makes no new picture of an EPUB's cover")
sw, sh, rotation = W, H, 0
-- KOReader draws a PDF's first page for the screen as it is turned.
local PDF = HOME .. "/c.pdf"
write(PDF, "60 120 4 4")
prefs.lastfile, reader.document = PDF, { file = PDF, provider = "mupdf", configurable = {}, render_mode = 0, reflowable_font_size = 22 }
check(prepared(), "a PDF's picture is ready")
sw, sh, rotation = H, W, 1
local _, drawn_again = sleep(); wake()
check(drawn_again, "turned, a PDF's picture no longer counts")
sw, sh, rotation = W, H, 0
check(prepared(), "a PDF's picture is ready again")
reader.document.configurable.background_cleanup = 1
_, drawn_again = sleep(); wake()
check(drawn_again, "an open PDF with page settings of its own is drawn at sleep")
reader.document.configurable.background_cleanup, reader.document.is_reflowable = nil, true
_, drawn_again = sleep(); wake()
check(drawn_again, "so is an open text file, which has the reader's font size")
Reader.instance = nil
check(prepared(), "a closed one has a picture")
settingsOf(PDF):saveSetting("kopt_font_size", 1.5)
_, drawn_again = sleep(); wake()
check(drawn_again, "until its saved font size changes")
books[PDF], Reader.instance = nil, reader
prefs.lastfile, reader.document = A, { file = A, provider = "crengine" }

-- Damaged files.
check(prepared(), "ready again")
local whole = read(kept(A))
local want = sleep(); wake()
for what, text in pairs({ ["an empty file"] = "", ["half a file"] = whole:sub(1, #whole / 2), ["one byte short"] = whole:sub(1, -2),
        ["one byte too long"] = whole .. "x", ["another file"] = "GIF89a", ["only a first line"] = whole:match("[^\n]*\n"),
        ["pixels that do not unpack"] = whole:sub(1, #whole - 79 * 105 * 4) .. "bad!" .. whole:sub(#whole - 79 * 105 * 4 + 5) }) do
    write(kept(A), text)
    local got
    got, drawn_again = sleep(); wake()
    check(drawn_again and got == want, what .. ": the cover is drawn at sleep")
end
write(kept(B), whole)
prefs.lastfile, Reader.instance = B, nil
_, drawn_again = sleep(); wake()
check(drawn_again, "a picture of another book is not shown")
prefs.lastfile, Reader.instance = A, reader
fresh()

-- ── What sleep does ─────────────────────────────────────────────────────
check(prepared(), "ready for sleep")
for _, ready in ipairs({ true, false }) do
    if not ready then fresh() end
    touch() -- a timer is waiting
    local what = ready and "sleep with a picture" or "sleep without one"
    count = { list = 0, open = 0, write = 0, fork = 0, read = 0 }
    sleep()
    eq(count.open, 1, what .. ": one file is looked at")
    eq(count.write + count.list + count.fork, 0, what .. ": nothing is written, listed or started")
    eq(count.read, ready and 0 or 1, what .. ": the cover is read only when there is no picture")
    eq(#UI._task_queue, 0, what .. ": no timer is left")
    k.device.screen_saver_mode = true
    touch()
    idle(60)
    eq(count.fork + #UI._task_queue, 0, what .. ": and none starts while the Kobo sleeps")
    wake()
end
eq(rawget(reader.bookinfo, "getCoverImage"), nil, "KOReader's own way to a cover is back")

-- Every other Sleep screen, and power off, as KOReader does them.
check(prepared(), "ready once more")
for what, case in pairs({ ["power off"] = { event = "poweroff" }, ["restart"] = { event = "reboot" },
        ["a chosen cover"] = { kind = "document_cover" } }) do
    prefs.screensaver_type, prefs.screensaver_document_cover = case.kind or "cover", A
    _, drawn_again = sleep(case.event); wake()
    check(drawn_again, what .. ": KOReader reads the cover itself")
end
for _, kind in ipairs({ "disable", "random_image", "readingprogress", "bookstatus" }) do
    fresh()
    prefs.screensaver_type, count.fork = kind, 0
    touch(); idle()
    eq(count.fork, 0, kind .. ": nothing is prepared")
    count.open = 0
    sleep(); wake()
    eq(count.open, 0, kind .. ": nothing is looked for")
end
prefs.screensaver_type = "cover"
check(prepared(), "ready again for a book cover")
books[A]:makeTrue("exclude_screensaver")
local shown, _read, kind = sleep(); wake()
check(not shown and kind == "random_image", "a book kept off the Sleep screen stays off it")
books[A]:delSetting("exclude_screensaver")

-- A preview with no cover must not use up the next picture in the folder.
do
    local pictures = folder .. "/pictures"
    run("mkdir " .. T.quote(pictures))
    write(pictures .. "/1.png", "75 120 4 1")
    write(pictures .. "/2.png", "75 120 4 2")
    books[A]:saveSetting("summary", { status = "complete" })
    prefs.screensaver_exclude_finished_books = true
    prefs.screensaver_dir, prefs.screensaver_cycle_images_alphabetically = pictures, true
    for _, initial in ipairs({ false, 1 }) do
        prefs.screensaver_cycle_index = initial or nil
        local bitmap, reason = Crop.source()
        check(not bitmap and reason == "none", "the preview has no cover to display")
        eq(prefs.screensaver_cycle_index, initial or nil, "one preview preserves the next picture")
        sleep()
        eq(SleepScreen.image_file, pictures .. (initial and "/2.png" or "/1.png"), "sleep shows the next picture")
        wake()
        prefs.screensaver_cycle_index = initial or nil
        for _ = 1, 2 do Crop.source() end
        eq(prefs.screensaver_cycle_index, initial or nil, "repeated previews preserve the index")
    end
    books[A]:delSetting("summary")
    prefs.screensaver_exclude_finished_books, prefs.screensaver_dir = nil, nil
    prefs.screensaver_cycle_images_alphabetically, prefs.screensaver_cycle_index = nil, nil
end

-- ── When pictures are made ──────────────────────────────────────────────
fresh()
count.fork = 0
touch()
k.ui.advance(9)
eq(count.fork, 0, "nothing starts within 10 seconds of a touch")
touch()
k.ui.advance(9)
eq(count.fork, 0, "each touch starts them again")
idle(2, 1)
eq(count.fork, 1, "then one child starts")
idle()
eq(#files(), 1, "and makes one picture")
eq(count.fork, 1, "the open book's, without looking further")
check(not read(CACHE .. "layout"), "the page layout made for it is gone")
eq(#UI._task_queue, 0, "nothing is left to wake the Kobo for")
touch(); idle()
eq(count.fork, 1, "a picture that is ready is not made again")
startFern()
idle()
eq(count.fork, 1, "nor after a restart")
eq(times[kept(A)], 5000, "but then counts as used")

-- A child that is held up: what ends it.
local GATE = folder .. "/gate"
local function begin()
    fresh()
    write(GATE, "x")
    waiting = GATE
    touch()
    idle(15, 1)
    P.usleep(30000)
    check(#files() <= 1 and not lfs.attributes(kept(A)), "a child is at work")
end
local function ended(what)
    run("rm -f " .. T.quote(GATE))
    P.usleep(60000)
    check(not lfs.attributes(kept(A)), what .. " ends it at once")
    waiting = nil
end
begin()
touch()
ended("a touch")
idle()
check(lfs.attributes(kept(A)), "and it is made later")
begin()
count = { list = 0, open = 0, write = 0, fork = 0, read = 0 }
sleep()
eq(#UI._task_queue, 0, "sleep leaves no timer")
ended("sleep")
wake()
touch(); idle()
check(lfs.attributes(kept(A)), "after waking it goes on")
for what, player in pairs({
    ["narration"] = { audiobook = { media_sync = { isPlaying = function() return true end } } },
    ["a recording"] = { audiobook = { media_engine = { isPlaying = function() return true end } } },
    ["text-to-speech"] = { audiobook = { sync_controller = { isPlaying = function() return true end } } },
    ["narration about to start"] = { audiobook = { isNarrationStartPending = function() return true end } },
    ["a sync of the position"] = { storytellersync = { engine = { is_syncing = true } } },
    ["laying out the book"] = { rolling = { _stepRerenderingAutomation = function() end } },
}) do
    begin()
    for name, value in pairs(player) do reader[name] = value end
    idle(1)
    ended(what)
    count.fork = 0
    idle(40)
    eq(count.fork, 0, what .. " keeps the next one from starting")
    for name in pairs(player) do reader[name] = nil end
    idle(40)
    check(lfs.attributes(kept(A)), what .. ": made once that is over, without a touch")
end
for name, module in pairs({ storyteller_home_working = function() return true end,
        bookinfomanager = { isExtractingInBackground = function() return true end } }) do
    fresh()
    package.loaded[name], count.fork = module, 0
    touch(); idle(40)
    eq(count.fork, 0, name .. ": nothing starts")
    package.loaded[name] = nil
    idle(40)
    check(lfs.attributes(kept(A)), name .. ": made afterwards")
end

-- A charging pass can have more files than LuaJIT can return from unpack.
do
    local third = HOME .. "/third.epub"
    write(third, "75 120 4 3")
    local attrs, listdir = lfs.attributes, lfs.dir
    lfs.dir = function(path)
        if path ~= HOME then return listdir(path) end
        local i = 0
        return function()
            i = i + 1
            if i == 1 then return "b.epub" end
            if i == 2 then return "third.epub" end
            if i <= 8100 then return "virtual-" .. i .. ".epub" end
        end
    end
    lfs.attributes = function(path, field)
        if path:match("/virtual%-%d+%.epub$") then
            local data = { mode = "file", modification = 1, size = 4 }
            if field then return data[field] end
            return data
        end
        return attrs(path, field)
    end
    fresh()
    touch(); idle(45)
    check(read(kept(A)) and not read(kept(B)), "on battery only the current book is prepared")
    charging = true
    touch(); idle(45, 2)
    charging = false
    idle(45)
    check(read(kept(B)) and read(kept(third)), "two charging workers use the same large list")
    eq(#files(), 3, "unplugging stops the large pass")
    lfs.attributes, lfs.dir = attrs, listdir
    os.remove(third)
    fresh()
end

-- ── Downloads, then the library ─────────────────────────────────────────
local originals = {}
for number, name in ipairs({ "b.epub", "new.epub", "old.epub", "deep/d.epub", ".hidden/x.epub", "picture.png", "notes.txt", "none.epub" }) do
    run("mkdir -p " .. T.quote((HOME .. "/" .. name):match("(.*)/")))
    write(HOME .. "/" .. name, name == "none.epub" and "no cover" or "60 120 4 " .. number)
    originals[HOME .. "/" .. name] = true
end
folders[HOME .. "/deep"], folders[HOME .. "/.hidden"] = true, true
for path in pairs(originals) do originals[path] = read(path) end
local list, stamp = { { path = HOME .. "/new.epub", added = os.time() }, { path = HOME .. "/old.epub", added = os.time() - 30 * 24 * 3600 } }, "1"
local asked, ASKED = 0, folder .. "/asked" -- how often Home was asked for a full-size cover, and whether a child did
package.loaded.fern_storyteller_cover = {
    downloads = function() return list, stamp end,
    wantFull = function() if ffi.C.getpid() == main then asked = asked + 1 else write(ASKED, "x") end end,
    fullPathFor = function(path) return path == HOME .. "/new.epub" and lfs.attributes(folder .. "/full.jpg") and folder .. "/full.jpg" or nil end,
    pathFor = function(path) return path == HOME .. "/new.epub" and folder .. "/small.jpg" or nil end,
}
BookInfo._fern_storyteller_cover = true
write(folder .. "/small.jpg", "30 60 4 7")
fresh()
idle(300)
check(lfs.attributes(kept(A)) and lfs.attributes(kept(HOME .. "/new.epub")), "after a start: the last book and a new download, on battery")
eq(#files(), 2, "and no other")
local function shows(path) -- what a kept picture is made of
    prefs.lastfile, Reader.instance = path, nil
    local got, by_drawing = sleep(); wake()
    prefs.lastfile, Reader.instance = A, reader
    return not by_drawing and got
end
local from_small = shows(HOME .. "/new.epub")
check(from_small, "the download's picture is used, from its Storyteller cover")
write(folder .. "/full.jpg", "60 120 4 7")
check(not shows(HOME .. "/new.epub"), "a larger Storyteller cover makes it stale")
stamp = "2" -- the list of downloads changed
touch(); idle(300)
local from_full = shows(HOME .. "/new.epub")
check(from_full and from_full ~= from_small, "and the next one is made from the larger cover")
-- One that finishes while nobody touches the Kobo.
package.loaded.storyteller_home_working = function() return true end
touch(); idle(60)
write(HOME .. "/late.epub", "60 120 4 6")
table.insert(list, 1, { path = HOME .. "/late.epub", added = os.time() })
stamp = "3"
idle(30)
check(not lfs.attributes(kept(HOME .. "/late.epub")), "a download at work: nothing is made")
package.loaded.storyteller_home_working = nil
idle(300)
check(shows(HOME .. "/late.epub"), "a download that just finished is prepared without a touch")
os.remove(HOME .. "/late.epub")
os.remove(kept(HOME .. "/late.epub"))
table.remove(list, 1)
charging = true
count.fork = 0
touch(); idle(300)
for _, name in ipairs({ "b.epub", "old.epub", "deep/d.epub" }) do
    check(shows(HOME .. "/" .. name), "charging: " .. name .. " is prepared")
end
eq(#files(), 7, "with the PDF and the book without a cover, but no hidden file, picture or text")
eq(count.fork, 6, "one child for each book, and one that finds nothing left")
check(not shows(HOME .. "/none.epub"), "a book without a cover stays KOReader's")
startFern()
count.fork = 0
idle(300)
eq(count.fork, 2, "after a restart they are only checked, also the one without a cover")
check(not read(ASKED), "a child never asks Home for a full-size cover")
eq(read(folder .. "/full.jpg"), "60 120 4 7", "a cover is not written")
os.remove(folder .. "/full.jpg")
prefs.lastfile, Reader.instance, asked = HOME .. "/new.epub", nil, 0
package.loaded.storyteller_home_working = function() return true end
touch(); idle(40)
eq(asked, 0, "nothing is asked for while Home is at work")
package.loaded.storyteller_home_working = nil
idle(300)
eq(asked, 1, "a last book with only a thumbnail: Home is asked once, as drawing it at sleep did")
touch(); idle(300)
eq(asked, 1, "and not again while nothing changes")
write(folder .. "/full.jpg", "60 120 4 7")
prefs.lastfile, Reader.instance = A, reader
touch(); idle(300)
for path, text in pairs(originals) do eq(read(path), text, "a book's file is not written") end
for path, settings in pairs(books) do eq(next(settings.data), nil, "nor a book's settings: " .. path:match("[^/]+$")) end
-- A restart in the middle.
fresh()
idle(300, 3)
P.usleep(50000)
local some = #files()
check(some > 0 and some < 7, "a restart in the middle")
startFern()
idle(300)
eq(#files(), 7, "goes on with the rest")
-- One that is gone.
run("rm " .. T.quote(HOME .. "/old.epub"))
write(HOME .. "/later.epub", "60 120 4 3")
startFern()
idle(300)
check(not lfs.attributes(kept(HOME .. "/old.epub")), "the picture of a book that is gone goes too")
charging = false

-- What a child left that was ended while saving goes with the next one, also when nothing is made.
package.loaded.fern_storyteller_cover.downloads = function() return list, "4" end
write(CACHE .. "left.cover.new", "half")
startFern()
count.fork = 0
idle(300)
check(count.fork == 1 and not read(CACHE .. "left.cover.new"), "a half written picture goes with the next child")

-- A child asks first whether Fern still runs. On the Kobo it also steps back there: see docs/display.md.
local function inside(...) -- a local of FernSleepCovers.lua, by the functions that lead to it
    local fn = T.upvalue(T.upvalue(T.upvalue(SleepScreen.setup, "setupSaved"), "Saved").sleep, "tick")
    for _, name in ipairs({ ... }) do fn = T.upvalue(fn, name) end
    return fn
end
for _, stays in ipairs({ true, false }) do
    fresh()
    os.remove(CHILD_READ)
    package.loaded.fern_storyteller_cover.downloads = nil
    T.upvalue(inside("step", "start"), "standBack", function(parent)
        write(folder .. "/asked-first", parent .. " " .. count.list)
        return stays
    end)
    count.fork, count.list = 0, 0
    touch(); idle(300)
    eq(read(folder .. "/asked-first"), main .. " 0", "a child asks for its parent before any work")
    eq(count.fork, 1, "one child")
    check((read(CHILD_READ) ~= nil) == stays and (read(kept(A)) ~= nil) == stays, stays and "which goes on" or "which ends without its parent")
end

-- ── Storage ─────────────────────────────────────────────────────────────
local function room() return inside("step", "start", "work", "make", "save", "room") end
eq(T.upvalue(room(), "LIMIT"), 200 * 1024 * 1024, "all pictures together take 200 MB at most")
local scarce = inside("step", "start", "work", "scarce")
eq(T.upvalue(scarce, "FREE"), 500 * 1024 * 1024, "and leave 500 MB free")
fresh()
check(prepared(), "a picture to measure")
local one = #read(kept(A))
local C1, C2, C3 = CACHE .. "1.cover", CACHE .. "2.cover", CACHE .. "3.cover"
local function fill() -- three pictures, and room for no fourth
    fresh()
    T.upvalue(room(), "LIMIT", 3 * one + 300)
    for number, path in ipairs({ C1, C2, C3 }) do
        local head = "x\n" .. A .. "\n" -- of a book that is there
        write(path, head .. ("x"):rep(one - #head))
        times[path] = ({ 300, 100, 200 })[number]
    end
end
package.loaded.fern_storyteller_cover, BookInfo._fern_storyteller_cover = nil, nil
fill()
touch(); idle()
check(lfs.attributes(kept(A)) and not lfs.attributes(C2) and lfs.attributes(C1) and lfs.attributes(C3), "past the limit the one used longest ago goes")
fill()
local stale_file = "x\n" .. A .. "\nstale"
write(kept(A), stale_file)
charging = true
prefs.lastfile = B
touch(); idle(300)
check(lfs.attributes(kept(B)) and not lfs.attributes(C2), "charging: the last book's takes the oldest one's place")
check(lfs.attributes(C1) and lfs.attributes(C3) and read(kept(A)) == stale_file, "a book of the library takes no other's place")
prefs.lastfile, charging = A, false
for left, enough in pairs({ [W * H * 4 - 1] = false, [W * H * 4 * 1.01] = true }) do
    fresh()
    os.remove(CHILD_READ)
    free, count.fork = 500 * 1024 * 1024 + left, 0
    touch(); idle(300)
    eq(#files(), enough and 1 or 0, "a picture is made only when 500 MB stay free")
    eq(read(CHILD_READ) ~= nil, enough, "and only then the cover is read")
    eq(count.fork, 1, "it is not tried over and over")
end
free = 1e12
startFern()

-- ── Trouble ─────────────────────────────────────────────────────────────
write(A, "broken")
fresh()
P.expected_error = "broken cover"
warnings, count.fork = {}, 0
touch(); idle(300)
P.expected_error = nil
eq(count.fork, 3, "a book that ends the child is tried twice, then left alone")
eq(#warnings, 2, "with one line in the log each time")
check(lfs.attributes(kept(A)), "which is remembered")
startFern()
count.fork = 0
idle(300)
eq(count.fork, 0, "also after a restart")
write(A, "60 120 4 1")
check(prepared(), "until its cover changes")
run("rm -rf " .. T.quote(CACHE))
_, drawn_again = sleep(); wake()
check(drawn_again, "without the folder the cover is drawn at sleep")
startFern()
check(prepared(), "and the folder comes back")

-- Children that end early, whatever the reason, come to an end. Here not even the note about a book can be saved.
P.expected_error = "no storage"
local healthy = Util.fsyncOpenedFile
Util.fsyncOpenedFile = function() error("no storage") end
fresh()
count.fork = 0
touch(); idle(600)
eq(count.fork, 3, "a book that can't even be noted: two tries and a last one")
fresh()
charging, count.fork = true, 0
idle(600)
eq(count.fork, 3 + 10, "the last book, then a library whose children all end early is given up")
P.expected_error = "bad argument"
Util.fsyncOpenedFile = healthy
require("readhistory").hist = 5
startFern()
count.fork = 0
idle(600)
eq(count.fork, 2, "an error outside a book ends its list")
P.expected_error, charging, require("readhistory").hist = nil, false, {}
Util.fsyncOpenedFile = function() return false, "no storage" end
fresh()
count.fork = 0
touch(); idle(300)
check(#files() == 0 and count.fork == 1, "a picture that does not reach storage is not kept, nor tried again")
Util.fsyncOpenedFile = healthy
fresh()
check(prepared(), "and the next start makes it")

-- A folder that can't be made: storage is full or can't be written. A file in its place does the same here.
run("rm -rf " .. T.quote(CACHE))
write(CACHE:sub(1, -2), "x")
startFern()
warnings, count.fork = {}, 0
idle(600)
eq(count.fork, 1, "a folder that can't be made: one child for the last book, and no other")
charging = true
touch(); idle(600)
eq(count.fork, 2, "and one for the library")
touch(); idle(600)
eq(count.fork, 2, "a touch starts none again")
eq(#warnings, 0, "that is no book's fault")
charging = false
os.remove(CACHE:sub(1, -2))
startFern()
check(prepared(), "pictures are made again once the folder can be")

-- Without FernSleepCovers.lua the Sleep screen patch works as it did.
local alone = folder .. "/patches/"
run("mkdir -p " .. T.quote(alone) .. " && cp " .. T.quote(T.repo .. "/patches/2-sleep-screen-crop.lua") .. " " .. T.quote(alone))
want = sleep(); wake()
k.ui.reset()
SleepScreen.setup = stock_setup
dofile(alone .. "2-sleep-screen-crop.lua")
local got
got, drawn_again = sleep(); wake()
check(drawn_again and got == want, "alone, the patch draws the same picture at sleep")
eq(#UI._task_queue, 0, "and prepares nothing")

-- ── A change to the drawing ─────────────────────────────────────────────
-- Kept pictures outlive an update of Fern. When the code that draws them changes, decide: if any picture looks
-- different, raise Crop.VERSION. Then write the new pair here.
local source = read(T.repo .. "/patches/2-sleep-screen-crop.lua")
local drawing = source:match("\nlocal recipes = .-\nfunction Crop%.mode") .. source:match("── The cover on the screen .-── Pictures kept")
eq(Crop.VERSION .. " " .. require("ffi/sha2").md5(drawing), "2 9d756b5368b63d8007be534b0acd55d9", "the drawing and its version")
-- A settled interval still checks for a full-size cover. The list
-- belongs to one account and one version of its downloads file.
do
    local Cover = T.patch("FernStorytellerCover")
    local sha = require("ffi/sha2").sha256
    local function account(token)
        prefs.storyteller_sync = { server_url = "example", auth_token = token }
        local dir = folder .. "/cache/storyteller-home/" .. sha("example" .. string.char(0) .. token)
        run("mkdir -p " .. T.quote(dir))
        return dir .. "/downloads.json", dir .. "/covers/full"
    end
    local file, full = account("first")
    local records, other = {}, { only = { path = "other", added_at = 3 } }
    for i = 1, 100 do records[i] = { path = "book" .. i, added_at = i } end
    T.module("json", { decode = function(text) return text == "other" and other or records end })
    write(file, "first")
    local sort, sorts, items = table.sort, 0, 0
    table.sort = function(rows, less)
        sorts, items = sorts + 1, items + #rows
        return sort(rows, less)
    end
    local rows, mark = Cover.downloads()
    for i = 1, 100 do eq(rows[i].path, "book" .. (101 - i), "newest first") end
    for _ = 2, 60 do
        local current, key = Cover.downloads()
        eq(key, mark, "unchanged stamp")
        eq(current[1].path, rows[1].path, "unchanged first book")
    end
    eq(sorts, 1, "one sort in sixty quiet intervals")
    eq(items, 100, "only one list built")
    folders[full] = true
    local _, replaced = Cover.downloads()
    check(replaced ~= mark and sorts == 1, "a new full-size cover changes the stamp without a sort")
    records.new = { path = "new", added_at = 101 }
    write(file, "added")
    eq(Cover.downloads()[1].path, "new", "new download first")
    records.new = nil
    write(file, "removed")
    eq(Cover.downloads()[1].path, "book100", "removed download gone")
    local second = account("second")
    write(second, "other")
    eq(Cover.downloads()[1].path, "other", "another account has its own list")
    account("first")
    eq(Cover.downloads()[1].path, "book100", "first account again")
    table.sort = sort
    eq(sorts, 4, "one sort per downloads file version")
end
T.finish()
