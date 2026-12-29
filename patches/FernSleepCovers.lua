--[[
Prepared covers: the Sleep screen's book covers, made ahead.

2-sleep-screen-crop.lua draws a book cover for the Sleep screen at each sleep:
KOReader reads the cover, and the patch crops it or fills the space around it.
This module keeps the finished picture, at the exact size of the screen, so that
sleep only has to read it. That patch loads this file and hands over its own
drawing (Crop). Without this file every sleep draws the cover, as before.

  Saved.find(ui, file)  the kept picture of a book, or nil. All that sleep asks
  Saved.sleep()         the Kobo goes to sleep: stop the picture being made
  Saved.soon()          something changed without a touch: look again
  Saved.cover, Saved.read, Saved.standBack, Saved.instance, Saved.busy,
  Saved.working         shared with FernAiSides.lua. Sleep uses only `cover`

A picture is used only when its key matches. The key names the cover's file with
its size and time, every choice that changes the picture, the screen's size and
the versions of the drawing and of KOReader. Anything else is drawn as before.

Pictures are made in a child process of low priority, one book at a time, after
IDLE seconds without a touch, and never while something plays, opens, downloads
or syncs. A touch or sleep ends the child at once. In this order:

- the open or last book, then books downloaded in the last days: also on battery
- the other books of the Home folder, last read first: only while charging. Sleep
  shows the last book alone, so these save a drawing only when one of them is
  opened and the Kobo goes to sleep before it was idle

One file for each book, in cache/fern-sleep-covers/. That folder can be deleted
at any time. Covers, books and their settings are only read.
]]
local BB = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Device = require("device")
local FFIUtil = require("ffi/util")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local time = require("ui/time")
local C = ffi.C

local IDLE = 10 -- seconds without a touch before a picture is made
local BUSY = 15 -- wait while something plays, opens, downloads or syncs
local STEP = 2 -- pause between two pictures
local WATCH = 0.5 -- how often a running child is looked at
local RECENT = 7 * 24 * 3600 -- a download this new is prepared on battery too
local LIMIT = 200 * 1024 * 1024 -- what all pictures may take, the oldest used goes first
local FREE = 500 * 1024 * 1024 -- with less free storage than this none are made
local TRIES = 2 -- a book that ended the child this often is left alone
local EARLY = 10 -- a list of books whose children ended early this often is given up until the next start

local FORMAT = "FernSleepCover1"

return function(Crop)

local Saved = {}
local dir = DataStorage:getDataDir() .. "/cache/fern-sleep-covers/"

local function instance()
    return require("apps/reader/readerui").instance or require("apps/filemanager/filemanager").instance
end

-- ── Which picture belongs to a book ─────────────────────────────────────

local function mark(path)
    local found = lfs.attributes(path)
    if type(found) ~= "table" or found.mode ~= "file" then return end
    return table.concat({ path, found.size, found.modification }, "\t")
end

-- The cover's identity, in the order KOReader and Fern look for one: the
-- Storyteller cover (full size first), the reader's own choice, the book's. Only
-- a Storyteller cover comes with its path, the others are read by KOReader.
local function cover(ui, file)
    local hooked = require("apps/filemanager/filemanagerbookinfo")._fern_storyteller_cover
    local Storyteller = hooked and package.loaded.fern_storyteller_cover
    local path = Storyteller and (Storyteller.fullPathFor(file) or Storyteller.pathFor(file))
    if path then return mark(path), path end
    local custom = require("docsettings"):findCustomCoverFile(file)
    if custom then return mark(custom) end
    local document = ui.document and ui.document.file == file and ui.document
    local provider = document or require("document/documentregistry"):getProvider(file)
    local name = provider and provider.provider
    local book = name and mark(file)
    if not book or name == "crengine" then return book and book .. "\t" .. name end
    -- KOReader draws the first page of a PDF or comic as its cover, for the screen
    -- as it is turned now. In an open one the reader's own page settings count too.
    if document and ((document.render_mode or 0) ~= 0 or document.is_reflowable
            or document.configurable and (document.configurable.background_cleanup or 0) ~= 0) then return end
    -- A text or HTML file is laid out at the font size saved with it, or in general.
    local BookList, font = require("ui/widget/booklist"), "kopt_font_size"
    local saved = BookList.hasBookBeenOpened(file) and BookList.getDocSettings(file):readSetting(font)
    return table.concat({ book, name, Device.screen:getWidth(), Device.screen:getHeight(),
        tostring(saved or G_reader_settings:readSetting(font)) }, "\t")
end

-- Everything that makes a book's picture what it is, and the cover's path if known.
local function key(ui, file)
    local source, path = cover(ui, file)
    if not source then return end
    return table.concat({ file, source, Crop.choices(ui, file, source), tostring(Device.screen:isColorEnabled()),
        tostring(require("version"):getCurrentRevision()) }, "\n"), path
end

-- For FernAiSides.lua, which works by the same rules: the cover's identity, the
-- cover itself (in a child), and what makes it wait.
Saved.cover = cover

local function pathOf(file)
    return dir .. require("ffi/sha2").md5(file) .. ".cover"
end

-- ── The files ───────────────────────────────────────────────────────────
-- One line of numbers, the key, then the picture's own pixels, compressed. Width 0:
-- this book has no cover, or none that can be prepared.

-- The open file, just before its pixels, when it was made for this key.
local function openFor(file, wanted)
    local input = io.open(pathOf(file), "rb")
    if not input then return end
    local line = input:read("*l")
    local numbers = {}
    for number in (line and line:match("^" .. FORMAT .. " ([%d ]+)$") or ""):gmatch("%d+") do
        numbers[#numbers + 1] = tonumber(number)
    end
    if #numbers == 6 and numbers[6] == #wanted and input:read(#wanted) == wanted then return input, numbers end
    input:close()
end

local function has(file, wanted)
    local input = openFor(file, wanted)
    if input then input:close() end
    return input ~= nil
end

function Saved.find(ui, file)
    local wanted = key(ui, file)
    local input, numbers
    if wanted then input, numbers = openFor(file, wanted) end
    if not input then return end
    local w, h, kind, stride, size = unpack(numbers)
    local packed = w > 0 and input:read(size)
    local rest = input:read(1)
    input:close()
    if not packed or #packed ~= size or rest then return end
    local pixels, length = require("ffi/zstd").zstd_uncompress(packed, size)
    if tonumber(length) ~= stride * h then
        C.free(pixels)
        return
    end
    local bb = BB.new(w, h, kind, pixels, stride)
    bb:setAllocated(1)
    return bb
end

-- The folder, without a file that a child left when it was ended while saving.
-- False when the folder can't be made or listed: storage is full or read-only.
local function ready()
    return (pcall(function()
        require("util").makePath(dir)
        for name in lfs.dir(dir) do
            if name:sub(-4) == ".new" then os.remove(dir .. name) end
        end
    end))
end

-- Too little free storage for the largest picture there can be, one that does not
-- compress. Asked before the cover is read, so that nothing is drawn in vain.
local function scarce()
    local _all, free = FFIUtil.df(dir)
    return free - Device.screen:getWidth() * Device.screen:getHeight() * 4 * 1.01 < FREE
end

-- Make room for `size` bytes. A picture that only might be of use takes no
-- other's place (`evict` is false).
local function room(own, size, evict)
    local total, list = 0, {}
    for name in lfs.dir(dir) do
        local path = dir .. name
        local found = lfs.attributes(path)
        if found and found.mode == "file" and path ~= own then
            total = total + found.size
            list[#list + 1] = { path = path, size = found.size, used = found.modification }
        end
    end
    if total + size <= LIMIT then return true end
    if not evict then return false end
    table.sort(list, function(a, b) return a.used < b.used end)
    for _i, old in ipairs(list) do
        if total + size <= LIMIT then break end
        if os.remove(old.path) then total = total - old.size end
    end
    return total + size <= LIMIT
end

-- The old file or the whole new one, never a part of it. Returns "made", "none"
-- (nothing to show for this key) or "full".
local function save(file, wanted, bb, evict)
    local packed, size = nil, 0
    if bb then
        packed, size = require("ffi/zstd").zstd_compress(bb.data, tonumber(bb.stride) * bb.h)
        size = tonumber(size)
    end
    local path = pathOf(file)
    local result = "full"
    if room(path, size + #wanted + 100, evict) then
        local out = io.open(path .. ".new", "wb")
        local head = bb and { bb.w, bb.h, bb:getType(), tonumber(bb.stride) } or { 0, 0, 0, 0 }
        head[5], head[6] = size, #wanted
        local ok = out and out:write(FORMAT, " ", table.concat(head, " "), "\n", wanted)
        if ok and packed then ok = C.fwrite(packed, 1, size, out) == size end
        ok = ok and out:flush() and FFIUtil.fsyncOpenedFile(out) ~= false
        if out and not out:close() then ok = false end
        if ok and os.rename(path .. ".new", path) then
            FFIUtil.fsyncDirectory(path)
            result = bb and "made" or "none"
        else
            os.remove(path .. ".new")
        end
    end
    if packed then C.free(packed) end
    return result
end

-- ── In the child ────────────────────────────────────────────────────────

if ffi.os == "Linux" then pcall(ffi.cdef, "int prctl(int option, ...);") end

-- The child ends with Fern, comes last for the processor and is the first to go
-- when memory runs out (as in StorytellerHome.lua). Fern itself is protected there.
local function standBack(parent)
    if ffi.os ~= "Linux" then return true end
    local score = io.open("/proc/self/oom_score_adj", "w")
    if score then
        score:write("1000")
        score:close()
    end
    C.setpriority(C.PRIO_PROCESS, 0, 19)
    local zero = ffi.cast("unsigned long", 0)
    return C.prctl(1, ffi.cast("unsigned long", 9), zero, zero, zero) == 0 and C.getppid() == parent
end

Saved.standBack = standBack

-- The book's own cover, read from the file. The open book's file is shared with
-- Fern, so this opens its own, with a layout cache of its own (as KOReader's
-- cover browser does).
local function ownCover(ui, file)
    local Registry = require("document/documentregistry")
    Registry.registry = {}
    local provider = Registry:getProvider(file)
    local cache = dir .. "layout"
    local layout = provider and provider.provider == "crengine"
    if layout then
        require("document/credocument"):engineInit().initCache(cache, 0, true,
            G_reader_settings:readSetting("cre_storage_size_factor") or 20)
    end
    -- Without this, asking for a cover also asks Home to fetch a larger one.
    local Storyteller = package.loaded.fern_storyteller_cover
    if Storyteller then Storyteller.wantFull = function() end end
    local bb = ui.bookinfo:getCoverImage(nil, file)
    if layout then FFIUtil.purgeDir(cache) end
    return bb
end

function Saved.read(ui, file, path)
    if path then return require("ui/renderimage"):renderImageFile(path, false) end
    return ownCover(ui, file)
end

local function make(ui, file, wanted, path, evict)
    local source = Saved.read(ui, file, path)
    local bb, unread
    if source then
        bb, unread = Crop.compose(ui, file, source)
        source:free()
    end
    if unread then return "none" end -- not even that: sleep tries to read the AI picture itself
    local result = save(file, wanted, bb, evict)
    if bb then bb:free() end
    return result
end

-- The books of the Home folder, last read first, then the newest. Pictures of
-- books that are gone go too.
local function library()
    local Registry = require("document/documentregistry")
    local list, seen = {}, {}
    local function add(file, when)
        if seen[file] or Registry:isImageFile(file) or not Registry:hasProvider(file) then return end
        seen[file] = true
        list[#list + 1] = { file = file, when = when }
    end
    for _i, item in ipairs(require("readhistory").hist or {}) do
        if lfs.attributes(item.file, "mode") == "file" then add(item.file, item.time + 1e10) end
    end
    local function walk(folder, depth)
        local ok, iterator, state = pcall(lfs.dir, folder)
        if not ok then return end
        for name in iterator, state do
            if name:sub(1, 1) ~= "." and name:sub(-4) ~= ".sdr" then
                local path = folder .. "/" .. name
                local found = lfs.attributes(path)
                if found and found.mode == "directory" and depth < 12 then walk(path, depth + 1)
                elseif found and found.mode == "file" then add(path, found.modification) end
            end
        end
    end
    walk((G_reader_settings:readSetting("home_dir") or Device.home_dir or "."):gsub("/+$", ""), 1)
    table.sort(list, function(a, b) return a.when > b.when end)
    for name in lfs.dir(dir) do
        local input = name:sub(-6) == ".cover" and io.open(dir .. name, "rb")
        if input then
            input:read("*l")
            local file = input:read("*l")
            input:close()
            if not file or not lfs.attributes(file, "mode") then os.remove(dir .. name) end
        end
    end
    local files = {}
    for i, book in ipairs(list) do files[i] = book.file end
    return files
end

-- What a child leaves for Fern: what it did, the number of the book in its list
-- and the book. Written before the work too, to tell which book ended the child.
local function note(path, ...)
    local out = assert(io.open(path, "wb"))
    out:write(table.concat({ ... }, "\n"))
    out:close()
end

-- One child: the first book from task.next on without a picture, then the end.
local function work(ui, task, report)
    if not ready() then return note(report, "full", 0, "") end
    local files = task.files
    if not files and task.next == 1 then
        files = library()
        -- A large library can exceed LuaJIT's limit on return values.
        note(task.list, table.concat(files, "\n"))
    elseif not files then
        files = {}
        for file in io.lines(task.list) do files[#files + 1] = file end
    end
    for i = task.next, #files do
        local file = files[i]
        local wanted, path = key(ui, file)
        if wanted and not has(file, wanted) then
            if scarce() then return note(report, "full", i, file) end
            note(report, "try", i, file)
            local result
            if task.skip == file then result = save(file, wanted, nil, task.evict)
            else result = make(ui, file, wanted, path, task.evict) end
            return note(report, result, i, file)
        end
    end
    note(report, "end", #files, "")
end

-- ── When ────────────────────────────────────────────────────────────────

local running, ending -- the child at work, and one that was stopped but not collected
local touched, due = time.now(), nil
local report -- the file a child leaves its note in, in memory on the Kobo
local book, downloads, books = {}, {}, {} -- what was finished, and what is under way
local tick, watch

local function schedule(seconds)
    due = time.now() + time.s(seconds)
    UIManager:unschedule(tick)
    UIManager:schedule(due, tick)
end

local function collected(pid)
    return FFIUtil.isSubProcessDone(pid)
end

local function stop()
    if not running then return end
    local pid = running.pid
    running = nil
    UIManager:unschedule(watch)
    FFIUtil.terminateSubProcess(pid)
    if collected(pid) then return end
    -- A child that has only just started is not a process group yet.
    C.kill(pid, 9)
    ending = pid
end

local function busy(ui)
    local player, sync = ui.audiobook, ui.storytellersync
    if player then
        for _i, name in ipairs{ "media_sync", "media_engine", "sync_controller" } do
            if player[name] and player[name]:isPlaying() then return true end
        end
        if player.isNarrationStartPending and player:isNarrationStartPending(true) then return true end
    end
    if sync and sync.engine and sync.engine.is_syncing then return true end
    -- KOReader lays the open book out again in the background.
    if ui.rolling and ui.rolling._stepRerenderingAutomation then return true end
    -- Make way for a chapter page: 2-sleep-screen-chapter.lua.
    local page = package.loaded.fern_sleep_page
    if page and page.working() then return true end
    local home, browser = package.loaded.storyteller_home_working, package.loaded.bookinfomanager
    return home and home() or type(browser) == "table" and browser:isExtractingInBackground()
end

Saved.instance, Saved.busy = instance, busy
function Saved.working() return running ~= nil end

-- A task: `files`, or the library when it has none; `next`, the first one still
-- to look at; `owner`, where to note `mark` once it is finished.
local function task(owner, wanted, files, evict)
    if owner.done == wanted then return end
    if not owner.task or owner.task.mark ~= wanted then
        owner.task = { owner = owner, mark = wanted, files = files, evict = evict, next = 1 }
    end
    return owner.task
end

-- The next task, or nil and whether to ask again later.
local function lastBook(ui)
    local file = G_reader_settings:readSetting("lastfile")
    if not file or require("document/documentregistry"):isImageFile(file) then return end
    local wanted, path = key(ui, file)
    if not wanted or book.done == wanted then return end
    if busy(ui) then return nil, true end
    -- Drawing the book at sleep asked Home for its full-size cover, if that is
    -- missing. A sleep with a kept picture draws nothing, so ask here, once.
    if path then package.loaded.fern_storyteller_cover.wantFull(file) end
    if has(file, wanted) then
        lfs.touch(pathOf(file)) -- used now, so it goes last
        book.done = wanted
        return
    end
    return task(book, wanted, { file }, true)
end

local function nextTask(ui)
    -- Nothing to prepare for another Sleep screen.
    if G_reader_settings:readSetting("screensaver_type") ~= "cover" then return end
    local found, wait = lastBook(ui)
    if found or wait then return found, wait end
    local Storyteller, choices = package.loaded.fern_storyteller_cover, Crop.choices()
    local list, stamp = {}, ""
    if Storyteller and Storyteller.downloads then list, stamp = Storyteller.downloads() end
    choices = choices .. "\n" .. stamp
    if downloads.done ~= choices then
        local files = {}
        for _i, download in ipairs(list) do
            if download.added >= os.time() - RECENT then files[#files + 1] = download.path end
        end
        if #files > 0 then return task(downloads, choices, files, true) end
        downloads.done = choices
    end
    if Device:getPowerDevice():isCharging() then return task(books, choices) end
end

local function finish(one)
    local input = io.open(report, "rb")
    local result, number, file = (input and input:read("*a") or ""):match("^(%l+)\n(%d+)\n(.*)$")
    if input then input:close() end
    number = tonumber(number)
    if result == "try" then -- the child ended by itself in the middle of this book
        one.tries = one.at == number and one.tries + 1 or 1
        one.at, one.early = number, (one.early or 0) + 1
        -- One last try only notes that the book has no picture. If that fails too,
        -- the book is passed by.
        one.skip = one.tries == TRIES and file or nil
        one.next = one.tries > TRIES and number + 1 or number
        logger.warn("Sleep screen: preparing a cover ended early")
    elseif result == "made" or result == "none" then
        one.next = number + 1
    end
    if result == nil or result == "end" or result == "full" or (one.early or 0) >= EARLY
            or one.files and one.next > #one.files then
        one.owner.done, one.owner.task = one.mark, nil
    end
end

watch = function()
    if not running then return end
    if collected(running.pid) then
        local one = running.task
        running = nil
        finish(one)
        return schedule(STEP)
    end
    local ui = instance()
    local ok, wait = pcall(busy, ui or {})
    if not ui or not ok or wait then
        stop()
        return schedule(BUSY)
    end
    UIManager:scheduleIn(WATCH, watch)
end

local function start(ui, one)
    report = report or os.tmpname()
    if not one.files then
        books.list = books.list or os.tmpname()
        one.list = books.list
    end
    note(report, "")
    local parent = C.getpid()
    local pid = FFIUtil.runInSubProcess(function()
        if standBack(parent) then work(ui, one, report) end
    end)
    if not pid then return schedule(60) end
    running = { pid = pid, task = one }
    UIManager:scheduleIn(WATCH, watch)
end

local function step()
    if ending then
        if not collected(ending) then return schedule(STEP) end
        ending = nil
    end
    local ui = instance()
    if not ui or running then return end
    local one, wait = nextTask(ui)
    local home = package.loaded.storyteller_home_working
    wait = wait or home and home() -- a download may finish without a touch
    if not one and not wait then return end -- until the next touch
    if wait or busy(ui) then return schedule(BUSY) end
    start(ui, one)
end

tick = function()
    due = nil
    if Device.screen_saver_mode then return end
    local quiet = time.to_s(time.now() - touched)
    if quiet < IDLE then return schedule(IDLE - quiet) end
    local ok, err = pcall(step)
    if not ok then logger.warn("Sleep screen: could not prepare a cover", err) end
end

-- What a picture is made of changed without a touch: look again.
function Saved.soon()
    if not due then schedule(STEP) end
end

function Saved.sleep()
    stop()
    UIManager:unschedule(tick)
    due = nil
end

-- Before any window sees the touch. One timer for a whole series of touches; one
-- that KOReader dropped with its queue is set again.
UIManager.event_hook:register("InputEvent", function()
    if Device.screen_saver_mode then return end
    touched = time.now()
    stop()
    if not due or due < touched - time.s(STEP) then schedule(IDLE) end
end)
schedule(IDLE)

return Saved
end
