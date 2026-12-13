-- run-host: {repo} {stock}
--[[
Faster Home page turns (R69): the kept Home covers
(patches/storyteller-home/StorytellerHomeTile.lua) and the merged page-button
turns (patches/2-clean-library-grid.lua).

Usage: luajit tests/storyteller-home-page-speed.lua <repo root> <stock koreader root>

Covers run through the stock ImageWidget and the stock pure-Lua Blitbuffer;
only the image decoder is a stand-in (made-up pixels, no book art), and its
scaler is the Blitbuffer's own. Checks:
  - every tile, decoded at turn time or kept, paints exactly the pixels of a
    fresh stock decode (same bytes, size, offsets)
  - nothing is decoded ahead of time: a build schedules no work, an unseen
    page decodes as before, and a page already shown decodes nothing
  - at most three pages are kept, room is made before each decode (also in
    jumps), and free memory is checked before each decode
  - a failed decode shows the stock fallback, is not kept, and is decoded
    again next time; a changed file, the scaler setting and a new size make
    a new decode; closing Home frees what no tile shows, and never a bitmap a
    tile on screen shows
  - page-button turns read together draw the final page once, in the last
    turn; any other input (tap, hold, swipe) first gets the page drawn; swipes,
    a lone turn, a turn outside input and a turn off Home are the stock ones
]]
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root")
package.path = stock .. "/frontend/?.lua;" .. stock .. "/?.lua;" .. package.path
local ffi = require("ffi")
local mods = package.loaded

local failures, checks = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then
        failures = failures + 1
        io.stderr:write("FAIL: " .. message .. "\n")
    end
end

-- ── Stand-ins ───────────────────────────────────────────────────────────
mods["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end,
    template = function(s) return s end }
mods.logger = { dbg = function() end, info = function() end, warn = function() end, err = function() end }
local legacy = false
G_reader_settings = { isTrue = function(_, key) return key == "legacy_image_scaling" and legacy end }
mods.dbg = setmetatable({}, { __index = function() return function() end end, __call = function() end })
mods.gettext = setmetatable({}, { __call = function(_, s) return s end })
local free_bytes = 512 * 1048576
mods.util = {
    getFileNameSuffix = function(file) return file:match("%.([^./]+)$") end,
    calcFreeMem = function() return free_bytes, 1024 * 1048576 end,
}
mods.cache = { new = function() return { check = function() end, insert = function() end } end }
mods["document/documentregistry"] = { isImageFile = function() return true end }
local screen = { bb = { getType = function() return require("ffi/blitbuffer").TYPE_BB8 end }, getWidth = function() return 1264 end, getHeight = function() return 1680 end,
    scaleByDPI = function(_, n) return n end, scaleBySize = function(_, n) return n end }
mods.device = { screen = screen }

-- Files: path -> { size, modification }.
local files = {}
mods["libs/libkoreader-lfs"] = { attributes = function(path, field)
    local file = files[path]
    if not file then return nil end
    local attr = { mode = "file", size = file.size, modification = file.modification }
    if field then return attr[field] end
    return attr
end }

-- The task queue: scheduleIn records the delay; run() runs what is due.
local queue = {}
local UIManager = {}
function UIManager:scheduleIn(seconds, action) queue[#queue + 1] = { delay = seconds, action = action } end
function UIManager:nextTick(action) return self:scheduleIn(0, action) end
function UIManager:handleInputEvent(event) event.run() end
local function runTasks(limit)
    local ran = 0
    while queue[1] and ran < (limit or math.huge) do
        local task = table.remove(queue, 1)
        task.action()
        ran = ran + 1
    end
    return ran
end
mods["ui/uimanager"] = UIManager

local BB = require("ffi/blitbuffer")
local decodes, scales = 0, 0
local fail_next = {} -- path -> true: its next decode fails, as a broken read would
local on_decode -- called before each decode
mods["ui/renderimage"] = {
    renderImageFile = function(_, path)
        if on_decode then on_decode(path) end
        if not files[path] or fail_next[path] then
            fail_next[path] = nil
            return nil
        end
        decodes = decodes + 1
        -- Made-up art, different for each file and each version of it.
        local seed = files[path].modification
        for i = 1, #path do seed = (seed * 31 + path:byte(i)) % 65521 end
        local bb = BB.new(352, 528, BB.TYPE_BBRGB32)
        bb:fill(BB.ColorRGB32(seed % 256, (seed * 7) % 256, (seed * 13) % 256, 0xFF))
        for band = 0, 7 do
            bb:paintRectRGB32(band * 40, band * 60, 60, 90,
                BB.ColorRGB32((seed + band * 37) % 256, (band * 29) % 256, (seed * band) % 256, 0xFF))
        end
        return bb
    end,
    scaleBlitBuffer = function(_, bb, w, h, free_orig)
        scales = scales + 1
        local scaled = bb:scale(math.floor(w), math.floor(h))
        if free_orig ~= false then bb:free() end
        return scaled
    end,
    renderCheckerboard = function(_, w, h, bb_type)
        local bb = BB.new(w or 800, h or 800, bb_type or BB.TYPE_BB8)
        bb:paintRect(0, 0, 400, 400, BB.COLOR_WHITE)
        return bb
    end,
}
local ImageWidget = require("ui/widget/imagewidget")
local function container() return { new = function(_, o)
    o.free = function(self) if self[1] and self[1].free then self[1]:free() end end
    return o
end } end
mods["ui/widget/container/centercontainer"] = container()
mods["ui/widget/container/framecontainer"] = { new = function(_, o)
    o.getSize = function(self) return self[1]:getSize() end
    o.free = function(self) if self[1].free then self[1]:free() end end
    return o
end }
mods["ui/widget/iconwidget"] = container()

-- ── The covers ──────────────────────────────────────────────────────────
local Tile = dofile(root .. "/patches/storyteller-home/StorytellerHomeTile.lua")
local decoded = Tile._decoded()
local function decodedCount()
    local n = 0
    for _ in pairs(decoded) do n = n + 1 end
    return n
end

-- A Home of 5 pages of 4 x 3 at the device size: 302 x 453 tiles.
local PER, PAGES, W, H = 12, 5, 302, 453
local LIMIT = 3 * PER
local books, table_items = {}, {}
for i = 1, PER * PAGES do
    local path = "/covers/" .. string.format("%064x", i) .. (i % 3 == 0 and ".jpg" or ".webp")
    files[path] = { size = 40000 + i, modification = 1000 + i }
    books[i] = { title = "Made-up " .. i, author = "", cover = path }
    table_items[i] = { storyteller_book = books[i], storyteller_uuid = "u" .. i }
end
-- One remote book with no cover yet: the made-up cover stays.
files[books[PER + 2].cover] = nil

local controller = {
    coverFor = function(_, book) return files[book.cover] and book.cover or nil end,
    watchCover = function(self, book) return self:coverFor(book) end,
}
local menu = { perpage = PER, page = 1, page_num = PAGES, item_width = W, item_height = H,
    item_table = table_items, _storyteller_home = controller }
local FakeCover = { new = function(_, o)
    o.getSize = function(self) return { w = self.width, h = self.height } end
    return o
end }

-- The pixels and placement a stock decode gives (the tile code before R69).
local function stockArtwork(file)
    local target_w = math.max(1, math.min(W, math.floor(H * 2 / 3)))
    local art = ImageWidget:new{ file = file, width = target_w, height = H, scale_factor = 0, file_do_cache = false }
    art:_render()
    art.width, art.height = art:getCurrentWidth(), art:getCurrentHeight()
    art._offset_x, art._offset_y = 0, 0
    return art
end
local function pixels(widget)
    local size = widget:getSize()
    local canvas = BB.new(size.w + 8, size.h + 8, BB.TYPE_BBRGB32)
    canvas:fill(BB.ColorRGB32(1, 2, 3, 0xFF))
    widget:paintTo(canvas, 4, 4)
    local bytes = ffi.string(canvas.data, canvas.stride * canvas.h)
    canvas:free()
    return bytes, size.w, size.h
end

-- The most covers alive at once while decoding: the kept ones plus the one being made.
local peak = 0
local function watchPeak() peak = math.max(peak, decodedCount() + 1) end
on_decode = watchPeak

local tiles = {}
local function buildPage(number)
    menu.page = number
    for _, tile in ipairs(tiles) do
        if tile._underline_container[1] then tile._underline_container[1]:free() end
    end
    tiles = {}
    Tile.beginPage(PER)
    local before = decodes
    for index = (number - 1) * PER + 1, number * PER do
        local tile = { entry = table_items[index], width = W, height = H, menu = menu, _underline_container = {} }
        check(Tile.update(tile, controller, FakeCover), "tile " .. index .. " builds")
        tiles[#tiles + 1] = tile
    end
    return decodes - before
end

local function samePixels(label)
    for _, tile in ipairs(tiles) do
        local art = tile._storyteller_frame[1]
        if art.file then
            local reference = stockArtwork(art.file)
            local got, gw, gh = pixels(art)
            local want, ww, wh = pixels(reference)
            local same = got == want and gw == ww and gh == wh
                and art._offset_x == reference._offset_x and art._offset_y == reference._offset_y
            check(same, label .. ": " .. art.file .. " paints the stock pixels")
            reference:free()
        end
    end
end

-- A cold page decodes each cover once, as before, with the stock pixels.
check(buildPage(1) == PER, "a cold page decodes each of its covers once")
samePixels("cold page")
-- Nothing is decoded ahead of time: no work is left for idle time (R69 review 3).
check(#queue == 0, "a page build schedules no work: " .. #queue .. " task(s)")
check(Tile.afterPage == nil, "there is no idle decoding step")

-- An unseen page decodes as before; a page already shown decodes nothing.
check(buildPage(2) == PER - 1, "an unseen page decodes its covers (one has no cover file)")
samePixels("unseen page")
local made_up = tiles[2]._storyteller_frame[1]
check(made_up.file == nil and made_up.filename == "Made-up " .. (PER + 2), "a book without a cover file keeps its made-up cover")
check(buildPage(1) == 0 and buildPage(2) == 0, "turning back and forth decodes nothing")
samePixels("kept page")
check(#queue == 0, "turning back and forth schedules no work")

-- Jumps: room is made before each decode, so the limit holds at every moment (R69 review 4).
peak = 0
check(buildPage(3) == PER and buildPage(4) == PER and buildPage(5) == PER, "unseen pages decode their covers")
check(peak <= LIMIT, "never more than three pages of covers alive, even mid-build: " .. peak)
check(decodedCount() <= LIMIT, "at most three pages are kept: " .. decodedCount())
for key in pairs(decoded) do
    local index = tonumber(key:match("/covers/(%x+)%."), 16)
    local number = math.floor((index - 1) / PER) + 1
    check(number >= 3 and number <= 5, "the three latest pages are kept, not page " .. number)
end
peak = 0
check(buildPage(1) == PER, "a jump back to an evicted page decodes it")
check(peak <= LIMIT, "a jump with the cache full stays within the limit: " .. peak)
samePixels("jump")

-- A changed file decodes again, with its new pixels.
local changed = books[1].cover
files[changed].modification = files[changed].modification + 60
check(buildPage(1) == 1, "a changed cover file is decoded again")
samePixels("changed file")

-- The scaler setting is part of the bitmap.
legacy = true
check(buildPage(1) == PER, "the legacy scaler setting makes a new decode")
samePixels("legacy scaler")
legacy = false

-- A new tile size makes a new decode.
W, H = 230, 345
menu.item_width, menu.item_height = W, H
peak = 0
check(buildPage(4) == PER, "a new tile size makes a new decode")
check(peak <= LIMIT, "a new size stays within the limit: " .. peak)
samePixels("new size")

-- Free memory is checked before each decode: when it falls under the floor in
-- the middle of a build, earlier pages are let go and nothing more is kept.
local seen_decodes = 0
on_decode = function(path)
    watchPeak()
    seen_decodes = seen_decodes + 1
    if seen_decodes == 4 then free_bytes = 64 * 1048576 end
end
check(buildPage(1) == PER, "a page decodes all its covers with low memory, as before")
samePixels("low memory")
check(decodedCount() == 4, "after memory runs low, only the covers kept before it remain: " .. decodedCount())
check(buildPage(1) == PER - 4, "with memory still low, the covers that were not kept decode again")
check(decodedCount() == 4, "with memory still low, nothing more is kept: " .. decodedCount())
free_bytes = 512 * 1048576
on_decode = watchPeak

-- A failed decode shows the stock fallback for that draw and is never kept (R69 review 2).
local failing = books[PER + 1].cover
fail_next[failing] = true
buildPage(2)
local fallback = tiles[1]._storyteller_frame[1]
fail_next[failing] = true
local reference = stockArtwork(failing)
check(fallback.file == failing and fallback._bb and fallback._bb:getType() == BB.TYPE_BB8
    and pixels(fallback) == pixels(reference), "a failed decode shows the stock fallback, as before")
reference:free()
for key in pairs(decoded) do
    check(not key:find(failing, 1, true), "a failed decode is not kept")
end
check(buildPage(2) == 1, "the next visit decodes the failed cover again (and only it)")
samePixels("after a failed decode")

-- Closing Home frees what no tile shows and leaves the tiles on screen intact.
local shown = {}
for _, tile in ipairs(tiles) do
    local art = tile._storyteller_frame[1]
    if art.file then shown[#shown + 1] = { art = art, pixels = pixels(art) } end
end
Tile.release()
check(decodedCount() == 0, "closing Home empties the kept covers")
local intact = true
for _, item in ipairs(shown) do intact = intact and pixels(item.art) == item.pixels end
check(intact, "closing Home never frees a bitmap a tile on screen still shows")
check(buildPage(2) == PER - 1, "Home opened again decodes its page")
samePixels("reopened")

-- ── Merged turns (2-clean-library-grid.lua) ────────────────────────────
-- The patch with stand-ins for the KOReader classes it hooks.
local function class(o)
    o = o or {}
    o.__index = o
    function o:extend(sub) sub = sub or {}; sub.__index = sub; return setmetatable(sub, self) end
    function o:new(sub) sub = self:extend(sub); if sub.init then sub:init() end; return sub end
    return o
end
local builds = {}
local FileChooser = class{}
function FileChooser:onGotoPage(page)
    self.prev_itemnumber = nil
    self.page = page
    self:updateItems(1, true)
    return true
end
function FileChooser:onNextPage()
    return self:onGotoPage(self.page < self.page_num and self.page + 1 or 1)
end
function FileChooser:updateItems()
    self._fern_turn_pending = nil -- as the grid's build does
    builds[#builds + 1] = { chooser = self, page = self.page, handling = self._in_handler }
end
function FileChooser:updatePageInfo() end
local input = { waitEvent = function(_, batch) return batch end }
mods.device = { screen = screen, input = input }
mods["ui/widget/filechooser"] = FileChooser
mods["ui/widget/button"] = class{}
mods.datastorage = { getDataDir = function() return "/nonexistent-r69" end }
mods["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return "/home" end }
local MosaicMenuItem = class{ update = function() end, paintTo = function() end }
local mosaic = { _recalculateDimen = function() end }
function mosaic._updateItemsBuildUI() return MosaicMenuItem end
mods.mosaicmenu = mosaic
mods["ui/widget/container/inputcontainer"] = class{}
mods.bookinfomanager = { getSetting = function() return true end }
local plugin_callback
mods.userpatch = {
    getUpValue = function(fn, name)
        for i = 1, 64 do
            local key, value = debug.getupvalue(fn, i)
            if not key then return end
            if key == name then return value end
        end
    end,
    registerPatchPluginFunc = function(_, fn) plugin_callback = fn end,
}
dofile(root .. "/patches/2-clean-library-grid.lua")
plugin_callback(nil)
local handleInputEvent = UIManager.handleInputEvent

local function chooser(home)
    local c = FileChooser:new{ name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true,
        path = home and "/home" or "/home/books", page = 1, page_num = 9,
        _storyteller_home = home and {} or nil }
    return c
end
-- One UI loop pass: read a batch and handle each event; then (unless asked
-- not to) run the tasks, as the next loop pass would.
local function loop(batch, no_tasks)
    local events = input:waitEvent(batch)
    for _, event in ipairs(events) do handleInputEvent(UIManager, event) end
    if not no_tasks then runTasks() end
end
local function turnOf(c)
    return function()
        c._in_handler = true
        c:onNextPage()
        c._in_handler = false
    end
end
local function pageKey(c, key)
    return { handler = "onKeyPress", args = { { key = key or "RPgFwd", modifiers = {} } }, run = turnOf(c) }
end
local function keyRelease(key)
    return { handler = "onKeyRelease", args = { { key = key or "RPgFwd", modifiers = {} } }, run = function() end }
end
local function swipe(c)
    return { handler = "onGesture", args = { { ges = "swipe", direction = "west" } }, run = turnOf(c) }
end
-- A gesture on a tile: records which page's grid it reached.
local reached
local function onTile(c, ges)
    return { handler = "onGesture", args = { { ges = ges } }, run = function()
        local last = builds[#builds]
        reached = { drawn = last and last.page, page = c.page, pending = c._fern_turn_pending ~= nil }
    end }
end

local home = chooser(true)
builds = {}
loop({ pageKey(home) })
check(#builds == 1 and builds[1].page == 2 and builds[1].handling, "a lone turn draws in its own handler (stock)")

builds = {}
loop({ pageKey(home), pageKey(home), pageKey(home) }, true)
check(#builds == 1 and builds[1].page == 5, "three page-button turns read together draw page 5 once: " .. #builds)
check(builds[1] and builds[1].handling, "the merged turn draws in the last turn's handler, as a single turn")

-- Press and release pairs (a page button sends both) merge the same way.
builds = {}
loop({ pageKey(home), keyRelease(), pageKey(home, "LPgFwd"), keyRelease("LPgFwd") }, true)
check(#builds == 1 and builds[1].page == 7, "press and release pairs merge into one draw of the final page")

-- Any other input first gets the page drawn, so it never reaches the old grid (R69 review 1).
for _, ges in ipairs({ "tap", "hold", "double_tap" }) do
    builds, reached = {}, nil
    home.page = 1
    loop({ pageKey(home), pageKey(home), onTile(home, ges) }, true)
    check(reached and not reached.pending and reached.drawn == 3 and reached.page == 3,
        "a " .. ges .. " after merged turns reaches the grid of the page shown (page 3)")
end
builds, reached = {}, nil
home.page = 1
loop({ pageKey(home), onTile(home, "tap") }, true)
check(#builds == 1 and builds[1].handling and reached and reached.drawn == 2 and not reached.pending,
    "a turn followed by a tap draws at once, in its own handler (stock)")

-- Swipes are the stock ones, alone, together or mixed with page buttons.
builds = {}
home.page = 1
loop({ swipe(home), swipe(home) }, true)
check(#builds == 2 and builds[1].handling and builds[2].handling and builds[2].page == 3,
    "two swipes read together draw two pages, each in its own handler: " .. #builds)
builds = {}
home.page = 1
loop({ pageKey(home), swipe(home) }, true)
check(#builds == 2 and builds[1].page == 2 and builds[2].page == 3 and builds[2].handling,
    "a page-button turn before a swipe draws before the swipe; the swipe draws its own page: " .. #builds)
builds = {}
home.page = 1
loop({ swipe(home), pageKey(home), pageKey(home) }, true)
check(#builds == 2 and builds[1].page == 2 and builds[1].handling and builds[2].page == 4,
    "a swipe draws its own page; the page-button turns after it merge: " .. #builds)

-- A page-button event that turns nothing still leaves the page drawn by the end of the batch.
builds = {}
home.page = 1
loop({ pageKey(home), keyRelease() }, true)
check(#builds == 1 and builds[1].page == 2, "the batch never ends with a page still waiting to be drawn")

builds = {}
local folder = chooser(false)
loop({ pageKey(folder), pageKey(folder), pageKey(folder) })
check(#builds == 3, "turns off Home are the stock ones")

builds = {}
home.page = 9
home:onNextPage()
check(#builds == 1 and home.page == 1, "a turn outside input handling is the stock one (wraps to page 1)")

-- A held turn is dropped when another build draws the page first.
builds = {}
loop({ pageKey(home), { handler = "onKeyPress", args = { { key = "RPgFwd", modifiers = {} } },
    run = function() home:updateItems() end } })
check(#builds == 1, "a held turn already drawn by another build does not draw again")

if failures > 0 then
    io.stderr:write(failures .. " of " .. checks .. " checks failed\n")
    os.exit(1)
end
print("Home page speed: " .. checks .. " checks passed (kept covers, merged page-button turns)")
