-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
-- More in this series: which books Home gives the Book details page, and in which order. The real Home
-- controller and model on an invented library; the files, the cover database and the server are stand-ins
-- (support/controller.lua). series-sheet.lua has the page itself.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("controller")
local files, links, settings = H.files, H.links, H.settings
local infos = {} -- path -> what the cover database knows of a book
local bookinfomanager = T.module("bookinfomanager", { getBookInfo = function(_, path) return infos[path] end })
settings.storyteller_home_sort = "title"
local Home, Model = H.start({}), H.model
local function uuid(n) return ("00000000-0000-4000-8000-%012d"):format(n) end

local function book(n, title, series, more)
    local list = { series }
    for _, other in ipairs(more or {}) do list[#list + 1] = other end
    return { uuid = uuid(n), title = title, authors = { { name = "Mara Hallow" } }, series = list,
        readaloud = { fileSize = 100 + n, status = "ALIGNED", missing = false }, createdAt = "2026-01-0" .. n }
end
local function tide(position) return { name = "The Tidewater Letters", position = position } end
local catalog = Model.normalize({
    book(1, "Tides of Verdance", tide(1)),
    book(2, "Tides of Ember", tide(10)),
    book(3, "Tides of Slate", tide(2)),
    book(4, "A Harbor Between", tide(2.5)),
    book(5, "Lanterns", { name = "Other Lights", position = 1 }, { tide(4) }), -- its second series
    book(6, "Alone"),
    book(7, "Tides of Glass", tide(3), { { name = "Other Lights", position = 9 } }),
}, true)
local by_title = {}
for _, item in ipairs(catalog) do by_title[item.title] = item end

local chooser = { path = "/Books", path_items = {}, refreshPath = function() end }
local view = Home.new(chooser, function() return true end, function() end)
local state = { dir = "/data/account/", books = catalog, downloads = {} }
view.state = state
local function file(name, n)
    local path = "/Books/" .. name .. ".epub"
    files[path], H.sizes[path] = "EPUB", 100 + n
    return { text = name .. ".epub", path = path, is_file = true, attr = { size = 100 + n, access = 1, change = 1 } }
end
local function names(entries)
    if not entries then return "none" end
    local list = {}
    for _, entry in ipairs(entries) do
        list[#list + 1] = entry.text .. (entry.storyteller_book and not entry.storyteller_local and " (server)" or "")
    end
    return table.concat(list, " | ")
end
local function onHome()
    local list = view:items({ file("Tides of Verdance", 1), file("Tides of Slate", 3), file("Alone", 6) },
        bookinfomanager)
    local shown = {}
    for _, item in ipairs(list) do shown[#shown + 1] = item.text end
    return table.concat(shown, " | ")
end

-- Local and server books, in series order: 2, 2.5, 3, 10 and never as text (10 before 2).
local home = onHome()
local all = "Tides of Slate | A Harbor Between (server) | Tides of Glass (server) | Tides of Ember (server)"
local entries, title = view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub")
T.eq(names(entries), all, "a book on the Kobo")
T.eq(title, "The Tidewater Letters", "the name of the series")
T.eq(names(view:seriesBooks(nil, "/Books/Tides of Verdance.epub", "The Tidewater Letters")), all, "by its file alone")
entries = view:seriesBooks(uuid(2), nil, "The Tidewater Letters")
T.eq(names(entries), "Tides of Verdance | Tides of Slate | A Harbor Between (server) | Tides of Glass (server)",
    "a book that is only on the server")

-- Books without other books of their series.
T.eq(names(view:seriesBooks(uuid(6), "/Books/Alone.epub")), "none", "a book without a series")
T.eq(names(view:seriesBooks(uuid(5), nil, "Other Lights")), "none", "the only book that has this series first")
T.eq(names(view:seriesBooks(uuid(5), nil, by_title.Lanterns.series)), "none", "several series: only the first is kept")

-- Home stays as it is: the same list, sort order, page and covers on screen.
chooser.page = 3
local covers, badges = view.cover_on_screen, view.badges
view:seriesBooks(uuid(2), nil, "The Tidewater Letters")
T.eq(view.cover_on_screen, covers, "the covers Home watches")
T.eq(next(covers), nil, "none is added to them")
T.eq(view.badges, badges, "the download badges Home watches")
for _, item in ipairs(entries) do item.text = "changed" end
T.eq(onHome(), home, "Home's own entries and their order")
T.eq(settings.storyteller_home_sort, "title", "Sort books")
T.eq(chooser.page, 3, "Home's page")

-- Cloud off and an active Search hide books from Home, not from the series.
settings.storyteller_home_show_remote = false
T.eq(onHome():find("Tides of Ember", 1, true), nil, "Cloud off: not on Home")
T.eq(names(view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub")), all, "Cloud off: still in the series")
settings.storyteller_home_show_remote = nil
view.query = "alone"
local searched = onHome()
T.eq(names(view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub")), all, "Search on: the whole series")
T.eq(searched, onHome(), "and the results stay")
view.query = ""
onHome()

-- A download kept in another folder, and a book in the open Home folder view, are here once.
files["/Books/Far/Tides of Ember.epub"], H.sizes["/Books/Far/Tides of Ember.epub"] = "EPUB", 102
state.downloads[uuid(2)] = { path = "/Books/Far/Tides of Ember.epub", book = by_title["Tides of Ember"], added_at = 1 }
local inside = { text = "Side story.epub", path = "/Books/Far/Side story.epub", is_file = true }
local linked = { text = "Tides of Glass.epub", path = "/Books/Far/Tides of Glass.epub", is_file = true }
files[inside.path], files[linked.path] = "EPUB", "EPUB"
H.sizes[inside.path], H.sizes[linked.path] = 5, 107
infos[inside.path] = { title = "A Side Story", series = "the tidewater letters", series_index = 2.7 }
infos[linked.path] = { title = "Tides of Glass", series = "The Tidewater Letters", series_index = 3 }
links[linked.path] = uuid(7)
onHome()
T.eq(names(view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub", nil, { inside, linked, { text = "Deeper/", path = "/Books/Far/Deeper" } })),
    "Tides of Slate | A Harbor Between (server) | A Side Story | Tides of Glass | Tides of Ember",
    "a folder's books and a download in another folder, each once")

-- The Book link still identifies the local volume without local series metadata.
for _, info in ipairs({ { title = "Tides of Glass" }, false }) do
    infos[linked.path] = info or nil
    local volumes = view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub", nil, { linked })
    T.eq(names(volumes), "Tides of Slate | A Harbor Between (server) | Tides of Glass | Tides of Ember",
        "the catalog places the linked file once, in series order")
    T.eq(volumes[3].path, linked.path, "a tap targets the file in the folder")
end
local recent = file("Another Tides of Glass", 7)
recent.attr.access = 12
linked.attr = { access = 4 }
links[recent.path] = uuid(7)
infos[linked.path] = nil
for _, copies in ipairs({ { linked, recent }, { recent, linked } }) do
    local volumes = view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub", nil, copies)
    T.eq(#volumes, 4, "a volume with two linked copies appears once")
    T.eq(volumes[3].path, recent.path, "the copy read last wins regardless of folder order")
    T.eq(volumes[3].storyteller_cover_book, by_title["Tides of Glass"], "the local tile keeps the catalog artwork")
end
local unreadable = file("Unrelated", 8)
links[unreadable.path] = uuid(8)
H.open_sidecar = function(path)
    if path == unreadable.path then error("settings file disappeared") end
end
local volumes = view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub", nil, { unreadable, linked })
T.eq(volumes[3] and volumes[3].path, linked.path, "a failed settings read leaves the next linked volume available")
H.open_sidecar = nil
infos[linked.path] = { title = "Tides of Glass", series = "The Tidewater Letters", series_index = 3 }

-- Held inside the Home folder view: a linked and a downloaded book are not in their own series.
local ember = { text = "Tides of Ember.epub", path = "/Books/Far/Tides of Ember.epub", is_file = true }
infos[ember.path] = { title = "Tides of Ember", series = "The Tidewater Letters", series_index = 10 }
local folder = { inside, linked, ember }
T.eq(names(view:seriesBooks(nil, linked.path, "The Tidewater Letters", folder)),
    "Tides of Verdance | Tides of Slate | A Harbor Between (server) | A Side Story | Tides of Ember", "a linked book")
T.eq(names(view:seriesBooks(nil, ember.path, "The Tidewater Letters", folder)),
    "Tides of Verdance | Tides of Slate | A Harbor Between (server) | A Side Story | Tides of Glass", "a downloaded book")
T.eq(names(view:seriesBooks(nil, linked.path, nil, folder)),
    "Tides of Verdance | Tides of Slate | A Harbor Between (server) | A Side Story | Tides of Ember",
    "a book that names no series itself")

do -- Book details with a large folder that could contain copies of catalog volumes.
    local folder, reads, metadata = {}, 0, 0
    for index = 1, 2000 do
        local item = file("Volume " .. index, 8)
        folder[index] = item
        if index % 2 == 0 then links[item.path] = uuid(8) end
    end
    links[folder[2000].path] = uuid(7)
    H.open_sidecar = function() reads = reads + 1 end
    local get = bookinfomanager.getBookInfo
    function bookinfomanager:getBookInfo(path)
        metadata = metadata + 1
        return get(self, path)
    end
    local start = os.clock()
    local available = view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub", nil, folder, true)
    print(("Book details: %d settings opens, %d metadata lookups, %.3f ms"):format(reads, metadata, 1000 * (os.clock() - start)))
    T.check(available, "the catalog still makes the row available")
    T.eq(reads, 0, "Book details opens no unrelated settings")
    T.eq(metadata, 0, "known volumes make a folder metadata scan unnecessary")

    reads, metadata, start = 0, 0, os.clock()
    local picked = view:seriesBooks(uuid(1), "/Books/Tides of Verdance.epub", nil, folder)
    print(("More in this series: %d settings opens, %d metadata lookups, %.3f ms"):format(reads, metadata, 1000 * (os.clock() - start)))
    T.eq(picked[3].path, folder[2000].path, "opening the series finds the linked file without metadata")
    T.eq(reads, 1000, "the tap checks for linked copies")
    H.open_sidecar, bookinfomanager.getBookInfo = nil, get
end

-- Signed out: the books on the Kobo that name the series themselves.
view.state = nil
infos["/Books/Tides of Verdance.epub"] = { title = "Tides of Verdance", series = "The Tidewater Letters", series_index = 1 }
infos["/Books/Tides of Slate.epub"] = { title = "Tides of Slate", series = "The Tidewater Letters", series_index = 2 }
onHome()
T.eq(names(view:seriesBooks(nil, "/Books/Tides of Verdance.epub")), "Tides of Slate", "signed out")
infos["/Books/Tides of Slate.epub"], infos["/Books/Tides of Verdance.epub"] = nil, nil
onHome()
T.check(view:seriesBooks(nil, "/Books/Tides of Slate.epub", "the tidewater letters", { inside }, true),
    "a local series can be found through folder metadata alone")
T.check(not view:seriesBooks(nil, "/Books/Alone.epub", "Unrelated", { inside }, true),
    "a known series with no other volume has no row")
T.finish()
