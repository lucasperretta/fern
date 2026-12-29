-- run-host:
-- covers: patches/FernHills.lua
-- covers: assets/home-backgrounds/catalog.lua patches/2-clean-library-grid.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua patches/KoboTheme.lua patches/storyteller-home/*.lua
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
--[[
The finished covers Home keeps: a page shown before scales, decodes and unpacks nothing, and its picture is byte for
byte the one a fresh build paints, also after anything a cover rests on has changed. For Storyteller covers, covers
from Cover browser's database and the current book. What is kept, and for how long: kept-covers.lua.
Real: the grid with Hardcover, the current book's card, stock's tiles, ImageWidget and painting. Stand-ins: made-up
artwork, a plain scaler and its older form, and Cover browser's database (in memory).
A fresh build is one after everything kept is let go, with little free memory, where Home keeps nothing.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local ffi = require("ffi")
local k = T.koreader({ ui = "stock", width = 632, height = 840, settings = { show_parent_folder = false, library_show_shelves = false,
    library_home_background = "off" } })
local home, BB, settings = T.use("grid"), require("ffi/blitbuffer"), G_reader_settings
for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
local free = 512
require("util").calcFreeMem = function() return free * 1048576, 1024 * 1048576 end
home.addBooks(40) -- 4 × 3: four pages with the current book's row
home.link("patches")

-- Artwork of its own for each source and each version of it. work counts what a turn does to covers.
local work = { scaled = 0, decoded = 0, unpacked = 0 }
local function art(source, w, h)
    local seed = 7
    for i = 1, #source do seed = (seed * 31 + source:byte(i)) % 65521 end
    local bb = BB.new(w, h, BB.TYPE_BBRGB32)
    for band = 0, 11 do
        seed = (seed * 75 + 74) % 65537
        bb:paintRectRGB32(0, math.floor(band * h / 12), w, math.ceil(h / 12), BB.ColorRGB32(seed % 256, seed % 241, seed % 199, 255))
        bb:paintRectRGB32(band * 9, band * 13, 21, 34, BB.ColorRGB32(seed % 97, seed % 256, seed % 151, 255))
    end
    return bb
end
local images = require("ui/renderimage")
function images:scaleBlitBuffer(bb, w, h, free_orig)
    if bb:getWidth() == w and bb:getHeight() == h then return bb end
    work.scaled = work.scaled + 1
    local scaled = bb:scale(w, h)
    if settings:isTrue("legacy_image_scaling") then scaled:paintRectRGB32(3, 3, 9, 9, BB.ColorRGB32(1, 2, 3, 255)) end
    if free_orig ~= false then bb:free() end
    return scaled
end
local files, broken = {}, nil -- the Storyteller covers' versions
function images:renderImageFile(path)
    work.decoded = work.decoded + 1
    if path ~= broken then return art(path .. files[path], 176, 264) end
end
function images:renderCheckerboard(w, h) return BB.new(w or 176, h or 264, BB.TYPE_BB8) end
T.module("document/documentregistry", { hasProvider = function() return true end, isImageFile = function() return true end,
    getProvider = function() return {} end })
local lfs = require("libs/libkoreader-lfs")
local attributes = lfs.attributes
function lfs.attributes(path, field)
    if not files[path] then return attributes(path, field) end
    local found = { mode = "file", size = 100, modification = files[path] }
    if field then return found[field] end
    return found
end

-- Cover browser's database: a book read again gets a new row number.
local db, records, last = require("bookinfomanager"), {}, 0
local function index(path, name, shape)
    last = last + 1
    records[path] = { bcid = last, art = name or path, w = shape and shape[1] or 200, h = shape and shape[2] or 300 }
end
for path, mode in pairs(home.files) do if mode == "file" then index(path) end end
index("/library/book07.epub", "a little short", { 200, 280 }) -- cropped, within the usual limit
local connections = 0
function db.openDbConnection(self)
    if self.db_conn then return end
    connections = connections + 1
    local connection = {}
    self.db_conn = connection
    function connection.prepare()
        return { bind = function(query, folder, name) query.path = folder .. name; return query end,
            step = function(query)
                assert(not connection.closed, "the query's connection is closed")
                return records[query.path] and { records[query.path].bcid }
            end,
            clearbind = function(query) return query end, reset = function() end }
    end
end
function db.closeDbConnection(self)
    if self.db_conn then self.db_conn.closed, self.db_conn = true, nil end
end
function db.deleteDb(self) -- the books are read again in the same order, so they get the same numbers
    self:closeDbConnection()
end
local handed = {}
function db.getBookInfo(self, path, with_cover)
    self:openDbConnection()
    local record = records[path]
    if not record then return end
    local info = { title = record.art, authors = "An Author", cover_fetched = "Y", has_cover = "Y", cover_w = record.w,
        cover_h = record.h, ignore_cover = record.hidden }
    if with_cover then
        work.unpacked = work.unpacked + 1
        info.cover_bb = art(record.art, record.w, record.h)
        handed[#handed + 1] = info.cover_bb
    end
    return info
end

settings:saveSetting("lastfile", "/library/book05.epub")
home.start()
local Theme = T.module("kobo_theme", T.patch("KoboTheme"))
local chooser = home.show()
local controller, covers = chooser._storyteller_home, {}
function controller:watchCover(book) return covers[book] end
-- Every other book has a Storyteller cover, the rest their own.
local entries = {}
for i, entry in ipairs(chooser.item_table) do
    entries[entry.path] = entry
    if i % 2 == 0 then
        local book = { title = "Made-up " .. i, author = "" }
        entry.storyteller_cover_book, covers[book] = book, "/covers/" .. i .. ".webp"
        files[covers[book]] = 1
    end
end
T.eq(chooser.page_num, 4, "Home has four pages")
T.check(chooser._fern_hardcover, "Hardcover is on")

local Tile = T.upvalue(chooser._updateItemsBuildUI, "StorytellerTile")

local function show(page)
    for name in pairs(work) do work[name] = 0 end
    chooser:onGotoPage(page)
    home.paint()
    return ffi.string(k.screen.bb.data, tonumber(k.screen.bb.stride) * k.screen.bb.h)
end
local function worked() return work.scaled .. " scaled, " .. work.decoded .. " decoded, " .. work.unpacked .. " unpacked" end
local NOTHING = "0 scaled, 0 decoded, 0 unpacked"
local function fresh(page)
    Tile.release()
    free = 64
    local picture = show(page)
    free = 512
    T.check(work.decoded + work.unpacked == #home.tiles() and next((Tile._kept())) == nil, "a fresh build reads its covers: " .. worked())
    return picture
end

-- The same picture, for no work.
local want = { fresh(1), fresh(2), fresh(3), fresh(4) }
T.check(show(1) and home.tiles()[1]._fern_current_painted, "the first page has the current book's card")
for page = 1, 3 do T.check(show(page) == want[page], "page " .. page .. ", first visit: a fresh build's picture") end
for _, page in ipairs({ 1, 2, 3, 2, 1 }) do
    T.check(show(page) == want[page], "page " .. page .. " again: the same picture")
    T.eq(worked(), NOTHING, "page " .. page .. " again")
end
for _, bb in ipairs(handed) do bb:free() end -- the unpacked covers are gone, as after a collection
T.check(show(1) == want[1] and show(2) == want[2], "a kept cover doesn't rest on the one it was made from")
db:closeDbConnection() -- as stock does before it reads books in the background
T.check(show(1) == want[1], "after the database was closed: the same picture")
T.eq(worked(), NOTHING, "after the database was closed")
-- Stock's tile frees the cover it was handed for a book whose cover is hidden.
records["/library/book01.epub"].hidden = "Y"
show(2)
show(1)
for key, entry in pairs(Tile._kept()) do T.check(entry.bb:getAllocated() == 1, "a hidden cover's kept bitmap is still there: " .. key) end
records["/library/book01.epub"].hidden = nil
show(2)
T.check(show(1) == want[1] and worked() == NOTHING, "a cover hidden and shown again is the kept one")
show(4)
local count = 0
for _ in pairs(Tile._kept()) do count = count + 1 end
T.check(count <= 36, "three pages of covers at most: " .. count)
T.check(show(3) == want[3] and worked() ~= NOTHING, "a fourth page takes the place of the oldest")

-- Whatever a cover rests on: the next picture is a fresh build's.
local function changed(name, change, same)
    show(2)
    local old = show(1)
    show(2)
    change()
    local got = show(1)
    local cost = worked()
    T.check(got == fresh(1), name .. ": the picture of a fresh build")
    T.check((got == old) == (same or false), name .. ": " .. (same and "the same" or "another") .. " picture")
    return cost
end
local function setting(key, value) return function() settings:saveSetting(key, value); chooser:updateItems() end end
local remote, own, current = "/library/book02.epub", "/library/book01.epub", "/library/book05.epub"
local remote_cover = covers[entries[remote].storyteller_cover_book]
T.eq(changed("nothing", function() end, true), NOTHING, "nothing changed")
T.eq(changed("a new Storyteller cover", function() files[remote_cover] = 2 end), "2 scaled, 1 decoded, 0 unpacked", "only it is made again")
T.eq(changed("a book read again, with a cover of the same size", function() index(own, "another cover") end),
    "2 scaled, 0 decoded, 1 unpacked", "only it is made again")
T.check(changed("the current book read again", function() index(current, "a new edition") end) ~= NOTHING, "the current book's cover is made again")
changed("a new database with the same numbers", function()
    db:deleteDb()
    records[own].art = "changed before the database was deleted"
end)
changed("a hidden cover", function() records[own].hidden = "Y" end)
changed("a shown cover", function() records[own].hidden = nil end)
changed("a wide cover", function() index(own, "wide", { 300, 200 }) end)
changed("another crop", setting("library_grid_crop_tolerance", 0))
changed("Hardcover off", setting("library_hardcover", false))
changed("Hardcover on", setting("library_hardcover", true))
changed("another cover grid", function() home.layout(5, 3) end)
changed("the first cover grid", function() home.layout(4, 3) end)
changed("wider margins", setting("library_grid_side_margin", 40))
changed("the scaler", setting("legacy_image_scaling", true))
T.eq(changed("Night mode", function() k.screen:toggleNightMode() end), NOTHING, "Night mode is painted over the cover")
changed("day", function() k.screen:toggleNightMode() end)
T.eq(changed("another palette", function()
    local resolved = Theme.resolved
    function Theme.resolved(...)
        local tokens = {}
        for name, value in pairs(resolved(...)) do tokens[name] = value end
        tokens.ink, tokens.paper = { 90, 20, 20 }, { 250, 230, 180 }
        return tokens
    end
end), NOTHING, "a palette is painted over the cover")
changed("a Storyteller cover for a book that had its own", function()
    local book = { title = "Linked", author = "" }
    entries[own].storyteller_cover_book, covers[book], files["/covers/new.webp"] = book, "/covers/new.webp", 1
end)

-- A cover that can't be read shows stock's fallback that once.
broken, files[remote_cover] = remote_cover, 3
local fallback = show(1)
broken = nil
local good = show(1)
T.check(good ~= fallback and good == fresh(1), "a cover that failed is not kept")

-- A selected book is dimmed, not kept as something else.
entries["/library/book03.epub"].dim = true
T.check(show(1) == fresh(1), "a selected book")
entries["/library/book03.epub"].dim = nil
T.check(show(1) == fresh(1), "and no longer selected")

-- A database that answers no row number: nothing local is kept, and nothing else changes.
show(2)
db.closeDbConnection(db)
db.openDbConnection = function() end
records["/library/book03.epub"].art = "unnumbered"
T.check(show(1) == fresh(1), "without row numbers a page is built afresh")
T.check(connections >= 1, "the database was asked")
T.finish()
