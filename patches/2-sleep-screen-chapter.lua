--[[
Chapter page: the first page of the current chapter as the Sleep screen.

One more choice in Sleep screen › Wallpaper. It adds a setting of its own to
KOReader's "Show book cover on sleep screen", so on Home, at power off, for a
book kept off the Sleep screen, and without this file, the choice behaves as the
book cover does.

The page is drawn ahead, never at sleep, by the rules FernSleepCovers.lua
follows: after IDLE seconds without a touch, by one child process of the lowest
priority, never while something plays, opens, downloads or syncs. A touch or
sleep ends the child at once, and it has TIME seconds at most. The child finds
the chapter (ReaderToc) and draws its page (ReaderThumbnail) in its own copy of
Fern, so the open book is never turned: Reading position, statistics and the
narration don't notice. It draws the current chapter's page, then the next
chapter's, so that reading or listening on into it finds a picture ready.

Sleep only reads a file, for READ seconds at most. Without a picture that fits
the book as it is laid out now, the screen stays as it is, on the current page.

Two files at most, in cache/fern-sleep-page/. They count only while the book is
open and go when it closes. The folder can be deleted at any time.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local FFIUtil = require("ffi/util")
local MenuSorter = require("ui/menusorter")
local SleepScreen = require("ui/screensaver")
local ReaderThumbnail = require("apps/reader/modules/readerthumbnail")
local UIManager = require("ui/uimanager")
local bit = require("bit")
local ffi = require("ffi")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local time = require("ui/time")
local _ = require("gettext")
local C = ffi.C
local Screen = Device.screen

if type(ReaderThumbnail._getPageImage) ~= "function" or type(SleepScreen.setup) ~= "function"
        or type(SleepScreen.modeExpectsPortrait) ~= "function" then
    logger.warn("Sleep screen: unknown KOReader, no chapter page")
    return
end

local setting = "fern_sleep_chapter_page"

local IDLE = 10 -- seconds without a touch before a page is drawn
local BUSY = 15 -- wait while something plays, opens, downloads or syncs
local STEP = 2 -- pause between two pages
local WATCH = 0.5 -- how often a running child is looked at
local TIME = 20 -- what a child may take; a page that needs longer has no picture
local TRIES = 3 -- children that ended early in one layout of a book, then no more
local READ = 0.3 -- what reading a picture may take at sleep
local FREE = 500 * 1024 * 1024 -- with less free storage than this no picture is made

local dir = require("datastorage"):getDataDir() .. "/cache/fern-sleep-page/"

local function pathOf(slot) return dir .. slot .. ".page" end

local function chosen()
    return G_reader_settings:isTrue(setting) and G_reader_settings:readSetting("screensaver_type") == "cover"
end

-- The reader with its open book, or nil.
local function reader()
    local ui = require("apps/reader/readerui").instance
    return ui and ui.document and ui
end

-- ── Which picture fits ──────────────────────────────────────────────────
-- Two pictures at most, by slot: the pages of the chapter they stand for (`first`
-- to `last`), and the file's numbers. Without `size`: a chapter without a picture.
local pictures, layout, failed = {}, nil, 0

local function find(page)
    for slot = 1, 2 do
        local one = pictures[slot]
        if one and page >= one.first and page <= one.last then return one, slot end
    end
end

local function scalars(values, from)
    local list = {}
    for name, value in pairs(from or {}) do
        local kind = type(value)
        if kind == "number" or kind == "string" or kind == "boolean" then
            list[#list + 1] = tostring(name) .. "=" .. tostring(value)
        end
    end
    table.sort(list)
    values[#values + 1] = table.concat(list, " ")
end

-- How the book looks now, as text. What it can't show (another layout, highlights,
-- bookmarks, the chapter list) is announced by KOReader and forgets the pictures.
local function look(ui)
    local toc, view = ui.toc, ui.view
    local values = { ui.document.file, Screen:getWidth(), Screen:getHeight(), Screen:getRotationMode(),
        tostring(Screen.night_mode), tostring(Screen:isColorEnabled()), ui.document:getPageCount(),
        tostring(G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit")),
        tostring(toc.toc_chapter_title_bind_to_ticks), tostring(view.highlight_visible) }
    scalars(values, toc.toc_ticks_ignored_levels)
    scalars(values, view.highlight)
    scalars(values, ui.document.configurable)
    return table.concat(values, "\n")
end

-- The picture for the current page, or nil. All that sleep asks.
local function ready(ui)
    local one, slot = find(ui:getCurrentPage())
    if not one or not one.size or look(ui) ~= layout then return end
    local start = time.now()
    local input = io.open(pathOf(slot), "rb")
    if not input then return end
    local parts, length = {}, 0
    repeat
        local part = input:read(256 * 1024)
        if part then
            parts[#parts + 1] = part
            length = length + #part
        end
        local late = time.to_s(time.now() - start) > READ
    until not part or late or length > one.size
    input:close()
    if length ~= one.size or time.to_s(time.now() - start) > READ then return end
    local pixels, size = require("ffi/zstd").zstd_uncompress(table.concat(parts), length)
    if tonumber(size) ~= one.stride * one.h then
        C.free(pixels)
        return
    end
    local bb = Blitbuffer.new(one.w, one.h, one.kind, pixels, one.stride)
    bb:setAllocated(1)
    return bb
end

-- ── In the child ────────────────────────────────────────────────────────

if ffi.os == "Linux" then pcall(ffi.cdef, "int prctl(int option, ...);") end

-- As in FernSleepCovers.lua: the child ends with Fern, comes last for the processor
-- and is the first to go when memory runs out.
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

-- A forked child shares each open file's place with Fern: reading a picture out of the
-- book here would move the place Fern reads on from. So the child opens them again, at
-- the same place and only to read, which also keeps it from writing into the book's
-- saved layout. Standard output stays, for the log.
local function openApart()
    if ffi.os ~= "Linux" then return end
    local open = {}
    for name in lfs.dir("/proc/self/fd") do
        local fd = tonumber(name)
        if fd and fd > 2 and lfs.attributes("/proc/self/fd/" .. name, "mode") == "file" then open[#open + 1] = fd end
    end
    for _i, fd in ipairs(open) do
        local at = C.lseek(fd, 0, C.SEEK_CUR)
        local own = C.open("/proc/self/fd/" .. fd, bit.bor(C.O_RDONLY, C.O_CLOEXEC))
        assert(at >= 0 and own >= 0 and C.lseek(own, at, C.SEEK_SET) == at and C.dup2(own, fd) == fd, "a file can't be opened apart")
        C.close(own)
    end
end

-- The first page of the chapter that `page` belongs to, as KOReader names chapters,
-- or nil; and the last page before another chapter's.
local function chapter(ui, page)
    local toc = ui.toc
    local bound = toc.toc_chapter_title_bind_to_ticks
    local index = toc:getTocIndexByPage(page, bound)
    local last = ui.document:getPageCount()
    for _i, item in ipairs(toc.toc) do
        if item.page > page and not (bound and toc.toc_ticks_ignored_levels[item.depth]) then
            last = item.page - 1
            break
        end
    end
    return index and toc.toc[index].page, last
end

local function nothing() end

-- That page as it looks on the screen, at the screen's size, in this process only.
local function draw(ui, page)
    local view, document = ui.view, ui.document
    -- KOReader draws its thumbnails darker, to be made smaller. This one keeps its size.
    local paint, lighten = view.paintTo, view.highlight.lighten_factor
    document.setGammaIndex, document.setImageScaling = nothing, nothing
    function view:paintTo(...)
        self.highlight.lighten_factor = lighten
        return paint(self, ...)
    end
    -- Nor what belongs to this moment: the spoken sentence, a selection, the mark
    -- where the page before ended.
    view.view_modules.audiobook_highlight = nil
    view.highlight.temp = {}
    if document.clearSelection then document:clearSelection() end -- CREngine draws one itself
    view.dim_area.w, view.dim_area.h = 0, 0
    local bb = ui.thumbnail:_getPageImage(page)
    local W, H = Screen:getWidth(), Screen:getHeight()
    local canvas = Blitbuffer.new(W, H, bb:getType())
    local w, h = math.min(W, bb:getWidth()), math.min(H, bb:getHeight())
    -- An EPUB's page comes without KOReader's line at the top, a PDF's whole and in
    -- its own proportions.
    canvas:fill(ui.rolling and bb:getPixel(0, 0) or view.outer_page_color)
    canvas:blitFrom(bb, math.floor((W - w) / 2), ui.rolling and H - h or math.floor((H - h) / 2), 0, 0, w, h)
    -- The Sleep screen shows pictures in their own colors in Night mode, and with this
    -- setting upside down in one of the two landscapes. Undo both here.
    if Screen.night_mode then canvas:invertRect(0, 0, W, H) end
    if Screen:getRotationMode() == 3 and G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit") then
        canvas = canvas:rotatedCopy(180)
    end
    return canvas
end

-- What a child leaves for Fern. Written before the drawing too, to tell which chapter
-- ended the child.
local function note(path, ...)
    local out = assert(io.open(path, "wb"))
    out:write(table.concat({ ... }, " "))
    out:close()
end

local function work(ui, page, path, report)
    openApart()
    local first, last = chapter(ui, page)
    note(report, "try", first or 1, last)
    if not first then return note(report, "none", 1, last) end
    require("util").makePath(dir)
    local _all, free = FFIUtil.df(dir)
    if free < FREE then return note(report, "none", first, last) end
    local bb = draw(ui, first)
    local packed, size = require("ffi/zstd").zstd_compress(bb.data, tonumber(bb.stride) * bb.h)
    size = tonumber(size)
    local out = assert(io.open(path, "wb"))
    local written = out:write(ffi.string(packed, size))
    if out:close() and written then
        note(report, "made", first, last, bb.w, bb.h, bb:getType(), tonumber(bb.stride), size)
    end
end

-- ── When ────────────────────────────────────────────────────────────────

local running, ending -- the child at work, and one that was stopped but not collected
local touched, due = time.now(), nil
local report -- the file a child leaves its note in, in memory on the Kobo
local last_slot = 2
local tick, watch

local function schedule(seconds)
    due = time.now() + time.s(seconds)
    UIManager:unschedule(tick)
    UIManager:schedule(due, tick)
end

-- One timer for a whole series of touches or pages; one that KOReader dropped with
-- its queue is set again.
local function later()
    if not due or due < time.now() - time.s(STEP) then schedule(IDLE) end
end

local function stop()
    if ending and FFIUtil.isSubProcessDone(ending) then ending = nil end
    if not running then return end
    local pid = running.pid
    running = nil
    UIManager:unschedule(watch)
    FFIUtil.terminateSubProcess(pid)
    if FFIUtil.isSubProcessDone(pid) then return end
    -- A child that has only just started is not a process group yet.
    C.kill(pid, 9)
    ending = pid
end

-- As in FernSleepCovers.lua.
local function busy(ui)
    local player, sync = ui.audiobook, ui.storytellersync
    if player then
        for _i, name in ipairs{ "media_sync", "media_engine", "sync_controller" } do
            if player[name] and player[name]:isPlaying() then return true end
        end
        if player.isNarrationStartPending and player:isNarrationStartPending(true) then return true end
    end
    if sync and sync.engine and sync.engine.is_syncing then return true end
    if ui.rolling and ui.rolling._stepRerenderingAutomation then return true end
    local home, browser = package.loaded.storyteller_home_working, package.loaded.bookinfomanager
    return home and home() or type(browser) == "table" and browser:isExtractingInBackground()
end

local function forget()
    stop()
    pictures, layout, failed = {}, nil, 0
end

-- The page whose chapter needs a picture, and the slot for it.
local function missing(ui)
    local now = look(ui)
    if now ~= layout then
        forget()
        layout = now
    end
    if failed >= TRIES then return end
    local page = ui:getCurrentPage()
    local here, slot = find(page)
    if not here then return page, pictures[1] and 3 - last_slot or 1 end
    if here.last < ui.document:getPageCount() and not find(here.last + 1) then return here.last + 1, 3 - slot end
end

local function finish(child)
    local input = io.open(report, "rb")
    local text = input and input:read("*a") or ""
    if input then input:close() end
    local result = text:match("^%l+")
    local numbers = {}
    for number in text:gmatch("%d+") do numbers[#numbers + 1] = tonumber(number) end
    if result ~= "made" and result ~= "none" then
        failed = failed + 1
        logger.warn("Sleep screen: a chapter page could not be drawn")
    end
    local first, last, w, h, kind, stride, size = unpack(numbers)
    last_slot = child.slot
    pictures[child.slot] = { first = first or child.page, last = last or child.page,
        w = w, h = h, kind = kind, stride = stride, size = result == "made" and size or nil }
end

watch = function()
    if not running then return end
    local child = running
    local over = time.to_s(time.now() - child.start) > TIME
    if not over and not FFIUtil.isSubProcessDone(child.pid) then
        local ui = reader()
        local ok, wait = pcall(busy, ui or {})
        if ui and ok and not wait then return UIManager:scheduleIn(WATCH, watch) end
        stop()
        return schedule(BUSY)
    end
    if over then stop() else running = nil end
    finish(child)
    schedule(STEP)
end

-- A book that KOReader keeps off the Sleep screen, by the rules of Screensaver:setup().
-- Its setup is not asked here: for such a book it also picks the next random image.
local function hidden(ui)
    local status = (ui.doc_settings:readSetting("summary") or {}).status
    return SleepScreen.isExcluded(ui)
        or status == "complete" and G_reader_settings:isTrue("screensaver_exclude_finished_books")
        or status == "abandoned" and G_reader_settings:isTrue("screensaver_exclude_on_hold_books")
end

local function step()
    if ending then
        if not FFIUtil.isSubProcessDone(ending) then return schedule(STEP) end
        ending = nil
    end
    local ui = reader()
    if not ui or running or not chosen() or hidden(ui) then return end
    local page, slot = missing(ui)
    if not page then return end -- until the next touch or page
    if busy(ui) then return schedule(BUSY) end
    report = report or os.tmpname()
    note(report, "")
    local parent = C.getpid()
    local pid = FFIUtil.runInSubProcess(function()
        if standBack(parent) then work(ui, page, pathOf(slot), report) end
    end)
    if not pid then return schedule(60) end
    pictures[slot] = nil -- the child writes over its file
    running = { pid = pid, page = page, slot = slot, start = time.now() }
    UIManager:scheduleIn(WATCH, watch)
end

tick = function()
    due = nil
    if Device.screen_saver_mode then return end
    local quiet = time.to_s(time.now() - touched)
    if quiet < IDLE then return schedule(IDLE - quiet) end
    local ok, err = pcall(step)
    if not ok then logger.warn("Sleep screen: could not prepare a chapter page", err) end
end

-- Before any window sees the touch.
UIManager.event_hook:register("InputEvent", function()
    if Device.screen_saver_mode then return end
    touched = time.now()
    stop()
    if chosen() then later() end
end)

-- What the open book announces, heard where KOReader keeps its own page pictures.
local function hear(event, action)
    local own = ReaderThumbnail[event]
    ReaderThumbnail[event] = function(self, ...)
        action()
        if own then return own(self, ...) end
    end
end
local function moved() -- narration turns pages without a touch
    if chosen() then later() end
end
hear("onPageUpdate", moved)
hear("onPosUpdate", moved)
for _i, event in ipairs{ "onDocumentRerendered", "onDocumentPartiallyRerendered", "onAnnotationsModified", "onTocReset" } do
    hear(event, function()
        forget()
        moved()
    end)
end
hear("onCloseDocument", function()
    forget()
    UIManager:unschedule(tick)
    due = nil
    for slot = 1, 2 do os.remove(pathOf(slot)) end
end)

-- FernSleepCovers.lua ends its own child, and starts none, while one is at work here.
package.loaded.fern_sleep_page = { working = function() return running ~= nil end }

-- ── At sleep ────────────────────────────────────────────────────────────
-- Protected path: these two functions run between the request to sleep and the
-- picture, because the picture is chosen there. They end a child, look for one file
-- and read it. They draw, write and list nothing, and no longer read the cover.

local setup = SleepScreen.setup
function SleepScreen:setup(event, ...)
    stop() -- so that nothing goes on while the Kobo sleeps
    UIManager:unschedule(tick)
    due = nil
    self.fern_chapter_page = nil
    local ui = reader()
    -- Power off, Home, and the preview of Sleep screen cover, which asks for the cover
    -- through a table of its own: as KOReader does them.
    if event or not ui or self ~= SleepScreen or not chosen() then return setup(self, event, ...) end
    -- KOReader decides whether this book may show. Where it asks for the cover, the page goes.
    local info, asked = ui.bookinfo, false
    local own = rawget(info, "getCoverImage")
    info.getCoverImage = function()
        asked = true
        return true
    end
    local ok, err = pcall(setup, self, event, ...)
    info.getCoverImage = own
    if not ok then error(err, 0) end
    if self.screensaver_type == "cover" and self.image_file then -- an opened picture
        asked, self.image_file = true, nil
    end
    if not asked then return end
    self.image = nil
    local found, bb = pcall(ready, ui)
    if found and bb then
        -- Shown as a picture that is not a book cover, so that Sleep screen cover leaves it alone.
        self.image, self.screensaver_type, self.fern_chapter_page = bb, "random_image", true
        return
    end
    if not found then logger.warn("Sleep screen: could not read the chapter page", bb) end
    -- "Leave screen as-is", without a fill that would cover the page.
    self.screensaver_type, self.screensaver_background = "disable", "none"
end

-- The page was drawn for the screen as the reader holds it, so it is not turned upright.
local expectsPortrait = SleepScreen.modeExpectsPortrait
function SleepScreen:modeExpectsPortrait()
    if self.fern_chapter_page and Screen:getWidth() > Screen:getHeight() then return false end
    return expectsPortrait(self)
end

-- ── The choice ──────────────────────────────────────────────────────────

local function addChoice(choices)
    if choices.fern_chapter_page then return end
    for i, cover in ipairs(choices) do
        if cover.text == _("Show book cover on sleep screen") and cover.radio and cover.callback and cover.checked_func then
            for _j, choice in ipairs(choices) do
                if choice.radio then
                    local choose = choice.callback
                    choice.callback = function(...)
                        G_reader_settings:delSetting(setting)
                        return choose(...)
                    end
                end
            end
            local checked, choose = cover.checked_func, cover.callback
            cover.checked_func = function() return checked() and not chosen() end
            table.insert(choices, i + 1, {
                text = _("Show chapter's first page on sleep screen"),
                help_text = _("Shows the first page of the current chapter. If it isn't ready, the current page stays on the screen. Outside a book, the book cover shows."),
                enabled_func = cover.enabled_func,
                checked_func = chosen,
                callback = function(...)
                    choose(...)
                    G_reader_settings:makeTrue(setting)
                    later()
                end,
                radio = true,
            })
            choices.fern_chapter_page = true
            return
        end
    end
end

local mergeAndSort = MenuSorter.mergeAndSort
function MenuSorter:mergeAndSort(prefix, items, order)
    for _i, item in ipairs(items and items.screensaver and items.screensaver.sub_item_table or {}) do
        if item.text == _("Wallpaper") and item.sub_item_table then addChoice(item.sub_item_table) end
    end
    return mergeAndSort(self, prefix, items, order)
end
