-- run-host:
-- covers: patches/2-fern-storyteller-covers.lua patches/FernStorytellerCover.lua
-- tier: everyday
--[[
Every screen shows a book's saved Storyteller cover, as Home does.
  - Which cover: the Book link in the sidecar, else the download record of this file; then the catalog's cover, by
    its hash, else the one saved before it. Without any of these the file's own cover stays.
  - Large screens (sleep screen, Book details, Book cover, listening lock screen) take the full-size copy once it
    is there. A linked book without one leaves a marker that asks Home to fetch it.
  - Lists and cards take a thumbnail through Cover browser's cache: fitted once, kept in memory and as a small PNG.
  - Hidden covers stay hidden, and Cover browser's database keeps the file's cover.
The three cards are in cover-cards.lua. Files are real; images know only their size and where they came from.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader()
local C = T.use("covers")
local Cover = C.load()
C.plugins.run("coverbrowser", {}) -- the plugin loads again with every book: nothing is wrapped twice
local BookInfo, browser = C.BookInfo, C.browser
-- The file an image came from, for a large screen and for a list.
local function large(path, original) return BookInfo:getCoverImage(nil, path, original).path end
local function listed(path) return browser:getBookInfo(path, true) end

T.eq(Cover.pathFor("/books/a.epub"), nil, "without an account there is no Storyteller cover")
T.eq(large("/books/a.epub"), "file of /books/a.epub", "and the file's own shows")

local dir = C.account("https://st.example", "token-1")
local covers, full = dir .. "covers/", dir .. "covers/full/"
C.catalog(dir, { { uuid = "u-down", cover_hash = "aa11" }, { uuid = "u-side", cover_hash = "bb22" },
    { uuid = "u-cached", cover_hash = "cc33", cached_cover = "dd44.webp" }, { uuid = "u-none", cover_hash = "ee55" } })
C.downloads(dir, { ["u-down"] = { path = "/books/down.epub" }, ["u-none"] = { path = "/books/none.epub" },
    ["u-cached"] = { path = "/books/cached.epub" },
    ["u-old"] = { path = "/books/relinked.epub", book = { uuid = "u-old", cover_hash = "aa11" } } })
for _, name in ipairs({ "aa11.jpg", "bb22.webp", "dd44.webp" }) do C.write(covers .. name, "x") end
C.sidecars["/books/side.epub"] = "u-side"
C.sidecars["/books/stray.epub"] = "u-unknown"
C.sidecars["/books/relinked.epub"] = "u-side"

-- ── The downloaded books, for the Sleep screen covers ───────────────────
local names = {}
local listed_books, stamp = Cover.downloads()
for number, book in ipairs(listed_books) do names[number] = book.path .. " " .. book.added end
table.sort(names)
T.eq(table.concat(names, ", "), "/books/cached.epub 0, /books/down.epub 0, /books/none.epub 0, /books/relinked.epub 0", "every downloaded book")
T.eq(select(2, Cover.downloads()), stamp, "the same text while nothing changes")
C.downloads(dir, { ["u-down"] = { path = "/books/down.epub", added_at = 5 }, ["u-none"] = { path = "/books/none.epub", added_at = 9 },
    ["u-cached"] = { path = "/books/cached.epub", added_at = 7 },
    ["u-old"] = { path = "/books/relinked.epub", book = { uuid = "u-old", cover_hash = "aa11" } } })
Cover._reset()
listed_books = Cover.downloads()
T.eq(listed_books[1].path .. listed_books[2].path, "/books/none.epub/books/cached.epub", "the newest first")
local changed = select(2, Cover.downloads())
T.check(changed ~= stamp, "and another text once the list changed")
local lfs = require("libs/libkoreader-lfs")
local attributes = lfs.attributes
function lfs.attributes(file, field) return file .. "/" == full and field == "modification" and 7 or attributes(file, field) end
T.check(select(2, Cover.downloads()) ~= changed, "or a full-size cover arrived in their folder")
lfs.attributes = attributes

-- ── Which cover ─────────────────────────────────────────────────────────
T.eq(Cover.pathFor("/books/down.epub"), covers .. "aa11.jpg", "a downloaded book has its cover by hash")
T.eq(Cover.pathFor("/books/side.epub"), covers .. "bb22.webp", "a linked one too")
T.eq(Cover.pathFor("/books/cached.epub"), covers .. "dd44.webp", "until a new cover arrives the one before it stays")
T.eq(Cover.pathFor("/books/none.epub"), nil, "a cover not saved yet is none")
T.eq(Cover.pathFor("/books/stray.epub"), nil, "nor is one of a book the catalog lacks")
T.eq(Cover.pathFor("/books/other.epub"), nil, "nor of a book not linked")
T.eq(Cover.pathFor("/books/relinked.epub"), covers .. "bb22.webp", "the Book link goes before the download record")
T.eq(Cover.pathFor(nil), nil, "no book, no cover")

-- ── Large screens ───────────────────────────────────────────────────────
C.opened = {}
local image, path = BookInfo:getCoverImage({ file = "/books/down.epub" })
T.check(image.path == covers .. "aa11.jpg" and path == image.path, "the open book shows its Storyteller cover")
T.eq(large("/books/side.epub"), covers .. "bb22.webp", "and a book by its path")
T.eq(table.concat(C.opened, " "), "", "without opening either file for its own cover")
T.eq(large("/books/down.epub", true), "file of /books/down.epub", "Book information's original cover stays the file's")
T.eq(large("/books/other.epub"), "file of /books/other.epub", "as does a book's that is not linked")

-- A cover that changed in Storyteller and is not here yet: the old one shows at its full size too. The new small
-- cover is shown as soon as it is there, and never the old copy beside it.
C.write(full .. "dd44.jpg", "x")
T.eq(large("/books/cached.epub"), full .. "dd44.jpg", "the full-size copy of the cover before stays in use")
C.write(covers .. "cc33.webp", "x")
T.eq(large("/books/cached.epub"), covers .. "cc33.webp", "until the new cover arrives")
C.write(full .. "cc33.jpg", "x")
T.eq(large("/books/cached.epub"), full .. "cc33.jpg", "then its own copy")

-- ── Cover browser's own reading of a book ───────────────────────────────
local read
C.newBrowser()
browser = C.browser
function browser:extractBookInfo(book)
    read = large(book)
    if book == "/books/broken.epub" then error("broken book") end
    return "done"
end
C.plugins.run("coverbrowser", {})
T.eq(browser:extractBookInfo("/books/down.epub"), "done", "its result passes through")
T.eq(read, "file of /books/down.epub", "its database gets the file's cover")
T.check(not pcall(browser.extractBookInfo, browser, "/books/broken.epub"), "so does its error")
T.eq(large("/books/down.epub"), covers .. "aa11.jpg", "afterwards the Storyteller cover shows again")

-- ── Lists ───────────────────────────────────────────────────────────────
local function record(fields)
    local row = { has_cover = "Y", cover_fetched = "Y", cover_w = 200, cover_h = 300 }
    for key, value in pairs(fields or {}) do row[key] = value or nil end
    return row
end
C.records = {
    ["/books/down.epub"] = record({ cover_sizetag = "400x600" }),
    ["/books/side.epub"] = { cover_fetched = "Y" },
    ["/books/pending.epub"] = record({ cover_fetched = false }),
    ["/books/hidden.epub"] = record({ ignore_cover = "Y" }),
    ["/books/other.epub"] = record(),
}
C.sidecars["/books/pending.epub"], C.sidecars["/books/hidden.epub"] = "u-side", "u-side"
C.freed = 0
local info = listed("/books/down.epub")
T.eq(info.cover_bb.path, covers .. "aa11.jpg", "a list shows the Storyteller cover")
T.eq(info.cover_bb.w .. "x" .. info.cover_bb.h, "373x560", "at 400 × 560 at most, in its own shape")
T.eq(info.cover_w .. "x" .. info.cover_h, "373x560", "the record says so")
T.eq(info.has_cover, "Y", "and that there is one")
T.check(C.read(covers .. "thumbs/aa11-400x560.png"), "the fitted cover is saved as a small PNG")
T.check(C.freed >= 1, "the image it replaces is freed")
T.eq(browser.isCachedCoverInvalid(info, { max_cover_w = 900, max_cover_h = 1200 }), false, "it is never read from the book again")
T.eq(browser.isCachedCoverInvalid({}, {}), true, "other books keep stock's check of the size")
T.eq(listed("/books/side.epub").cover_bb.path, covers .. "bb22.webp", "a book without a cover of its own gets one")
T.eq(listed("/books/hidden.epub").cover_bb.path, "record of /books/hidden.epub", "a hidden cover is left alone")
T.eq(listed("/books/pending.epub").cover_bb.path, "record of /books/pending.epub", "also one not read yet")
T.eq(listed("/books/other.epub").cover_bb.path, "record of /books/other.epub", "and a book not linked")
T.eq(browser:getBookInfo("/books/down.epub", false).cover_bb, nil, "a list that asks for no cover gets none")
T.eq(listed("/books/unknown.epub"), nil, "a book without a record stays so")
T.eq(listed("/books/relinked.epub"), nil, "also a linked one, so the lists still read it")

-- ── Records for the cards ───────────────────────────────────────────────
T.eq(Cover.THUMB_W .. "x" .. Cover.THUMB_H, "400x560", "cards and lists share one thumbnail")
info = Cover.bookInfo("/books/relinked.epub", nil)
T.eq(info.cover_bb.path, covers .. "bb22.webp", "a linked book without a record gets its Storyteller cover")
T.check(info.has_cover == "Y" and info.cover_w .. "x" .. info.cover_h == "373x560", "with its size")
T.check(info._fern_storyteller_cover, "and a mark that it is one")
T.check(C.read(covers .. "thumbs/bb22-400x560.png"), "the small PNG is the one the lists use")
local own = { title = "Its own title", authors = "Its own author" }
T.eq(Cover.bookInfo("/books/side.epub", own), own, "a record without a cover is filled in")
T.eq(own.cover_bb.path, covers .. "bb22.webp", "with the Storyteller one")
T.eq(own.title .. " / " .. own.authors, "Its own title / Its own author", "and keeps its title and author")
local hidden = { ignore_cover = "Y" }
T.check(Cover.bookInfo("/books/side.epub", hidden) == hidden and not hidden.cover_bb, "a hidden cover stays hidden")
T.eq(Cover.bookInfo("/books/side.epub", { has_cover = "Y", cover_bb = C.image(10, 10, "own") }).cover_bb.path, "own", "a cover already there is kept")
T.eq(Cover.bookInfo("/books/none.epub", nil), nil, "a cover not saved yet gives nothing")
T.eq(Cover.bookInfo("/books/other.epub", nil), nil, "nor does a book not linked")
T.eq(Cover.bookInfo(nil, nil), nil, "nor no book")

-- ── Decoded once, changes noticed ───────────────────────────────────────
C.decoded = {}
T.check(listed("/books/down.epub").cover_bb ~= listed("/books/down.epub").cover_bb, "each list gets a copy of its own")
T.eq(#C.decoded, 0, "a thumbnail kept in memory is not decoded again")
C.catalog(dir, { { uuid = "u-down", cover_hash = "ff66" } })
local new = covers .. "ff66.png"
C.write(new, "x")
T.eq(Cover.pathFor("/books/down.epub"), new, "a new cover in the catalog is noticed")
C.times[new] = 1
listed("/books/down.epub")
T.eq(table.concat(C.decoded, " "), new, "and decoded")
C.times[new] = 5
listed("/books/down.epub")
T.eq(#C.decoded, 2, "a cover file written again is decoded again")
-- After a restart nothing is in memory.
local png = covers .. "thumbs/ff66-400x560.png"
C.times[png] = 6
Cover._reset()
C.decoded = {}
listed("/books/down.epub")
T.eq(table.concat(C.decoded, " "), png, "after a restart the small PNG is read, not the cover")
C.times[new] = 9
Cover._reset()
C.decoded = {}
listed("/books/down.epub")
T.eq(C.decoded[1], new, "a cover newer than its PNG is decoded again")

-- ── The full-size copy ──────────────────────────────────────────────────
T.eq(Cover.fullPathFor("/books/down.epub"), nil, "there is no full-size copy at first")
T.eq(large("/books/down.epub"), new, "a large screen shows the small cover until one arrives")
C.write(full .. "aa11.webp", "x")
T.eq(Cover.fullPathFor("/books/down.epub"), nil, "the copy of an earlier cover is not used")
C.write(full .. "ff66.webp", "x")
image, path = BookInfo:getCoverImage(nil, "/books/down.epub")
T.check(image.path == full .. "ff66.webp" and path == image.path, "a copy that arrives is used without a restart")
T.eq(Cover.fullPathFor("/books/down.epub"), path, "it is the copy of the current cover")
local search = T.module("search", { onMenuHold = function(_, item) return BookInfo:getCoverImage(nil, item.path) end })
C.plugins.run("calibre", {})
C.plugins.run("calibre", {})
C.opened = {}
T.eq(search:onMenuHold({ path = "/books/down.epub" }).path, new, "a result of the Calibre search shows a thumbnail all the same")
T.eq(large("/books/down.epub"), full .. "ff66.webp", "and the next large screen the full-size copy")
T.eq(#C.opened, 0, "neither opens the file")
T.eq(large("/books/down.epub", true), "file of /books/down.epub", "Book information's original cover stays the file's")
T.eq(listed("/books/down.epub").cover_bb.path, new, "a list never takes the full-size copy")
T.eq(Cover.fullPathFor("/books/other.epub"), nil, "a book not linked has none")
local images = require("ui/renderimage")
local render = images.renderImageFile
function images:renderImageFile(file) if not file:find("/full/", 1, true) then return render(self, file) end end
T.eq(large("/books/down.epub"), new, "a copy that cannot be decoded gives way to the small cover")
images.renderImageFile = render
os.remove(full .. "ff66.webp")
T.eq(large("/books/down.epub"), new, "so does one that was removed")

-- ── Asking Home for the full-size copy ──────────────────────────────────
local hash, other_hash = ("ab"):rep(32), ("a"):rep(64)
local side = C.data .. "/books/side.epub"
C.write(side, "epub")
C.sidecars[side], C.sidecars["/books/nowhere.epub"] = "u-long", "u-long"
C.catalog(dir, { { uuid = "u-down", cover_hash = "ff66" }, { uuid = "u-long", cover_hash = hash } })
C.write(covers .. hash .. ".webp", "x")
local asked, marker = 0, full .. hash .. ".want"
T.module("storyteller_home_full_covers", function() asked = asked + 1 end)
T.eq(large(side), covers .. hash .. ".webp", "a linked book without a copy shows the small cover")
T.eq(C.read(marker), side, "and leaves a marker with its path")
T.eq(asked, 1, "Home is asked once")
os.remove(marker)
large(side)
T.check(not C.read(marker) and asked == 1, "drawing it again writes and asks nothing")
Cover._reset()
Cover.thumbnail(side, 400, 560)
T.check(C.read(marker) == side and asked == 2, "a small card leaves the marker too")
os.remove(marker)
Cover._reset()
Cover.render("/books/nowhere.epub")
T.eq(C.read(marker), nil, "a book no longer on the Kobo leaves none")
C.write(full .. hash .. ".webp", "x")
Cover._reset()
T.eq(Cover.render(side).path, full .. hash .. ".webp", "with its copy the large screen is sharp")
T.eq(C.read(marker), nil, "and no marker is needed")
package.loaded.storyteller_home_full_covers = nil
Cover._reset()
os.remove(full .. hash .. ".webp")
Cover.render(side)
T.eq(C.read(marker), side, "without Home the marker waits for it")

-- The open book changes its Book link before the sidecar is saved.
C.catalog(dir, { { uuid = "u-new", cover_hash = other_hash }, { uuid = "u-long", cover_hash = hash } })
C.write(full .. other_hash .. ".webp", "x")
local link = "u-new"
T.module("apps/reader/readerui", { instance = { document = { file = side }, doc_settings = {
    readSetting = function(_, key) if key == "storyteller_book_uuid" then return link end end } } })
T.eq(Cover.fullPathFor(side), full .. other_hash .. ".webp", "a Book link not saved yet goes before the sidecar")
T.eq(Cover.fullPathFor("/books/nowhere.epub"), nil, "and is not borrowed by another book")
os.remove(marker)
link = "u-long"
Cover.render(side)
T.eq(C.read(marker), side, "linked back, the book asks for its copy again")
package.loaded["apps/reader/readerui"] = nil

-- ── The first thumbnail, just decoded, is a copy too ─────────────────────
Cover._reset()
local seen = Cover.thumbnail(side, 400, 560)
local width = seen.w
seen.w, seen.path = 1, "drawn over"
local later = Cover.thumbnail(side, 400, 560)
T.check(later.w == width and later.path ~= "drawn over", "what a list does to the first one leaves the thumbnail kept in memory alone")

-- ── Another account ─────────────────────────────────────────────────────
C.account("https://st.example", "token-2")
T.eq(Cover.pathFor("/books/down.epub"), nil, "another account has covers of its own")
C.account("https://st.example", "")
T.eq(Cover.pathFor("/books/down.epub"), nil, "signed out there are none")
T.eq(#Cover.downloads(), 0, "nor any downloaded book")
T.finish()
