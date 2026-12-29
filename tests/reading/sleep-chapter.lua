-- run-host:
-- covers: patches/2-sleep-screen-chapter.lua patches/2-sleep-screen-crop.lua patches/FernSleepCovers.lua
-- covers: patches/FernAiSides.lua
-- covers: patches/FernMarks.lua patches/FernNavigation.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- tier: everyday
-- The chapter page on the Sleep screen (2-sleep-screen-chapter.lua): the row in Wallpaper, the first page of the
-- current chapter as the picture, the current page when there is none, a book that is never turned, and a sleep
-- that only reads one file. The chapter list, the page drawing, the menu and Screensaver:setup() are KOReader's,
-- children and files are real. The book's pages are plain gray, compression and the clock are stand-ins.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local folder = T.folder()
local DIR = folder .. "/cache/fern-sleep-page/"
local BOOK = folder .. "/a.epub"
local FLAG = "fern_sleep_chapter_page"
local k = T.koreader{ settings = { screensaver_type = "cover", screensaver_show_message = false, lastfile = BOOK } }
T.use("widgets")
T.module("ui/network/networklistener", {})
local P = T.use("process")
local ffi, BB, prefs = require("ffi"), require("ffi/blitbuffer"), k.settings
local C, Util, lfs, UI = ffi.C, require("ffi/util"), require("libs/libkoreader-lfs"), k.ui.manager
UI.event_hook = require("ui/hook_container"):new()
local W, H, rotation = 40, 60, 0
function k.screen.getWidth() return W end
function k.screen.getHeight() return H end
function k.screen.getRotationMode() return rotation end
k.screen.night_mode = false
k.device.getPowerDevice().isCharging = function() return false end
local warnings = {}
require("logger").warn = function(...) warnings[#warnings + 1] = tostring((...)) .. " " .. tostring((select(2, ...))) end

-- ── Files and children ──────────────────────────────────────────────────
local count = { list = 0, open = 0, write = 0, fork = 0, cover = 0 } -- what this process did
local free, open = 1e12, io.open
local GATE = folder .. "/gate" -- a child waits here while it draws, so that a test can act meanwhile
function io.open(path, mode)
    if path:sub(1, #folder) == folder then
        count.open = count.open + 1
        if mode and mode:find("w") then count.write = count.write + 1 end
    end
    return open(path, mode)
end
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
end
write(BOOK, "book")
lfs.attributes = function(path, field)
    local found = read(path) and { mode = "file", modification = 1, size = 4 }
    if field then return found and found[field] end
    return found
end
lfs.dir = function() count.list = count.list + 1; return function() end end
require("util").makePath = function(path) return T.run("mkdir -p " .. T.quote(path)) end
require("datastorage").getDataDir = function() return folder end
Util.df = function() return 1e12, free end
for _, name in ipairs({ "isSubProcessDone", "terminateSubProcess" }) do Util[name] = P[name] end
local main, child = C.getpid(), nil
local covers, cover_child = 0, nil -- children of the covers prepared ahead: they only wait here
Util.runInSubProcess = function(fn)
    local for_cover = debug.getinfo(2, "S").source:find("FernSleepCovers", 1, true)
    if for_cover then
        covers = covers + 1
        cover_child = P.runInSubProcess(function() while read(GATE) do P.usleep(1000) end end)
        return cover_child
    end
    count.fork = count.fork + 1
    child = P.runInSubProcess(fn)
    return child
end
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

-- ── The book ────────────────────────────────────────────────────────────
-- 40 pages. Page n is gray n * 5 in its upper half and white below, which shows how a picture is turned.
local books, excluded = require("luasettings"):wrap({}), false
T.module("ui/widget/booklist", { hasBookBeenOpened = function() return true end, getDocSettings = function() return books end })
T.module("docsettings", { findCustomCoverFile = function() end })
T.module("version", { getCurrentRevision = function() return "v1" end })
T.module("readhistory", { hist = {} })
T.module("document/documentregistry", { isImageFile = function() return false end, hasProvider = function() return true end,
    registry = {}, getProvider = function() return { provider = "crengine" } end })
T.module("document/credocument", { engineInit = function() return { initCache = function() end } end })
local Toc = require("apps/reader/modules/readertoc")
local Thumbnail = require("apps/reader/modules/readerthumbnail")
local stock = {}
for name, value in pairs(Thumbnail) do stock[name] = value end
local waiting, chapters, turned, drawn = false, nil, 0, nil
local BookInfo = {}
function BookInfo:getCoverImage() count.cover = count.cover + 1; return BB.new(30, 45, BB.TYPE_BB8) end
T.module("apps/filemanager/filemanagerbookinfo", BookInfo)
local Reader = T.module("apps/reader/readerui", {})
local manager = { bookinfo = setmetatable({}, { __index = BookInfo }) }
T.module("apps/filemanager/filemanager", { instance = manager })
local saved -- what KOReader keeps about the book, which only reading may change
local function openBook(kind)
    local ui = { bookinfo = setmetatable({}, { __index = BookInfo }), menu = { registerToMainMenu = function() end } }
    ui.doc_settings = { data = { percent_finished = 0.4 }, nilOrFalse = function() return not excluded end,
        isTrue = function(_, name) return name == "exclude_screensaver" and excluded end,
        readSetting = function(self, name) return self.data[name] end }
    local position, selected = 12, true -- CREngine's own selection: the spoken sentence, with Invert colors
    local function inFern(what) if C.getpid() == main then turned = turned + 1; T.failed("the open book is touched: " .. what) end end
    ui.document = { file = BOOK, provider = "crengine", configurable = { font_gamma = 15 }, pages = 40,
        getPageCount = function(self) return self.pages end, getToc = function() return chapters or {} end,
        canHaveAlternativeToc = function() return false end, getHeaderHeight = function() return 4 end,
        getPageDimensions = function() return { w = 100, h = 100 } end,
        setGammaIndex = function() T.failed("the page keeps the reader's own contrast") end,
        setImageScaling = function() T.failed("pictures in the page stay smooth") end,
        gotoPage = function(_, page) inFern("turned"); position = page end,
        clearSelection = kind ~= "pdf" and function() inFern("selection"); selected = false end or nil }
    ui.getCurrentPage = function() return position end
    ui.go = function(page) position = page; ui.thumbnail:onPageUpdate(page) end -- the reader or the narration
    ui.scroll = function(page) position = page; ui.thumbnail:onPosUpdate(page * 100, page) end
    ui.statistics = { onPageUpdate = function() T.failed("a page counts as read") end }
    ui.saveSettings = function() T.failed("the book is saved") end
    ui.highlight, ui.pagemap = {}, { onPageUpdate = function() inFern("page labels") end }
    ui.bookmark = { onPageUpdate = function() inFern("bookmark corner") end }
    ui.toc = setmetatable({ ui = ui, toc_ticks_ignored_levels = {}, toc_chapter_title_bind_to_ticks = false,
        validateAndFixToc = function() end }, { __index = Toc })
    ui.view = { footer_visible = true, view_mode = "page", state = { page = position }, highlight = { lighten_factor = 0.2, temp = { "selection" } },
        view_modules = { audiobook_highlight = "the spoken sentence" }, dim_area = { w = 9, h = 9 }, dogear = { { dimen = {} } },
        outer_page_color = BB.COLOR_GRAY, highlight_visible = true,
        onSetDimensions = function() inFern("size") end, onBBoxUpdate = function() end, recalculate = function() end }
    function ui.view:paintTo(bb)
        eq(self.highlight.lighten_factor, 0.2, "highlights keep their strength")
        check(not self.footer_visible, "no reading footer in the picture")
        check(not self.view_modules.audiobook_highlight and not next(self.highlight.temp) and self.dim_area.h == 0, "nothing of this moment")
        check(kind == "pdf" or not selected, "nor what CREngine marks itself")
        check(not ui.statistics, "statistics are away while a page is drawn")
        while waiting and read(GATE) do P.usleep(1000) end
        if drawn then drawn(self.state.page) end
        bb:fill(BB.COLOR_WHITE)
        bb:paintRect(0, 0, bb:getWidth(), math.floor(bb:getHeight() / 2), BB.Color8(self.state.page * 5))
    end
    if kind == "pdf" then ui.paging = {} else ui.rolling = {} end
    ui.thumbnail = setmetatable({ ui = ui, bb_type = BB.TYPE_BBRGB32, tile_cache = { clear = function() end },
        cancelPageThumbnailRequests = function() end, logCacheSize = function() end, resetCachedPagesForBookmarks = function() end,
        resetCache = function() end }, { __index = Thumbnail })
    Reader.instance = ui
    saved = ui
    return ui
end
local function list(...) -- chapters by their first page
    local toc = {}
    for i, page in ipairs({ ... }) do toc[i] = { page = page, depth = 1, title = "Chapter " .. i } end
    return toc
end

-- ── Fern, idle time and sleep ───────────────────────────────────────────
local SleepScreen, MenuSorter = require("ui/screensaver"), require("ui/menusorter")
local stock_setup, stock_portrait, stock_merge = SleepScreen.setup, SleepScreen.modeExpectsPortrait, MenuSorter.mergeAndSort
local Crop
local function startFern(without)
    k.ui.reset()
    UI.event_hook = require("ui/hook_container"):new()
    for name in pairs(Thumbnail) do Thumbnail[name] = stock[name] end
    SleepScreen.setup, SleepScreen.modeExpectsPortrait, MenuSorter.mergeAndSort = stock_setup, stock_portrait, stock_merge
    package.loaded.fern_sleep_page = nil
    if not without then T.patch("2-sleep-screen-chapter") end
    T.patch("2-sleep-screen-crop")
    Crop = package.loaded.fern_sleep_crop
end
local function touch() UI.event_hook:execute("InputEvent") end
local function idle(seconds, forks) -- each child gets the real time it needs
    local before = count.fork
    for _ = 1, (seconds or 60) * 2 do
        if forks and count.fork - before >= forks then return end
        k.ui.advance(0.5)
        for _, one in pairs({ child, cover_child }) do
            while not waiting and not P.isSubProcessDone(one) do P.usleep(200) end
        end
    end
end
-- What the Sleep screen shows: "page n", "page n in negative", "cover", "as it is" or the kind of picture.
local function look()
    local image = SleepScreen.image
    if SleepScreen.screensaver_type == "disable" then
        check(not image and SleepScreen.screensaver_background == "none", "nothing covers the current page")
        return "as it is"
    elseif SleepScreen.screensaver_type == "cover" then return "cover"
    elseif not image then return SleepScreen.screensaver_type end
    eq(image:getWidth() .. "x" .. image:getHeight(), W .. "x" .. H, "the picture has the screen's size")
    local top, bottom = image:getPixel(5, 0):getColor8().a, image:getPixel(5, H - 1):getColor8().a
    if bottom == 255 then return "page " .. top / 5 end
    if bottom == 0 then return "page " .. (255 - top) / 5 .. " in negative" end
    if top == 255 then return "page " .. bottom / 5 .. " turned" end
    return "page " .. (255 - bottom) / 5 .. " in negative, turned"
end
local function sleep(event)
    SleepScreen:cleanup()
    SleepScreen:setup(event)
    return look()
end
local function wake() SleepScreen:cleanup(); k.device.screen_saver_mode = false end
local function shows(want, what) eq(sleep(), want, what); wake() end
local function fresh()
    T.run("rm -rf " .. T.quote(DIR))
    startFern()
end
local function prepare() touch(); idle(40) end

-- ── The row ─────────────────────────────────────────────────────────────
local ROW, COVER = "Show chapter's first page on sleep screen", "Show book cover on sleep screen"
chapters = list(1, 10, 20, 30)
local ui = openBook()
startFern()
local function wallpaper()
    local sleep_screen = { text = "Sleep screen", sub_item_table = dofile(T.stock() .. "/frontend/ui/elements/screensaver_menu.lua") }
    MenuSorter:mergeAndSort("reader", { ["KOMenu:menu_buttons"] = {}, setting = { icon = "gear" }, screensaver = sleep_screen },
        { ["KOMenu:menu_buttons"] = { "setting" }, setting = { "screensaver" } })
    return sleep_screen.sub_item_table[1].sub_item_table
end
local function row(text)
    for number, item in ipairs(wallpaper()) do if item.text == text then return item, number end end
end
local function marked()
    local list = {}
    for _, item in ipairs(wallpaper()) do if item.radio and item.checked_func() then list[#list + 1] = item.text end end
    return table.concat(list, ", ")
end
eq(marked(), COVER, "the book cover stays what it was")
eq(prefs[FLAG], nil, "and nothing is set by an update")
local item, at = row(ROW)
eq(at, select(2, row(COVER)) + 1, "the new row follows the book cover")
check(item.radio and item.help_text and item.enabled_func(), "a choice like the others, with help")
local texts = {}
for _, one in ipairs(wallpaper()) do texts[#texts + 1] = one.text ~= ROW and one.text or nil end
local all = {}
for _, one in ipairs(dofile(T.stock() .. "/frontend/ui/elements/screensaver_menu.lua")[1].sub_item_table) do all[#all + 1] = one.text end
eq(table.concat(texts, "|"), table.concat(all, "|"), "every other choice stays, in its place")
item.callback()
eq(marked(), ROW, "one choice at a time")
eq(prefs.screensaver_type, "cover", "to KOReader it is the book cover")
for _, other in ipairs(wallpaper()) do
    if other.radio and other.text ~= ROW then
        row(ROW).callback()
        other.callback()
        eq(marked(), other.text, other.text .. ": takes its place")
        eq(prefs[FLAG], nil, other.text .. ": leaves nothing behind")
    end
end
prefs.lastfile = nil
check(not row(ROW).enabled_func(), "without a book it is gray, as the book cover")
prefs.lastfile = BOOK
prefs.screensaver_type = "cover"
fresh()
count.fork = 0
prepare()
check(not read(DIR .. "1.page"), "not chosen, no page is drawn")
shows("cover", "and the book cover shows")

-- ── The first page of the chapter ───────────────────────────────────────
row(ROW).callback()
idle(40)
shows("page 10", "chosen, the chapter's first page shows, without another touch")
eq(ui:getCurrentPage(), 12, "the book is where it was")
eq(ui.view.state.page, 12, "and its page too")
check(ui.statistics and ui.view.footer_visible and ui.view.view_modules.audiobook_highlight and ui.view.dim_area.h == 9
    and ui.document.configurable.font_gamma == 15, "nothing in Fern changed for the drawing")
eq(ui.doc_settings.data.percent_finished, 0.4, "nor the reading progress")
eq(rawget(ui.bookinfo, "getCoverImage"), nil, "KOReader's own way to a cover is back")
eq(turned, 0, "the open book was never turned")
-- The chapter after it is ready too: narration may read on into it.
ui.go(19); shows("page 10", "the chapter's last page")
ui.go(20); shows("page 20", "the next chapter, right after it began")
ui.go(29); shows("page 20", "to its end")
ui.go(30); shows("as it is", "a chapter further, nothing is ready yet: the current page stays")
ui.go(31); idle(40)
shows("page 30", "a page turn is enough to prepare it")
check(read(DIR .. "1.page") and read(DIR .. "2.page"), "two pictures at most")
ui.scroll(5); idle(40)
shows("page 1", "so is a move in a book that scrolls")
ui.go(30); idle(40)
eq(T.run("test $(ls " .. T.quote(DIR) .. " | wc -l) -eq 2"), true, "and no other file")
count.fork = 0
prepare()
eq(count.fork, 0, "what is ready is not drawn again")
eq(#UI._task_queue, 0, "nothing is left to wake the Kobo for")

-- Which chapter: the one KOReader names, by the reader's choice in Chapter ticks.
chapters = list(1, 10, 15)
chapters[3].depth = 2
ui = openBook(); fresh()
ui.go(17); prepare(); shows("page 15", "a part of a chapter counts")
ui.toc.toc_chapter_title_bind_to_ticks, ui.toc.toc_ticks_ignored_levels = true, { [2] = true }
shows("as it is", "another choice there: the old picture no longer counts")
prepare(); shows("page 10", "chapters the reader hides don't count")
ui = openBook(); ui.toc.toc_chapter_title_bind_to_ticks, ui.toc.toc_ticks_ignored_levels = true, { [2] = true }
fresh(); prepare()
ui.go(17); shows("page 10", "nor do they end the chapter")
check(not read(DIR .. "2.page"), "which is drawn once")

-- Removing a plain bookmark through Bookmarks & highlights clears the
-- corner in the chapter picture just as toggling it in the book does.
do
    T.module("ui/widget/textviewer", {})
    T.module("apps/filemanager/filemanagerutil", {})
    local Bookmark = require("apps/reader/modules/readerbookmark")
    chapters = list(1, 10, 20, 30)
    local ui = openBook()
    local item = { page = "xp10", pageno = 10, datetime = "2026-12-01 10:00:00" }
    ui.annotation = { annotations = { item } }
    function ui.document:getXPointer() return "xp" .. ui:getCurrentPage() end
    function ui.document:getPageFromXPointer(xp) return tonumber(xp:match("^xp(%d+)$")) end
    ui.view.dogear.onSetDogearVisibility = function(self, visible) self.visible = visible end
    ui.view.footer = { maybeUpdateFooter = function() end }
    ui.bookmark = setmetatable({ ui = ui, view = ui.view, document = ui.document }, { __index = Bookmark })
    ui.thumbnail.tile_cache = nil -- no Page browser thumbnails in this book
    local events = 0
    function ui:handleEvent(e)
        if e.handler == "onAnnotationsModified" then
            events = events + 1
            eq(e.args[1].index_modified, -1, "the removed bookmark has a negative index")
            ui.thumbnail:onAnnotationsModified(unpack(e.args))
        end
    end
    local paint = ui.view.paintTo
    function ui.view:paintTo(bb)
        paint(self, bb)
        -- Distinguish the painted corner without needing the actual SVG asset.
        if self.dogear.visible then bb:paintRect(0, 0, 5, 5, BB.COLOR_BLACK) end
    end
    prefs[FLAG] = true
    startFern()
    local Marks = assert(T.patch("FernMarks"))
    prepare()
    local function corner()
        SleepScreen:cleanup()
        SleepScreen:setup()
        local value = assert(SleepScreen.image):getPixel(2, 2):getColor8().a
        wake()
        return value
    end
    assert(corner() == 0, "the prepared chapter picture has the bookmark")
    touch()
    local timers = #UI._task_queue
    Marks.removeHere(ui, { { item = item } })
    eq(#UI._task_queue, timers, "removal reuses the pending idle check")
    assert(#ui.annotation.annotations == 0, "stock removed the bookmark")
    idle(40)
    local after = corner()
    eq(events, 1, "plain bookmark removal sends one annotation change")
    eq(after, 50, "the prepared chapter image omits the removed bookmark")
end

-- ── The current page instead ────────────────────────────────────────────
for what, case in pairs({ ["no chapter list"] = {}, ["a page before the first chapter"] = list(20, 30) }) do
    chapters = case
    ui = openBook(); fresh()
    count.fork = 0
    prepare(); shows("as it is", what)
    check(count.fork <= 2, what .. ": looked up once for each part of the book")
end
chapters = list(1, 10, 20, 30)
local function ready(kind)
    ui = openBook(kind); fresh(); prepare()
end
ready(); shows("page 10", "ready")
for what, change in pairs({
    ["text laid out again"] = function() ui.thumbnail:onDocumentRerendered() end,
    ["a part laid out again"] = function() ui.thumbnail:onDocumentPartiallyRerendered() end,
    ["another highlight"] = function() ui.thumbnail:onAnnotationsModified({}) end,
    ["another chapter list"] = function() ui.toc:resetToc(); ui.thumbnail:onTocReset() end,
    ["another font size"] = function() ui.document.configurable.font_size = 30 end,
    ["Night mode"] = function() k.screen.night_mode = true end,
    ["the Kobo held sideways"] = function() W, H, rotation = 60, 40, 1 end,
    ["more pages"] = function() ui.document.pages = 41 end,
}) do
    ready()
    change()
    shows("as it is", what .. ": the old picture is not shown")
    prepare()
    check(sleep():find("^page 10"), what .. ": and made again")
    wake()
    W, H, rotation, k.screen.night_mode = 40, 60, 0, false
end
ready()
local whole = read(DIR .. "1.page")
for what, text in pairs({ ["an empty file"] = "", ["half a file"] = whole:sub(1, #whole / 2), ["a longer one"] = whole .. "x",
        ["one that can't be unpacked"] = "bad!" .. whole:sub(5) }) do
    write(DIR .. "1.page", text)
    shows("as it is", what)
end
os.remove(DIR .. "1.page")
shows("as it is", "a file that is gone")
-- Sleep doesn't wait for a slow file.
ready()
local slow = true
local fake_open = io.open
function io.open(path, mode)
    local file = fake_open(path, mode)
    if not (slow and path == DIR .. "1.page") then return file end
    return { read = function(_, ...) k.clock = k.clock + 310000; return file:read(...) end, close = function() file:close() end }
end
local before = k.clock
shows("as it is", "a file that takes longer than 0.3 seconds")
check(k.clock - before < 400000, "is given up after the part that was late")
slow = false
shows("page 10", "the next time it is there again")

-- KOReader's own reasons to keep a book off the Sleep screen come first.
excluded = true
eq(sleep(), "random_image", "a book kept off the Sleep screen doesn't show its page either"); wake()
ready()
eq(sleep(), "random_image", "also when it was opened that way"); wake()
check(not read(DIR .. "1.page"), "and no page is drawn for it")
excluded = false
for status, option in pairs({ complete = "screensaver_exclude_finished_books", abandoned = "screensaver_exclude_on_hold_books" }) do
    for _, ignored in ipairs({ true, false }) do
        prefs[option] = ignored
        ui = openBook(); fresh()
        ui.doc_settings.data.summary = { status = status }
        prepare()
        eq(sleep(), ignored and "random_image" or "page 10", status .. ", Ignore book cover " .. (ignored and "on" or "off")); wake()
        eq(read(DIR .. "1.page") ~= nil, not ignored, status .. ": a page is drawn only when it may show")
    end
end
ready()
-- Power off, restart, Home and the preview of Sleep screen cover: the book cover, as before.
for _, event in ipairs({ "poweroff", "reboot" }) do
    count.cover = 0
    eq(sleep(event), "cover", event .. ": the book cover"); wake()
    check(count.cover > 0, event .. ": read by KOReader")
end
local cover = Crop.source()
eq(cover and cover:getWidth(), 30, "the preview still gets the cover")
cover:free()
Reader.instance = nil
eq(sleep(), "cover", "on Home the book cover"); wake()
Reader.instance = ui
shows("page 10", "and in the book the page again")
-- Another Sleep screen: nothing is looked for or drawn.
for _, kind in ipairs({ "disable", "random_image", "document_cover" }) do
    fresh()
    prefs.screensaver_type = kind
    count.open = 0
    SleepScreen:setup()
    check(not SleepScreen.fern_chapter_page, kind .. ": left alone"); wake()
    prepare()
    check(not read(DIR .. "1.page"), kind .. ": no page is drawn")
end
prefs.screensaver_type, prefs[FLAG] = "cover", true

-- ── Sideways, Night mode, a PDF ─────────────────────────────────────────
W, H, rotation = 60, 40, 1
ready()
eq(sleep(), "page 10", "sideways")
check(not SleepScreen:modeExpectsPortrait(), "the screen is not turned upright for it")
wake()
check(SleepScreen.fern_chapter_page == nil or not SleepScreen:modeExpectsPortrait(), "until the next picture")
SleepScreen:setup("poweroff")
check(SleepScreen:modeExpectsPortrait(), "the book cover stays upright"); wake()
prefs.screensaver_rotate_auto_for_best_fit = true
rotation = 3
ready()
eq(sleep(), "page 10 turned", "sideways the other way, KOReader turns pictures around: this one is turned before"); wake()
prefs.screensaver_rotate_auto_for_best_fit = nil
shows("as it is", "without that setting the turned one doesn't count")
prepare(); shows("page 10", "and is made again")
W, H, rotation = 40, 60, 0
k.screen.night_mode = true
ready()
shows("page 10 in negative", "Night mode: KOReader inverts pictures once more, which gives the page as it reads")
k.screen.night_mode = false
ready("pdf")
SleepScreen:cleanup(); SleepScreen:setup()
local image = SleepScreen.image
check(image and SleepScreen.fern_chapter_page, "a PDF's page")
eq(image:getWidth() .. "x" .. image:getHeight(), "40x60", "on the whole screen")
eq(image:getPixel(5, 2):getColor8().a, BB.COLOR_GRAY.a, "beside it, the color KOReader shows there")
eq(image:getPixel(5, 14):getColor8().a, 50, "the page itself, in its own proportions")
wake()

-- ── What sleep does ─────────────────────────────────────────────────────
for _, prepared in ipairs({ true, false }) do
    ready()
    if not prepared then os.remove(DIR .. "1.page") end
    touch() -- a timer is waiting
    local what = prepared and "sleep with a picture" or "sleep without one"
    count = { list = 0, open = 0, write = 0, fork = 0, cover = 0 }
    sleep()
    eq(count.open, 1, what .. ": one file is looked for")
    eq(count.write + count.list + count.fork + count.cover, 0, what .. ": nothing is written, listed, started or drawn")
    eq(#UI._task_queue, 0, what .. ": no timer is left")
    k.device.screen_saver_mode = true
    touch(); ui.go(35)
    idle(60)
    eq(count.fork, 0, what .. ": nothing starts while the Kobo sleeps")
    wake()
end

-- ── When pages are drawn ────────────────────────────────────────────────
ui = openBook(); fresh()
prefs.screensaver_type = "cover"
touch()
count.fork = 0
k.ui.advance(9)
eq(count.fork, 0, "nothing starts within 10 seconds of a touch")
touch()
k.ui.advance(9)
eq(count.fork, 0, "each touch starts them again")
local function begin() -- a child that is held up while it draws
    ui = openBook(); fresh()
    write(GATE, "x")
    waiting = true
    touch()
    for _ = 1, 60 do
        k.ui.advance(0.5)
        P.usleep(3000)
        if package.loaded.fern_sleep_page.working() then break end
    end
    P.usleep(40000)
    check(package.loaded.fern_sleep_page.working() and not read(DIR .. "1.page"), "a child is at work")
end
local function ended(what)
    os.remove(GATE)
    P.usleep(60000)
    check(not read(DIR .. "1.page") and P.isSubProcessDone(child), what .. " ends it at once")
    check(not package.loaded.fern_sleep_page.working(), what .. ": and nothing runs on")
    waiting = false
end
begin(); touch(); ended("a touch")
idle(40); shows("page 10", "it is drawn later")
begin()
eq(sleep(), "as it is", "sleep while a page is drawn: the current page")
eq(#UI._task_queue, 0, "sleep leaves no timer")
ended("sleep"); wake()
prepare(); shows("page 10", "after waking it goes on")
begin(); ui.thumbnail:onCloseDocument(); Reader.instance = nil
ended("closing the book")
covers = 0
begin()
count.fork = 0
idle(5)
P.usleep(30000)
check(covers <= 1 and (covers == 0 or P.isSubProcessDone(cover_child)), "a cover prepared ahead makes way for the page")
idle(16) -- 21 seconds in all
ended("20 seconds")
idle(300)
check(count.fork < 12, "a page that takes too long is not tried over and over")
check(covers > 0, "and the covers prepared ahead have had their turn")
shows("as it is", "and has no picture")
for what, player in pairs({
    ["narration"] = { audiobook = { media_sync = { isPlaying = function() return true end } } },
    ["a recording"] = { audiobook = { media_engine = { isPlaying = function() return true end } } },
    ["text-to-speech"] = { audiobook = { sync_controller = { isPlaying = function() return true end } } },
    ["narration about to start"] = { audiobook = { isNarrationStartPending = function() return true end } },
    ["a sync of the position"] = { storytellersync = { engine = { is_syncing = true } } },
    ["laying out the book"] = { rolling = { _stepRerenderingAutomation = function() end } },
}) do
    begin()
    for name, value in pairs(player) do ui[name] = value end
    idle(1)
    ended(what)
    count.fork = 0
    ui.go(13)
    idle(40)
    eq(count.fork, 0, what .. " keeps the next one from starting")
    for name in pairs(player) do ui[name] = nil end
    ui.rolling = {}
    idle(60)
    shows("page 10", what .. ": drawn once that is over, without a touch")
end
-- Reading at a normal pace: a page every 30 seconds, without a pause.
ui = openBook(); fresh()
for page = 12, 14 do touch(); ui.go(page); idle(30) end
shows("page 10", "between two page turns there is time enough")

-- ── Storage and trouble ─────────────────────────────────────────────────
ready()
ui.thumbnail:onCloseDocument()
check(not read(DIR .. "1.page") and not read(DIR .. "2.page"), "closing the book removes its pictures")
free = 400 * 1024 * 1024
ready()
check(not read(DIR .. "1.page"), "with less than 500 MB free no picture is made")
shows("as it is", "then the current page")
free = 1e12
eq(table.concat(warnings, "|"):gsub("read the chapter page[^|]*", "read"), "Sleep screen: could not read|Sleep screen: a chapter page could not be drawn nil", "in the log: the damaged file, and the page that took too long")
P.expected_error = "broken page"
drawn = function(page) if page == 10 then error("broken page") end end
ui = openBook(); fresh()
warnings, count.fork = {}, 0
prepare(); idle(200)
shows("as it is", "a page that ends the child")
check(count.fork < 12 and #warnings <= 3, "is not tried over and over")
ui.go(22); idle(60)
shows("page 20", "and doesn't stand in the way of the next chapter")
drawn, P.expected_error = nil, nil
-- A child asks first whether Fern still runs. On the Kobo it also steps back there: see docs/display.md.
local function step() return T.upvalue(T.upvalue(T.upvalue(SleepScreen.setup, "setup"), "tick"), "step") end
for _, stays in ipairs({ true, false }) do
    ui = openBook(); fresh()
    T.upvalue(step(), "standBack", function(parent) return parent == main and stays end)
    prepare()
    eq(read(DIR .. "1.page") ~= nil, stays, stays and "a child works for the Fern that started it" or "without it, it ends before any work")
    count.fork = 0
    for page = 12, 19 do ui.go(page); idle(40) end
    check(count.fork <= 3, "children that end early are given up")
end

-- On the Kobo a forked child shares each open file's place with Fern, and would live on after Fern. The system calls
-- that prevent both are stand-ins here: file 3 is the book, 4 its saved layout, both open for writing, 5 is no file.
for what, case in pairs({ ["a child on the Kobo"] = { asked = 0, page = true }, ["one that would outlive Fern"] = { asked = -1 },
        ["one whose Fern just ended"] = { asked = 0, orphan = true }, ["one that can't open a file apart"] = { asked = 0, refused = true } }) do
    ui = openBook(); fresh()
    local fern = { [3] = { file = "book", at = 700, writes = true }, [4] = { file = "layout", at = 90, writes = true } }
    local open_here, asked = { [3] = fern[3], [4] = fern[4] }, nil
    local calls = { SEEK_SET = 0, SEEK_CUR = 1, O_RDONLY = 0, O_CLOEXEC = 0x80000, PRIO_PROCESS = 0 }
    function calls.lseek(fd, offset, whence)
        local one = open_here[fd]
        one.at = whence == 1 and one.at + offset or offset
        return one.at
    end
    function calls.open(path, flags)
        local from = open_here[tonumber(path:match("^/proc/self/fd/(%d+)$"))]
        if case.refused then return -1 end
        open_here[9] = { file = from.file, at = 0, writes = flags % 4 ~= 0 }
        return 9
    end
    function calls.dup2(from, to) open_here[to] = open_here[from]; return to end
    function calls.close(fd) open_here[fd] = nil; return 0 end
    function calls.setpriority(_which, _who, nice) return nice == 19 and 0 or T.failed("the lowest priority") end
    function calls.prctl(option, signal) asked = option .. " " .. tonumber(signal); return case.asked end
    function calls.getppid() return case.orphan and 1 or main end
    local standBack = T.upvalue(step(), "standBack")
    T.upvalue(standBack, "C", setmetatable(calls, { __index = function(_, name) return C[name] end })) -- for the whole patch
    T.upvalue(standBack, "ffi", setmetatable({ os = "Linux" }, { __index = ffi }))
    local list_files, attributes = lfs.dir, lfs.attributes
    lfs.dir = function(path)
        if path ~= "/proc/self/fd" then return list_files(path) end
        local names = { ".", "..", "1", "3", "4", "5" }
        local i = 0
        return function() i = i + 1; return names[i] end
    end
    lfs.attributes = function(path, field)
        local fd = path:match("^/proc/self/fd/(%d+)$")
        if fd then return fd == "5" and "char device" or "file" end
        return attributes(path, field)
    end
    drawn = function()
        eq(asked, "1 9", what .. ": asks Linux to end it with Fern, before any work")
        for fd, one in pairs(fern) do
            local own = open_here[fd]
            check(own ~= one and own.file == one.file and own.at == one.at, what .. ": has file " .. fd .. " open for itself, at the same place")
            check(not own.writes, what .. ": and only to read")
            calls.lseek(fd, 5000, 0) -- as drawing does
        end
        check(fern[3].at == 700 and fern[4].at == 90, what .. ": Fern reads on from where it was")
        check(not open_here[9], what .. ": and nothing more stays open")
    end
    if case.refused then P.expected_error = "a file can't be opened apart" end
    prepare()
    eq(read(DIR .. "1.page") ~= nil, case.page or false, what .. (case.page and ": draws" or ": draws nothing"))
    lfs.dir, lfs.attributes, drawn, P.expected_error = list_files, attributes, nil, nil
end

-- Without Sleep screen cover's patch it works the same.
ready()
SleepScreen.setup = T.upvalue(SleepScreen.setup, "setup")
shows("page 10", "alone, too")
eq(rawget(ui.bookinfo, "getCoverImage"), nil, "and KOReader's own way to a cover is back")
-- Without the patch the choice is the book cover, and Fern doesn't need the file.
ready()
startFern(true)
eq(sleep(), "cover", "without this patch the book cover shows"); wake()
T.finish()
