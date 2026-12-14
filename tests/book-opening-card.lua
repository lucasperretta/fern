-- run-host: {patches} {stock}
-- LuaJIT tests/book-opening-card.lua <patches directory> <stock KOReader tree>
-- Host checks for the book-opening card (R86, patches/2-book-opening-hourglass.lua):
-- - Layout on the 1264 x 1680 Kobo: 960 wide, centred, 286 px with a
--   one-line title and 348 with two, the cover slot 132 x 181, the saved
--   reading progress at the foot of the text column; landscape and a smaller
--   screen scale with the shorter side.
-- - Fallbacks: not indexed (title from the file name, no cover, no author),
--   no author, no cover, an empty title, book info raising; a card that
--   can't be built falls back to the earlier hourglass notice.
-- - The stock notice's place: the card replaces only the opening notice,
--   a seamless reload keeps stock's invisible notice, and stock's own
--   errors still reach the caller.
-- - One "ui" refresh of the card and its shadow, dithered only with a cover;
--   closed on stock's timeout; its close repaints the area below.
-- - The label in the theme's label token: the accent in color (Sage and
--   Terracotta), its gray in grayscale and at night, the accent at night with
--   Keep palette hues.
-- - The cover decode bound: cached covers first, a log line per open with
--   the book-info time, and uncached covers skipped after a decode over
--   100 ms.
-- - Saved progress is drawn once and protected until loading ends.
-- - The still clock (kobo-popup-icons/opening-clock.svg, Lucide "clock" in the
--   muted token): 36 px, right edge at the content's right edge, centred on
--   the "Opening" row, 11 px above the title, painted in the card's one
--   paint; a missing or failing icon leaves the card as it was.
-- Widgets are stand-ins; geometry, the blitbuffer colors and the theme are real.
local patches = assert(arg[1], "usage: luajit tests/book-opening-card.lua patches stock")
local stock = assert(arg[2], "usage: luajit tests/book-opening-card.lua patches stock")
if patches:sub(-1) ~= "/" then patches = patches .. "/" end
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
local mods = package.loaded
local noop = function() end
mods["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end, template = function(s) return s end }
local BB = require("ffi/blitbuffer")

local failures, checks = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then failures = failures + 1; print("FAIL " .. tostring(message)) end
end
local function eq(a, b, message)
    check(a == b, ("%s: got %s, want %s"):format(message, tostring(a), tostring(b)))
end
local function section(name, fn)
    local ok, err = xpcall(fn, debug.traceback)
    if not ok then check(false, name .. ": section stopped: " .. tostring(err)) end
end

-- ── Environment ─────────────────────────────────────────────────────────
local store = {}
G_reader_settings = { -- luacheck: ignore
    readSetting = function(_, key, default) if store[key] == nil then return default end return store[key] end,
    saveSetting = function(_, key, value) store[key] = value end,
    delSetting = function(_, key) store[key] = nil end,
    isTrue = function(_, key) return store[key] == true end,
    isFalse = function(_, key) return store[key] == false end,
    nilOrTrue = function(_, key) return store[key] ~= false end,
    has = function(_, key) return store[key] ~= nil end,
}
local screen = { w = 1264, h = 1680, night_mode = false, color = true }
function screen:getWidth() return self.w end
function screen:getHeight() return self.h end
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(n) return math.ceil(n * math.min(self.w, self.h) / 600) end
mods.device = { screen = screen }

local clock_us = 100e6
mods["ui/time"] = {
    now = function() clock_us = clock_us + 1; return clock_us end,
    since = function(t) return clock_us - t end,
    to_ms = function(t) return math.floor(t / 1000) end,
}
local logs = {}
local function log(level) return function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    logs[#logs + 1] = level .. " " .. table.concat(parts, " ")
end end
mods.logger = { dbg = noop, info = log("info"), warn = log("warn") }
mods.gettext = setmetatable({}, { __call = function(_, s) return s end })
mods.dbg = { guard = noop, is_on = false, v = noop }
require("ui/geometry")

-- Widgets: a base class like KOReader's.
local Base = {}
Base.__index = Base
function Base:extend(o) o = o or {}; o.__index = o; return setmetatable(o, self) end
function Base:new(o) o = setmetatable(o or {}, self); if o.init then o:init() end; return o end
function Base:getSize() return self.dimen or self.size end
function Base:paintTo(bb, x, y) self.painted_at = { x = x, y = y } end
local freed = 0
function Base:free() freed = freed + 1 end
mods["ui/widget/container/widgetcontainer"] = Base

mods["ui/font"] = { getFace = function(_, name, size)
    size = size or 24
    return { name = name, orig_size = size, size = screen:scaleBySize(size) }
end }
-- Text: each character is half the face's size wide.
local function textWidth(text, face) return math.floor(#text * face.size * 0.5) end
local TextWidget = Base:extend{}
function TextWidget:init()
    local w = textWidth(self.text, self.face)
    self.size = { w = math.min(w, self.max_width or w), h = math.floor(self.face.size * 1.36) }
end
mods["ui/widget/textwidget"] = TextWidget
local TextBox = Base:extend{ line_height = 0.3 }
function TextBox:init()
    self.line_height_px = math.floor((1 + self.line_height) * self.face.size + 0.5)
    local per_line = math.max(1, math.floor(self.width / (self.face.size * 0.5)))
    local lines = math.max(1, math.ceil(#self.text / per_line))
    self.all_lines = lines
    if self.height then
        local fit = math.floor(self.height / self.line_height_px)
        self.ellipsis = self.height_overflow_show_ellipsis and lines > fit
        lines = math.min(lines, fit)
    end
    self.size = { w = self.width, h = lines * self.line_height_px }
end
mods["ui/widget/textboxwidget"] = TextBox
local images = {}
local Image = Base:extend{}
function Image:init()
    images[#images + 1] = self
    -- scale_factor 0: fit inside width x height, keeping the aspect ratio.
    local iw, ih = self.image.w, self.image.h
    local scale = math.min(self.width / iw, self.height / ih)
    self.size = { w = math.floor(iw * scale + 0.5), h = math.floor(ih * scale + 0.5) }
end
mods["ui/widget/imagewidget"] = Image
local icons, icon_failure = {}, nil
local Icon = Base:extend{ width = 64 }
function Icon:init()
    if icon_failure then error(icon_failure) end
    icons[#icons + 1] = self
    self.size = { w = self.width, h = self.height }
end
mods["ui/widget/iconwidget"] = Icon
mods["libs/libkoreader-lfs"] = { attributes = function(path, what)
    local f = io.open(path, "rb")
    if not f then return nil end
    f:close()
    return what == "mode" and "file" or { mode = "file" }
end }
mods["ui/rendertext"] = { sizeUtf8Text = function(_, _, _, face, text) return { x = textWidth(text, face) } end }

local notices = {}
local InfoMessage = Base:extend{}
function InfoMessage:init() notices[#notices + 1] = self end
mods["ui/widget/infomessage"] = InfoMessage

-- UIManager: what was shown, dirtied, scheduled and closed.
local UI = { shown = {}, dirty = {}, scheduled = {}, closed = {}, repaints = 0 }
function UI:show(w)
    -- Stock stacks ordinary windows below any open modals.
    local i = #self.shown
    while i > 0 and self.shown[i].modal and not w.modal do i = i - 1 end
    table.insert(self.shown, i + 1, w)
    if w.onShow then w:onShow() end
end
function UI:setDirty(w, fn) local m, r, d = fn(); self.dirty[#self.dirty + 1] = { w = w, mode = m, region = r, dither = d } end
function UI:scheduleIn(t, fn) self.scheduled[#self.scheduled + 1] = { t = t, fn = fn } end
function UI:unschedule() end
function UI:nextTick(fn) self.scheduled[#self.scheduled + 1] = { t = 0, fn = fn, tick = true } end
function UI:close(w) self.closed[#self.closed + 1] = w; if w.onCloseWidget then w:onCloseWidget() end end
-- Stock's forceRePaint paints the window it just showed.
function UI:forceRePaint()
    self.repaints = self.repaints + 1
    local top = self.shown[#self.shown]
    if top and top.paintTo then top:paintTo(BB.new(screen.w, screen.h, BB.TYPE_BBRGB32), 0, 0) end
end
mods["ui/uimanager"] = UI

-- Stock ReaderUI's opening, as much as the patch touches.
local stock_failure
local ReaderUI = {}
function ReaderUI:showReaderCoroutine(file, provider, seamless)
    UI:show(InfoMessage:new{ text = "Opening file '" .. file .. "'.", timeout = 0.0, invisible = seamless })
    UI:forceRePaint()
    if stock_failure then error(stock_failure) end
    UI:nextTick(function() self:doShowReader(file, provider, seamless) end)
end
local opened, open_failure = {}, nil
function ReaderUI:doShowReader(file)
    if open_failure then error(open_failure) end
    opened[#opened + 1] = file
    return "shown"
end
mods["apps/reader/readerui"] = ReaderUI

-- The theme (real) and the shared popup frame (the values KoboPopup gives on this screen).
dofile(patches .. "KoboTheme.lua")
local Theme = mods.kobo_theme
assert(Theme and Theme.resolved, "KoboTheme.lua loads")
local shadows = {}
mods.kobo_popup = {
    frameStyle = function()
        local m = math.min(screen.w, screen.h)
        return { border = math.max(1, math.floor(1.5 * m / 500 + 0.5)), radius = math.floor(8 * m / 420 + 0.5),
            offset = math.max(1, math.floor(2 * m / 500 + 0.5)), edge = BB.Color8(0x34), color = BB.Color8(0xC8),
            fill = BB.COLOR_WHITE }
    end,
    paintShadow = function(_, x, y, w, h) shadows[#shadows + 1] = { x = x, y = y, w = w, h = h } end,
    tokenGray = function(name, fallback) return name == "muted" and BB.Color8(0x55) or fallback end,
}
local popup_shared = mods.kobo_popup

-- Book info: the panel's cover cache stand-in.
local function cover(w, h)
    return { w = w or 600, h = h or 900, free = noop,
        getWidth = function(self) return self.w end, getHeight = function(self) return self.h end }
end
local BOOKS = {
    ["/books/Tidewater Lanterns.epub"] = { title = "Tidewater Lanterns", authors = "Ada Example", has_cover = true,
        cover_bb = cover() },
    ["/books/long.epub"] = { title = "The Life and Opinions of a Made-Up Gentleman, Told at Length",
        authors = "R. Sample\nM. Placeholder", has_cover = true, cover_bb = cover() },
    ["/books/no author.epub"] = { title = "The Glass Orchard", has_cover = true, cover_bb = cover() },
    ["/books/storyteller.epub"] = { title = "Harbor of Small Bells", authors = "Ada Example", has_cover = true,
        cover_bb = cover(), _fern_storyteller_cover = true },
    ["/books/no cover.epub"] = { title = "Notes on Small Weather", authors = "M. Placeholder", has_cover = false },
    ["/books/empty title.epub"] = { title = "  ", authors = "J. Fixture", has_cover = false },
}
local cached, decodes, decode_ms = {}, 0, 5
mods.kobo_book_info = {
    cached = function(path) return cached[path] end,
    get = function(path)
        if path == "/books/raises.epub" then error("database is locked") end
        decodes = decodes + 1
        clock_us = clock_us + decode_ms * 1000
        local info = BOOKS[path]
        if info and info.has_cover then cached[path] = info end
        return info
    end,
}
local no_cover_reads = 0
mods.bookinfomanager = { getBookInfo = function(_, path, get_cover)
    check(not get_cover, "the fallback read never decodes a cover")
    no_cover_reads = no_cover_reads + 1
    local info = BOOKS[path]
    return info and { title = info.title, authors = info.authors, has_cover = info.has_cover }
end }

-- A loading bar stand-in with the target API.
local targets = {}
mods.fern_loading_bar = { setDirectTarget = function(rect) targets[#targets + 1] = rect or false end }

local Card = dofile(patches .. "2-book-opening-hourglass.lua")
assert(mods.fern_opening_card == Card and Card.build, "the patch registers package.loaded.fern_opening_card")

local function reset()
    UI.shown, UI.dirty, UI.scheduled, UI.closed, UI.repaints = {}, {}, {}, {}, 0
    notices, images, shadows, logs, targets, opened = {}, {}, {}, {}, {}, {}
    icons, icon_failure = {}, nil
    screen.w, screen.h, screen.night_mode, screen.color = 1264, 1680, false, true
    store = {}
    Theme.invalidate()
    cached, decodes, decode_ms, no_cover_reads = {}, 0, 5, 0
    stock_failure = nil
    mods.kobo_popup = popup_shared
    Card._resetSlowCovers()
end
local function open(file, seamless)
    ReaderUI:showReaderCoroutine(file, nil, seamless)
    return UI.shown[#UI.shown]
end
local function runTasks()
    local tasks = UI.scheduled
    UI.scheduled = {}
    for _, t in ipairs(tasks) do t.fn() end
end
local function hasLog(pattern)
    for _, line in ipairs(logs) do if line:find(pattern) then return line end end
end

-- ── Layout ──────────────────────────────────────────────────────────────
section("layout: cover, one-line title, author", function()
    reset()
    store.library_hardcover = false
    local card = open("/books/Tidewater Lanterns.epub")
    eq(card.name, "fern_opening_card", "the card takes the stock notice's place")
    eq(#notices, 0, "no stock notice is built")
    eq(card.box.w, 960, "960 px wide"); eq(card.box.h, 286, "286 px tall with a one-line title")
    eq(card.box.x, 152, "centred across"); eq(card.box.y, 697, "centred down")
    eq(card.title_lines, 1, "one title line")
    local slot = card:slotRect()
    eq(slot.x, 152 + 4 + 40 + 132 + 36, "slot starts at the text column")
    eq(slot.w, 960 - 4 - 44 - 212, "slot spans the text column")
    eq(slot.y, 697 + 4 + 40 + 30 + 14 + 62 + 8 + 44 + 26, "slot at the column's foot")
    eq(slot.h, 14, "slot 14 px")
    local image = images[1]
    eq(image.width, 132, "cover slot 132 wide"); eq(image.height, 181, "and 181 tall")
    eq(image.image_disposable, false, "the cache owns the cover")
    eq(image.scale_factor, 0, "the cover fits the slot")
    eq(card.parts[1].x, 4 + 40 + math.floor((132 - image.size.w) / 2), "the cover is centred in its slot")
    eq(card.parts[1].y, 4 + 40, "the cover sits at the padding")
    -- The texts: label, title, author, in the text column.
    local label, title, author = card.parts[2].widget, card.parts[3].widget, card.parts[4].widget
    eq(label.text, "Opening", "the label says Opening (no ellipsis)")
    eq(label.bold, true, "label bold"); eq(label.face.orig_size, math.floor(30 / (screen:scaleBySize(100) / 100) + 0.5), "label 30 px")
    eq(title.text, "Tidewater Lanterns", "title"); eq(title.bold, true, "title bold")
    check(title.face.name:find("NotoSerif"), "title in the serif")
    eq(title.line_height_px, 62, "title lines 62 px")
    eq(title.height_overflow_show_ellipsis, true, "a longer title ends in an ellipsis")
    eq(author.text, "Ada Example", "author")
    eq(author.fgcolor:getColor8().a, 0x55, "author in the muted gray")
    for i = 2, 4 do eq(card.parts[i].x, 212, "text column x, part " .. i) end
    eq(#shadows, 1, "the popup family's shadow")
end)

section("Hardcover fits inside Opening for wide and narrow covers", function()
    local path = "/books/Tidewater Lanterns.epub"
    local book = BOOKS[path]
    local original = book.cover_bb
    for _, dimensions in ipairs{ { 600, 900 }, { 900, 600 }, { 400, 900 } } do
        reset()
        local source = cover(unpack(dimensions))
        book.cover_bb = source
        local card = open(path)
        local widget = card.parts[1].widget
        local image = widget[1]
        eq(card.parts[2].x, 212, "same text column with Hardcover")
        eq(card.box.h, 286, "same card height with Hardcover")
        eq(card.dithered, true, "same cover refresh")
        check(image.image == source and not image.image_disposable, "the cache still owns the cover")
        check(math.abs(image.width - image.height * source.w / source.h) <= 1,
            "the face keeps the cover aspect ratio to pixel precision")

        local slot_w, slot_h = 132, 181
        local bb = BB.new(slot_w + 2, slot_h + 2, BB.TYPE_BBRGB32)
        local backdrop, artwork = BB.ColorRGB32(0, 255, 0, 255), BB.ColorRGB32(127, 127, 127, 255)
        bb:paintRectRGB32(0, 0, slot_w + 2, slot_h + 2, backdrop)
        function image:paintTo(target, x, y)
            self.painted_at = { x = x, y = y }
            target:paintRectRGB32(x, y, self.width, self.height, artwork)
        end
        widget:paintTo(bb, 1, 1)
        local x, y = image.painted_at.x, image.painted_at.y
        local right, bottom = x + image.width - 1, y + image.height - 1
        check(bb:getPixel(x + math.floor(image.width / 2), y - 1) ~= backdrop, "binding above the face")
        check(bb:getPixel(right + 1, y + math.floor(image.height / 2)) ~= backdrop, "binding right of the face")
        check(bb:getPixel(x, y).r < artwork.r, "spine is painted over the face")
        eq(bb:getPixel(right, bottom), artwork, "lower-right corner stays square")
        local inside = true
        for col = 0, slot_w + 1 do
            inside = inside and bb:getPixel(col, 0) == backdrop and bb:getPixel(col, slot_h + 1) == backdrop
        end
        for row = 0, slot_h + 1 do
            inside = inside and bb:getPixel(0, row) == backdrop and bb:getPixel(slot_w + 1, row) == backdrop
        end
        check(inside, "the entire binding fits inside its slot")
        bb:free()
    end
    book.cover_bb = original
end)

section("layout: two-line title, multiple authors", function()
    reset()
    local card = open("/books/long.epub")
    eq(card.title_lines, 2, "the long title wraps to two lines")
    eq(card.box.h, 348, "348 px tall with two lines")
    check(card.parts[3].widget.ellipsis, "the rest ends in an ellipsis")
    eq(card.parts[4].widget.text, "R. Sample, M. Placeholder", "authors on one line")
end)

section("layout: landscape and a smaller screen", function()
    reset()
    screen.w, screen.h = 1680, 1264
    local card = open("/books/Tidewater Lanterns.epub")
    eq(card.box.w, 960, "landscape: same size (the shorter side is the same)")
    eq(card.box.x, 360, "centred across"); eq(card.box.y, math.floor((1264 - 286) / 2), "centred down")
    reset()
    screen.w, screen.h = 632, 840
    card = open("/books/Tidewater Lanterns.epub")
    eq(card.box.w, 480, "half the screen: half the card")
    eq(card.parts[1].widget:getSize().w, 66, "and half the cover slot")
end)

-- ── The clock ───────────────────────────────────────────────────────────
section("clock: glyph, size, place, one paint", function()
    local f = assert(io.open(Card.CLOCK_ICON, "rb"), "the clock glyph ships in kobo-popup-icons")
    local svg = f:read("*a"); f:close()
    check(svg:find('<circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/>', 1, true), "Lucide clock")
    check(svg:find('stroke="#525849"', 1, true), "drawn in the muted token")
    check(svg:find('stroke-width="1.7"', 1, true) and svg:find('stroke-linecap="round"', 1, true)
        and svg:find('stroke-linejoin="round"', 1, true), "the icon set's weight, round caps and joins")
    reset()
    local card = open("/books/Tidewater Lanterns.epub")
    local clock = card.clock
    check(clock, "the card has the clock")
    eq(#icons, 1, "one icon")
    eq(clock.widget.file, Card.CLOCK_ICON, "from opening-clock.svg")
    eq(clock.widget.width, 36, "36 px wide"); eq(clock.widget.height, 36, "and tall")
    eq(clock.widget.alpha, true, "drawn over the card's fill")
    eq(clock.x + 36, 960 - 4 - 44, "right edge at the content's right edge")
    eq(clock.y + 18, 4 + 40 + 15, "centred on the Opening row")
    eq(card.parts[3].y - (clock.y + 36), 11, "11 px above the title")
    eq(card.parts[2].widget.width, 960 - 4 - 44 - 212 - 36 - 14, "the label row reserves the clock's width")
    eq(card.parts[3].widget.width, 960 - 4 - 44 - 212, "the title keeps the full column")
    eq(card.box.h, 286, "the card's height is unchanged")
    eq(clock.widget.painted_at.x, 152 + clock.x, "painted in the card's paint, x")
    eq(clock.widget.painted_at.y, 697 + clock.y, "and y")
    eq(#UI.dirty, 1, "no extra refresh")
    local before = freed
    runTasks()
    check(freed > before and card.clock == nil, "closing frees it")
    -- Without a cover the clock keeps its corner.
    reset()
    card = open("/books/no cover.epub")
    eq(card.clock.x, 960 - 4 - 44 - 36, "no cover: same corner")
    reset()
    screen.w, screen.h = 632, 840
    card = open("/books/Tidewater Lanterns.epub")
    eq(card.clock.widget.width, 18, "half the screen: half the clock")
    eq(card.clock.x + 18, 480 - card.style.border - 22, "still at the right edge")
end)

section("clock: missing or failing icon", function()
    reset()
    local want = open("/books/Tidewater Lanterns.epub")
    local path = Card.CLOCK_ICON
    reset()
    Card.CLOCK_ICON = path .. ".missing"
    local card = open("/books/Tidewater Lanterns.epub")
    Card.CLOCK_ICON = path
    eq(card.clock, nil, "missing file: no clock")
    eq(#icons, 0, "and no icon widget (no checkerboard)")
    eq(card.parts[2].widget.width, 960 - 4 - 44 - 212, "the label gets the full column back")
    eq(card.box.h, want.box.h, "the same height"); eq(#card.parts, #want.parts, "the same parts")
    eq(card.name, "fern_opening_card", "still the card")
    reset()
    icon_failure = "svg broke"
    card = open("/books/Tidewater Lanterns.epub")
    eq(card.clock, nil, "failing icon: no clock")
    eq(card.name, "fern_opening_card", "still the card, no error")
    check(hasLog("no clock icon"), "the failure is logged")
    check(not hasLog("falling back"), "not the hourglass fallback")
end)

-- ── Fallbacks ───────────────────────────────────────────────────────────
section("fallback: not indexed", function()
    reset()
    local card = open("/books/The Life and Opinions of Tristram Shandy, Gentleman.epub")
    eq(#images, 0, "no cover slot")
    eq(card.parts[1].widget.text, "Opening", "label first")
    eq(card.parts[1].x, 44, "the text starts at the card's padding")
    eq(card.parts[2].widget.text, "The Life and Opinions of Tristram Shandy, Gentleman", "title from the file name")
    eq(#card.parts, 2, "no author line")
    eq(card.dithered, false, "no cover: no dithered refresh")
    eq(card:slotRect().w, 960 - 4 - 44 - 44, "the slot spans the full text width")
    local lines = card.title_lines
    eq(card.box.h, 4 + 40 + 30 + 14 + 62 * lines + 26 + 14 + 40 + 4, "height follows the text")
end)

section("fallback: no author, no cover, empty title, info raises", function()
    reset()
    local card = open("/books/no author.epub")
    eq(#card.parts, 3, "cover, label, title: the author line drops")
    eq(card.box.h, 4 + 40 + 181 + 40 + 4, "the cover sets the height")
    reset()
    card = open("/books/no cover.epub")
    eq(#images, 0, "no cover: no slot")
    eq(card.parts[3].widget.text, "M. Placeholder", "author kept")
    reset()
    card = open("/books/empty title.epub")
    eq(card.parts[2].widget.text, "empty title", "an empty title: the file name")
    reset()
    card = open("/books/raises.epub")
    eq(card.name, "fern_opening_card", "book info raising: still the card")
    eq(card.parts[2].widget.text, "raises", "with the file name")
    check(hasLog("book info failed"), "the failure is logged")
end)

section("fallback: the hourglass when the card can't be built", function()
    reset()
    mods.kobo_popup = nil
    local real_dofile = dofile
    dofile = function(path) -- luacheck: ignore
        if path:find("KoboPopup.lua", 1, true) then error("no popup module") end
        return real_dofile(path)
    end
    local shown = open("/books/Tidewater Lanterns.epub")
    dofile = real_dofile -- luacheck: ignore
    eq(shown, notices[1], "the stock notice is shown")
    eq(shown.text, "Opening book…", "with the earlier hourglass text")
    eq(shown.icon, "lucide-fine/hourglass", "and icon")
    check(hasLog("falling back"), "the fallback is logged")
end)

section("fallback: the cover cannot be resized", function()
    reset()
    local getSize = Image.getSize
    Image.getSize = function() error("cover resize failed") end
    local ok, shown = pcall(open, "/books/Tidewater Lanterns.epub")
    Image.getSize = getSize
    check(ok and shown == notices[1], "a resize failure shows the stock notice")
    check(hasLog("cover resize failed"), "the resize failure is logged")
end)

-- ── Stock's lifecycle ───────────────────────────────────────────────────
section("archived metadata confirmation, button feedback off", function()
    reset()
    -- Restore/Discard opens the book before the modal closes. With feedback
    -- disabled, this forced repaint is the last one before the loader.
    UI:show{ modal = true, name = "confirmbox" }
    local top = open("/books/Tidewater Lanterns.epub")
    eq(top.name, "fern_opening_card", "the opening card is above the confirmation")
    eq(#shadows, 1, "the card paints on that first repaint")
end)

section("seamless reload and stock errors", function()
    reset()
    local shown = open("/books/Tidewater Lanterns.epub", true)
    eq(shown, notices[1], "seamless: stock's notice")
    eq(shown.invisible, true, "still invisible")
    eq(#targets, 0, "seamless: no progress target")
    eq(decodes + no_cover_reads, 0, "seamless: no book info read")
    reset()
    stock_failure = "stock broke"
    local ok, err = pcall(open, "/books/Tidewater Lanterns.epub")
    check(not ok and tostring(err):find("stock broke"), "stock's error still reaches the caller")
    eq(rawget(InfoMessage, "new"), nil, "the notice constructor is restored")
    runTasks()
    eq(#UI.closed, 1, "the painted card times out")
    eq(#opened, 0, "the loader was never scheduled")
    eq(#targets, 0, "a failed handoff never installs a progress target")
    -- Later notices are untouched.
    reset()
    open("/books/Tidewater Lanterns.epub")
    local later = InfoMessage:new{ text = "Saved.", timeout = 0.0 }
    eq(later.text, "Saved.", "a later notice is not a card")
end)

section("refresh and close", function()
    reset()
    local card = open("/books/Tidewater Lanterns.epub")
    eq(#UI.dirty, 1, "one refresh")
    local d = UI.dirty[1]
    eq(d.w, card, "of the card"); eq(d.mode, "ui", "ui waveform"); eq(d.dither, true, "dithered: a cover shows")
    eq(d.region.x, 152, "region x"); eq(d.region.y, 697, "region y")
    eq(d.region.w, 960, "region w"); eq(d.region.h, 286 + 5, "the card and its shadow")
    eq(UI.repaints, 1, "stock's forced repaint is the one paint")
    -- Stock's timeout 0.0 closes it on the next pass; the reader then loads.
    eq(UI.scheduled[1].t, 0.0, "closed with stock's timeout")
    local before = freed
    runTasks()
    eq(UI.closed[1], card, "the card closes")
    eq(UI.dirty[2].w, nil, "its area repaints from below")
    eq(UI.dirty[2].region.h, 291, "the card's area")
    check(freed > before, "its widgets are freed")
    eq(opened[1], "/books/Tidewater Lanterns.epub", "and the reader opens the book")
end)

-- ── Label color ─────────────────────────────────────────────────────────
section("label color: palettes, grayscale, night", function()
    reset()
    local function labelOf() return open("/books/Tidewater Lanterns.epub").parts[2].widget.fgcolor end
    local function rgbOf(c) return ("%02X%02X%02X"):format(c.r, c.g, c.b) end
    local function isRGB(c) local ok, r = pcall(function() return c.r end); return ok and r ~= nil end
    local sage = Theme.resolved().label
    local c = labelOf()
    check(isRGB(c), "color screen: an RGB label")
    eq(rgbOf(c), ("%02X%02X%02X"):format(sage[1], sage[2], sage[3]), "Sage: the label token")
    reset()
    store.kobo_theme_palette = "terracotta"
    Theme.invalidate()
    local terra = Theme.resolved().label
    c = labelOf()
    eq(rgbOf(c), ("%02X%02X%02X"):format(terra[1], terra[2], terra[3]), "Terracotta: its label token")
    check(rgbOf(c) ~= rgbOf({ r = sage[1], g = sage[2], b = sage[3] }), "Terracotta differs from Sage")
    reset()
    screen.color = false
    c = labelOf()
    check(not isRGB(c), "grayscale: a gray")
    eq(c:getColor8().a, math.floor(0.299 * sage[1] + 0.587 * sage[2] + 0.114 * sage[3] + 0.5), "the token's luma")
    reset()
    screen.night_mode = true
    Theme.invalidate()
    c = labelOf()
    check(not isRGB(c), "night: the label paints its gray, as the popup rule")
    reset()
    screen.night_mode = true
    store.kobo_theme_night_hues = true
    Theme.invalidate()
    c = labelOf()
    check(isRGB(c), "night with Keep palette hues: the accent")
end)

-- ── The cover decode bound ──────────────────────────────────────────────
section("cover decode: cache first, logged, bounded", function()
    reset()
    open("/books/Tidewater Lanterns.epub")
    eq(decodes, 1, "an uncached cover is decoded once")
    local line = hasLog("Fern opening card: shown in")
    check(line and line:find("book info 5 ms, cover decoded", 1, true), "the open is logged with the book-info time: " .. tostring(line))
    logs = {}
    open("/books/Tidewater Lanterns.epub")
    eq(decodes, 1, "the second open uses the cached cover")
    check(hasLog("cover cached"), "logged as cached")
    -- A slow first Storyteller cover (fitted and saved once) keeps the bound open.
    decode_ms = 150
    open("/books/storyteller.epub")
    eq(decodes, 2, "the Storyteller cover is shown")
    check(not hasLog("uncached covers skipped"), "its one-time fitting does not trip the bound")
    decodes = 1
    -- A slow decode: later uncached covers are skipped.
    open("/books/long.epub")
    eq(decodes, 2, "the slow decode still shows its cover")
    check(hasLog("uncached covers skipped"), "the bound is logged")
    local card = open("/books/no author.epub")
    eq(decodes, 2, "after a slow decode, an uncached cover is not decoded")
    eq(no_cover_reads, 1, "title and author come without the cover")
    eq(#images, 4, "so this card has no cover")
    eq(card.parts[2].widget.text, "The Glass Orchard", "but the title from the database")
    check(hasLog("cover skipped"), "logged as skipped")
    open("/books/Tidewater Lanterns.epub")
    eq(#images, 5, "a cached cover still shows after the bound")
end)

section("saved reading progress is independent of the cover cache", function()
    local path = "/books/Tidewater Lanterns.epub"
    local bar, previous = mods.fern_loading_bar, mods.fern_home_progress
    local saved, painted, reads = nil, {}, 0
    mods.fern_home_progress = { progressOf = function(file)
        eq(file, path, "progress lookup uses the opening book")
        reads = reads + 1
        return saved
    end }
    bar.paint = function(_, _, _, _, _, part) painted[#painted + 1] = part end
    reset()
    for _, part in ipairs{ 0, 0.42, 1 } do
        saved = part > 0 and { part = part } or nil
        open(path)
        eq(painted[reads], part, "unopened, partially read or finished")
        check(targets[#targets].fixed, "engine cannot replace reading progress")
        runTasks()
    end
    eq(decodes, 1, "three opens share a single cover decode")
    eq(reads, 3, "one fresh lookup per open")
    eq(#painted, 3, "one draw per open")
    mods.fern_home_progress, bar.paint = previous, nil
end)

-- ── Step 2: the progress target ─────────────────────────────────────────
section("progress target: set after the paint, dropped at the end", function()
    reset()
    local card = open("/books/Tidewater Lanterns.epub")
    eq(#targets, 1, "the slot becomes the loading bar's target")
    local t = targets[1]
    local slot = card:slotRect()
    check(t and t.x == slot.x and t.y == slot.y and t.w == slot.w and t.h == slot.h, "the painted slot's rectangle")
    runTasks()
    eq(targets[2], false, "the end of the open drops it")
    -- A failing open drops it too, and its error still reaches stock's coroutine.
    reset()
    open("/books/Tidewater Lanterns.epub")
    open_failure = "no reader engine"
    local ok, err = pcall(runTasks)
    open_failure = nil
    check(not ok and tostring(err):find("no reader engine"), "the open's error is passed on")
    eq(targets[2], false, "a failing open drops the target")
    -- Without the loading bar patch: nothing to hand over, nothing breaks.
    reset()
    local bar = mods.fern_loading_bar
    mods.fern_loading_bar = nil
    open("/books/Tidewater Lanterns.epub")
    runTasks()
    mods.fern_loading_bar = bar
    eq(#targets, 0, "without the loading bar patch: no target")
    eq(opened[1], "/books/Tidewater Lanterns.epub", "and the book still opens")
end)

print(("book-opening-card: %d checks, %d failures"):format(checks, failures))
if failures > 0 then os.exit(1) end
