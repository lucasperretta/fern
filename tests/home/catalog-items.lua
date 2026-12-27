-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- tier: everyday
-- What Home lists: which Storyteller editions the catalog offers, how a book on the Kobo is matched to one,
-- the order and search of local and Storyteller books, the Cloud and Sort by choices, and a tile's cover.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("controller")
local Model = H.model

local function uuid(n) return ("00000000-0000-0000-0000-%012d"):format(n) end
local function asset(size, status, filepath)
    return { fileSize = size, status = status, filepath = filepath, missing = false }
end

-- ── The catalog's editions ──────────────────────────────────────────────
local entries = {
    { uuid = uuid(1), title = "The Same Title", authors = { { name = "Alice" } }, readaloud = asset(20, "ALIGNED"),
        ebook = asset(10), series = { { name = "Epic", position = 2 } }, createdAt = "2026-02-01" },
    { uuid = uuid(2), title = "The Same Title", authors = { { name = "Bob" } }, ebook = asset(15) },
    { uuid = uuid(3), title = "Other", authors = { { name = "Zed" } }, readaloud = asset(30, "FAILED"),
        ebook = asset(17), series = { { name = "Epic", position = 1 } }, createdAt = "2026-01-01" },
    { uuid = uuid(4), title = "Audible", audiobook = asset(22, nil, "Audio.m4b") },
    { uuid = uuid(5), title = "Archive", audiobook = asset(25, nil, "tracks/") },
}
local books = Model.normalize(entries, true)
T.eq(#books, 4, "an edition with no file Fern can play is left out")
local audible, other, alice, bob = unpack(books)
T.eq(audible.format, "audiobook", "a book with only audio is an audiobook")
T.eq(other.format, "ebook", "a read-aloud that is not aligned falls back to the ebook")
T.eq(alice.format, "readaloud", "an aligned read-aloud goes before the ebook")
T.check(alice.readaloud_size == 20 and alice.ebook_size == 10, "and both sizes are kept to recognize a local file")
T.eq(alice.series_index, 2, "the place in the series is kept")
T.eq(#Model.normalize(entries), 3, "without Audiobook Read-Along no audiobook is offered")
T.check(Model.matchText("tit ali", alice.title, alice.author), "a search matches parts of words in any field")

T.eq(Model.filename(" A / B? "), "A B", "a file name keeps no character FAT refuses")
T.eq(Model.filename(" ... "), "Storyteller book", "a title with nothing left still gets a name")
T.eq(Model.filename(("x"):rep(159) .. "éé"), ("x"):rep(159), "a long title is cut at 160 bytes, between characters")
T.eq(Model.filename(("x"):rep(158) .. "éé"), ("x"):rep(158) .. "é", "and keeps every character that fits")

-- ── Which of them is already on the Kobo ────────────────────────────────
local function file(name, bytes, access, created)
    return { text = name .. ".epub", path = "/Books/" .. name .. ".epub", is_file = true,
        attr = { size = bytes, access = access, change = created } }
end
local same, independent = file("The Same Title", 10, 9, 101), file("Unrelated", 13, 8, 202)
local function unlinked() end
local matches = Model.matchLocal({ same, independent }, books, unlinked)
T.check(matches[uuid(1)] == same.path and not matches[uuid(2)], "a title and a size of one edition match that edition only")
T.eq(next(Model.matchLocal({ file("The Same Title", 990, 1, 1) }, books, unlinked)), nil, "a title alone matches nothing")
local twins = { { uuid = uuid(1), title = "Twin", author = "Alice", file_size = 10 }, { uuid = uuid(2), title = "Twin", author = "Bob", file_size = 10 } }
local either = file("Twin", 10, 1, 1)
T.check(next(Model.matchLocal({ either }, twins, unlinked)) == nil and not either.storyteller_uuid, "nor do a title and a size two editions share")
T.eq(Model.matchLocal({ either }, twins, function() return nil, "Twin", "Bob" end)[uuid(2)], either.path, "unless the author tells them apart")
local renamed = file("Another name", 5, 1, 1)
matches = Model.matchLocal({ renamed }, books, function() return uuid(2) end)
T.eq(matches[uuid(2)], renamed.path, "a Book link matches whatever the file's name and size")
T.eq(renamed.storyteller_uuid, uuid(2), "and the book's tile knows its edition")

-- ── The items of Home ───────────────────────────────────────────────────
H.files["/Books/Audible.m4b"] = "audio"
local Home = H.start({})
local chooser = { path = "/Books", path_items = {}, refreshPath = function() end }
local function newView() return Home.new(chooser, function() return true end, function() end) end
local view = newView()
local state = view.state
state.books, state.downloads = books, { [uuid(4)] = { path = "/Books/Audible.m4b", book = audible, added_at = 99 } }
local function names(items)
    local list = {}
    for i, item in ipairs(items) do
        list[i] = (item.storyteller_book and not item.storyteller_local and "Cloud " or "") .. item.path:match("([^/]+)$")
    end
    return table.concat(list, ", ")
end
local cloud_other, cloud_bob = ", Cloud remote-" .. uuid(3), ", Cloud remote-" .. uuid(2)
T.eq(names(view:items({ same, independent })), "The Same Title.epub, Unrelated.epub, Audible.m4b" .. cloud_other .. cloud_bob,
    "books on the Kobo come first, then the downloads outside the folder, then the Storyteller ones")
-- The same cover stays attached when a Storyteller tile becomes a real file.
local linked = file(alice.title, alice.file_size, 15, 102)
state.downloads[alice.uuid] = { path = linked.path, book = alice }
local plain = file("Plain", 1, 9, 101)
local items = view:items({ linked, plain })
T.check(items[1] == linked and linked.storyteller_cover_book == alice, "a downloaded book keeps its Storyteller cover")
T.check(not linked.storyteller_book and not plain.storyteller_cover_book, "local books open as files, and others keep their own cover")
T.eq(#items, 5, "a downloaded book is not listed a second time")
state.downloads[alice.uuid] = nil
H.links[independent.path] = bob.uuid
view:items({ independent })
T.eq(independent.storyteller_cover_book, bob, "a book linked by its sidecar shows the Storyteller cover")
T.eq(view.local_books[bob.uuid], independent.path, "and counts as on the Kobo")
H.links[independent.path] = nil
independent.storyteller_uuid, independent.storyteller_cover_book = nil, nil

-- ── Sort by, search and Cloud ───────────────────────────────────────────
local flush, flushes = G_reader_settings.flush, 0
function G_reader_settings:flush() flushes = flushes + 1; return flush and flush(self) end
view:showSortMenu()
local menu = H.notices[#H.notices]
T.eq(menu.buttons[1][1].text, "✓  Last read", "Last read is marked at first")
menu.buttons[6][1].callback()
T.check(newView():sortMode() == "recently_added" and flushes == 1, "the choice is saved, on the Kobo too")
local here = { same, independent }
T.eq(names(view:items(here)), "Unrelated.epub, The Same Title.epub, Audible.m4b" .. ", Cloud remote-" .. uuid(3) .. cloud_bob,
    "Recently added sorts each group by date")
for _, case in ipairs({
    { "title_asc", "Audible.m4b, The Same Title.epub, Unrelated.epub" .. cloud_other .. cloud_bob },
    { "title_desc", "Unrelated.epub, The Same Title.epub, Audible.m4b" .. cloud_bob .. cloud_other },
    { "author", "The Same Title.epub, Audible.m4b, Unrelated.epub" .. cloud_bob .. cloud_other },
    { "series", "The Same Title.epub, Audible.m4b, Unrelated.epub" .. cloud_other .. cloud_bob },
}) do
    local mode, want = case[1], case[2]
    view:setSortMode(mode)
    T.eq(names(view:items(here)), want, mode .. " keeps Storyteller books after the ones on the Kobo")
end
view.query = "title bob"
T.eq(names(view:items(here)), ("Cloud remote-" .. uuid(2)), "a search looks in the title and the author together")
view.query = ""
flushes = 0
view:toggleServerBooks()
T.check(not newView():serverBooksVisible() and flushes == 1, "Cloud is saved the same way")
T.eq(names(view:items(here)), "The Same Title.epub, Audible.m4b, Unrelated.epub", "without Cloud only books on the Kobo are listed")

-- ── The sheets of a Home that closes ────────────────────────────────────
do
    local manager, closed_for = {}, nil
    local more = { close = function(self) self.closed = true end }
    T.module("kobo_home_sheets", { closeAll = function(owner) closed_for = owner end })
    Home.new({ ui = manager }, function() return true end, function() end):dispose()
    T.check(closed_for == manager, "a Home that closes takes its sheets along")
    package.loaded.kobo_home_sheets = nil
    manager._kobo_more_sheet = more
    Home.new({ ui = manager }, function() return true end, function() end):dispose()
    T.check(more.closed, "and the footer's More sheet without the sheets patch")
end

-- ── A tile's cover ──────────────────────────────────────────────────────
local broken = false
T.module("ui/widget/imagewidget", { new = function(_, artwork)
    function artwork.getCurrentWidth() return 40 end
    function artwork.getCurrentHeight() return 60 end
    function artwork:getSize() return { w = self.width, h = self.height } end
    function artwork._render() if broken then error("bad cover") end end
    function artwork.free() end
    return artwork
end })
local function checkerboard() end
require("ui/renderimage").renderCheckerboard = checkerboard
local Tile = dofile(H.directory .. "/StorytellerHomeTile.lua")
local cover = "/cache/catalog.webp"
local controller = { watchCover = function(_, book) T.eq(book, alice, "the linked edition's cover is asked for"); return cover end }
linked.storyteller_cover_book = alice
local tile = { entry = linked, width = 50, height = 60, menu = {}, _underline_container = {} }
T.check(Tile.update(tile, controller), "a linked book's tile takes the Storyteller cover")
T.eq(tile._storyteller_frame[1].file, cover, "from its file")
T.eq(require("ui/renderimage").renderCheckerboard, checkerboard, "stock's checkerboard for a broken picture stays stock's")
local canvas = require("ffi/blitbuffer").new(50, 60)
canvas:fill(require("ffi/blitbuffer").COLOR_WHITE)
tile._storyteller_frame.dimen = { x = 0, y = 0, w = 40, h = 60 }
Tile.paintBadge(tile, controller, canvas)
local marked = 0
for y = 0, 59 do for x = 0, 49 do if canvas:getPixel(x, y):getColor8().a ~= 255 then marked = marked + 1 end end end
T.eq(marked, 0, "a book on the Kobo never gets a download badge")
for reason, set in pairs({ ["cannot be read"] = function() broken = true end, ["is not there"] = function() cover = nil end }) do
    broken, cover = false, "/cache/catalog.webp"
    set()
    tile._underline_container = {}
    T.check(not Tile.update(tile, controller) and not tile._underline_container[1],
        "when the cover " .. reason .. " the tile keeps the book's own")
end
broken, cover = false, nil
tile.entry = { storyteller_book = alice, storyteller_local = true }
T.check(not Tile.update(tile, controller) and not tile._underline_container[1], "also for a download listed from outside the folder")
T.finish()
