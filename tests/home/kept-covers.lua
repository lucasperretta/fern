-- run-host:
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- tier: everyday
--[[
The covers Home keeps so that turning back to a page is fast. They run through stock's ImageWidget and pure-Lua
Blitbuffer; only the image decoder is a stand-in (made-up pixels, no book art). The grid's part, which finishes a
cover before it is kept, is in finished-covers.lua; here the cover is kept as it was decoded.
  - Every tile, decoded at turn time or kept, paints exactly the pixels of a fresh stock decode.
  - Nothing is decoded ahead of time: a build schedules no work, an unseen page decodes its covers, and a page
    already shown decodes nothing.
  - At most three pages are kept, room is made before each decode (also in jumps), and free memory is checked
    before each decode.
  - A failed decode shows the stock fallback, is not kept, and is decoded again next time. A changed file, the
    scaler setting and a new size each make a new decode. Closing Home frees what no tile shows, and never a
    bitmap a tile on screen shows.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader({ ui = "stock", color = false, scale = function(n) return n end })
local ffi = require("ffi")
require("logger").warn = function() end -- the failed decodes below

local free_bytes = 512 * 1048576
require("util").calcFreeMem = function() return free_bytes, 1024 * 1048576 end
T.module("document/documentregistry", { isImageFile = function() return true end })
local files = {} -- path -> { size, modification }
require("libs/libkoreader-lfs").attributes = function(path, field)
    local file = files[path]
    if not file then return nil end
    local attr = { mode = "file", size = file.size, modification = file.modification }
    if field then return attr[field] end
    return attr
end

local BB = require("ffi/blitbuffer")
local decodes = 0
local fail_next = {} -- path -> true: its next decode fails, as a broken read would
local on_decode -- called before each decode
T.module("ui/renderimage", {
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
        local scaled = bb:scale(math.floor(w), math.floor(h))
        if free_orig ~= false then bb:free() end
        return scaled
    end,
    renderCheckerboard = function(_, w, h, bb_type)
        local bb = BB.new(w or 800, h or 800, bb_type or BB.TYPE_BB8)
        bb:paintRect(0, 0, 400, 400, BB.COLOR_WHITE)
        return bb
    end,
})
local ImageWidget = require("ui/widget/imagewidget")

-- ── The covers ──────────────────────────────────────────────────────────
local Tile = dofile(T.repo .. "/patches/storyteller-home/StorytellerHomeTile.lua")
local decoded = Tile._kept()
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

-- The pixels and placement a stock decode gives (without kept covers).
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

-- A tile as the grid builds it: what shapes the cover is in its key, and a decoded cover is handed over.
local function updateTile(tile)
    local legacy = G_reader_settings:isTrue("legacy_image_scaling") and "legacy" or ""
    if not Tile.update(tile, controller, FakeCover, W .. "|" .. H .. "|" .. legacy) then return false end
    local art = tile._storyteller_frame[1]
    if art._fern_source then
        Tile.keep(art._fern_source, art._bb, {})
        art._bb_disposable = false
    end
    return true
end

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
        T.check(updateTile(tile), "tile " .. index .. " builds")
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
            T.check(same, label .. ": " .. art.file .. " paints the stock pixels")
            reference:free()
        end
    end
end

-- A cold page decodes each cover once, as before, with the stock pixels.
T.check(buildPage(1) == PER, "a cold page decodes each of its covers once")
samePixels("cold page")
-- Nothing is decoded ahead of time: no work is left for idle time.
T.check(#k.ui.manager._task_queue == 0, "a page build schedules no work: " .. #k.ui.manager._task_queue .. " task(s)")
T.check(Tile.afterPage == nil, "there is no idle decoding step")

-- An unseen page decodes as before; a page already shown decodes nothing.
T.check(buildPage(2) == PER - 1, "an unseen page decodes its covers (one has no cover file)")
samePixels("unseen page")
local made_up = tiles[2]._storyteller_frame[1]
T.check(made_up.file == nil and made_up.filename == "Made-up " .. (PER + 2), "a book without a cover file keeps its made-up cover")
T.check(buildPage(1) == 0 and buildPage(2) == 0, "turning back and forth decodes nothing")
samePixels("kept page")
T.check(#k.ui.manager._task_queue == 0, "turning back and forth schedules no work")

-- Jumps: room is made before each decode, so the limit holds at every moment.
peak = 0
T.check(buildPage(3) == PER and buildPage(4) == PER and buildPage(5) == PER, "unseen pages decode their covers")
T.check(peak <= LIMIT, "never more than three pages of covers alive, even mid-build: " .. peak)
T.check(decodedCount() <= LIMIT, "at most three pages are kept: " .. decodedCount())
for key in pairs(decoded) do
    local index = tonumber(key:match("/covers/(%x+)%."), 16)
    local number = math.floor((index - 1) / PER) + 1
    T.check(number >= 3 and number <= 5, "the three latest pages are kept, not page " .. number)
end
peak = 0
T.check(buildPage(1) == PER, "a jump back to an evicted page decodes it")
T.check(peak <= LIMIT, "a jump with the cache full stays within the limit: " .. peak)
samePixels("jump")

-- A changed file decodes again, with its new pixels.
local changed = books[1].cover
files[changed].modification = files[changed].modification + 60
T.check(buildPage(1) == 1, "a changed cover file is decoded again")
samePixels("changed file")

-- Changed while its page is shown: the tile that still shows the old cover keeps its pixels.
local old = tiles[1]._storyteller_frame[1]
files[changed].modification = files[changed].modification + 60
T.check(updateTile({ entry = table_items[1], width = W, height = H, menu = menu, _underline_container = {} }),
    "a tile drawn again on the same page takes the new cover")
T.check(old._bb:getAllocated() ~= 0, "the old cover is not freed while a tile may show it")

-- The scaler setting is part of the bitmap.
G_reader_settings:makeTrue("legacy_image_scaling")
T.check(buildPage(1) == PER, "the legacy scaler setting makes a new decode")
samePixels("legacy scaler")
G_reader_settings:delSetting("legacy_image_scaling")

-- A new tile size makes a new decode.
W, H = 230, 345
menu.item_width, menu.item_height = W, H
peak = 0
T.check(buildPage(4) == PER, "a new tile size makes a new decode")
T.check(peak <= LIMIT, "a new size stays within the limit: " .. peak)
samePixels("new size")

-- Free memory is checked before each decode: when it falls under the floor in
-- the middle of a build, earlier pages are let go and nothing more is kept.
local seen_decodes = 0
on_decode = function(path)
    watchPeak()
    seen_decodes = seen_decodes + 1
    if seen_decodes == 4 then free_bytes = 64 * 1048576 end
end
T.check(buildPage(1) == PER, "a page decodes all its covers with low memory, as before")
samePixels("low memory")
T.check(decodedCount() == 4, "after memory runs low, only the covers kept before it remain: " .. decodedCount())
T.check(buildPage(1) == PER - 4, "with memory still low, the covers that were not kept decode again")
T.check(decodedCount() == 4, "with memory still low, nothing more is kept: " .. decodedCount())
free_bytes = 512 * 1048576
on_decode = watchPeak

-- A failed decode shows the stock fallback for that draw and is never kept.
local failing = books[PER + 1].cover
fail_next[failing] = true
buildPage(2)
local fallback = tiles[1]._storyteller_frame[1]
fail_next[failing] = true
local reference = stockArtwork(failing)
T.check(fallback.file == failing and fallback._bb and fallback._bb:getType() == BB.TYPE_BB8
    and pixels(fallback) == pixels(reference), "a failed decode shows the stock fallback, as before")
reference:free()
for key in pairs(decoded) do
    T.check(not key:find(failing, 1, true), "a failed decode is not kept")
end
T.check(buildPage(2) == 1, "the next visit decodes the failed cover again (and only it)")
samePixels("after a failed decode")

-- Closing Home frees what no tile shows and leaves the tiles on screen intact.
local shown = {}
for _, tile in ipairs(tiles) do
    local art = tile._storyteller_frame[1]
    if art.file then shown[#shown + 1] = { art = art, pixels = pixels(art) } end
end
Tile.release()
T.check(decodedCount() == 0, "closing Home empties the kept covers")
local intact = true
for _, item in ipairs(shown) do intact = intact and pixels(item.art) == item.pixels end
T.check(intact, "closing Home never frees a bitmap a tile on screen still shows")
T.check(buildPage(2) == PER - 1, "Home opened again decodes its page")
samePixels("reopened")
T.finish()
