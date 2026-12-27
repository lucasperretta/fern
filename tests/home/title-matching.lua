-- run-host:
-- covers: patches/storyteller-home/StorytellerHome.lua patches/storyteller-home/StorytellerHomeModel.lua
-- tier: everyday
--[[
How Home compares titles, authors and series: their order, Search, and which copy on the Kobo is which book
of the Storyteller catalog. The real controller and model; files, Book links and the server are stand-ins
(support/controller.lua).
  1. Curly and straight quotation marks and apostrophes, dashes and the ellipsis count the same. Every other
     character keeps its place, and so do titles that have only the straight marks.
  2. Search finds a word with an apostrophe by either apostrophe or without it, and all it found before.
  3. A copy whose Book link names no catalog book is compared too. It hides the server's book only with the same
     title, author and the exact size of the edition Home offers, never another copy, and never a book that
     was downloaded elsewhere, removed or queued. Its cover stays. So does a copy without a link, unless its
     plain spelling already names one book. remove-download.lua has the real Remove download.
  4. Authors are compared by whole words, in any order, one out of several too.
  5. A title or an author of marks alone names nothing.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local H = T.use("controller")
local Home, Model = H.start({}), H.model
H.settings.storyteller_home_sort = "title_asc"

local function uuid(n) return ("00000000-0000-4000-8000-%012d"):format(n) end
local function entry(n, title, author, size, series)
    return { uuid = uuid(n), title = title, authors = author and { { name = author } } or {},
        ebook = { fileSize = size or 1000 + n, missing = false }, series = series and { { name = series, position = n } } }
end
local infos = {} -- path -> what the cover database knows of a book
local bookinfo = { getBookInfo = function(_, path) return infos[path] end }
local chooser = { path = "/Books", path_items = {}, refreshPath = function() end }
local function onHome(entries, downloads)
    local view = Home.new(chooser, function() return true end, function() end)
    function view:list(items) return self:items(items, bookinfo) end
    view.state = { dir = "/data/account/", books = Model.normalize(entries), downloads = downloads or {} }
    return view
end
local function copy(name, size, title, author, link)
    local path = "/Books/" .. name .. ".epub"
    H.files[path], H.sizes[path], H.links[path] = "EPUB", size, link
    infos[path] = title and { title = title, authors = author }
    return { text = name .. ".epub", path = path, is_file = true, attr = { size = size, access = 1, change = 1 } }
end
local function shown(items)
    local list = {}
    for i, item in ipairs(items) do
        list[i] = item.text .. (item.storyteller_book and (item.storyteller_local and " (elsewhere)" or " (server)") or "")
    end
    return table.concat(list, " | ")
end
local function titles(books)
    local list = {}
    for i, book in ipairs(books) do list[i] = book.title end
    return table.concat(list, " | ")
end

-- ── 1. The marks in the order of titles and in series ───────────────────
local function order(...)
    local entries = {}
    for i, title in ipairs({ ... }) do entries[i] = entry(i, title) end
    local items = onHome(entries):list({})
    local list = {}
    for i, item in ipairs(items) do list[i] = item.text end
    local by_sort = table.concat(list, " | ")
    T.eq(titles(Model.normalize(entries)), by_sort, "the catalog and Title A–Z agree")
    return by_sort
end
T.eq(order("Zinnia", "“Aurora” and Other Letters", "Boats"), "“Aurora” and Other Letters | Boats | Zinnia",
    "a title in curly quotation marks stands at its first letter")
T.eq(order("Zinnia", "‘Aurora’", "Boats", "„Birch“", "‚Cedar‘"), "‘Aurora’ | „Birch“ | Boats | ‚Cedar‘ | Zinnia",
    "in single and low ones too")
T.eq(order("Zinnia", "…and Then", "—Boats", "–Cedar"), "…and Then | —Boats | –Cedar | Zinnia", "and after an ellipsis or a dash")
for _, pair in ipairs({ { "Mara's Lamp", "Mara’s Lamp" }, { '"Lamp"', "“Lamp”" }, { "Salt-Road", "Salt–Road" },
        { "Salt - Road", "Salt — Road" }, { "Salt-Road", "Salt‐Road" }, { "Salt-Road", "Salt‑Road" }, { "Wait...", "Wait…" } }) do
    T.eq(Model.seriesKey(pair[2]), Model.seriesKey(pair[1]), pair[2] .. " counts as " .. pair[1])
end
-- Neither the straight apostrophe nor any other character moves.
T.eq(order("Maras Lamp", "Mara's Lamp", "Mara Zinn", "Mara Abel"), "Mara Abel | Mara's Lamp | Mara Zinn | Maras Lamp",
    "a title with a straight apostrophe keeps its place")
T.eq(order("Лампа", "Élan", "灯", "Zinnia", "«Aurora»", "Ærø", "The Boats", "10 Boats", "9 Boats"),
    "10 Boats | 9 Boats | The Boats | Zinnia | «Aurora» | Ærø | Élan | Лампа | 灯",
    "other scripts, accented letters, articles and numbers keep theirs")
do
    local view = onHome({ entry(1, "One", nil, nil, "Mara’s Lamps"), entry(2, "Two", nil, nil, "Mara's Lamps") })
    view:list({})
    T.eq(shown(view:seriesBooks(uuid(1), nil, "Mara’s Lamps") or {}), "Two (server)", "More in this series joins both spellings")
end

-- ── 2. Search ───────────────────────────────────────────────────────────
for _, title in ipairs({ "Ender's Boat", "Ender’s Boat" }) do
    for _, query in ipairs({ "ender's", "ender’s", "enders", "ENDER’S BOAT", "ender s", "nder", "boat ender" }) do
        T.check(Model.matchText(query, title, "Ann Lee"), query .. " finds " .. title)
    end
    T.check(not Model.matchText("enders ship", title, "Ann Lee"), "every word of the search has to be there")
end
T.check(Model.matchText("rocknroll", "Rock’n’Roll"), "a word with two apostrophes too")
T.check(Model.matchText("“aurora” lett", "Aurora and Other Letters"), "marks typed in the search don't matter")
T.check(Model.matchText("o'dell", "Boats", "Sam O Dell") and Model.matchText("o’dell", "Boats", "Sam Odell"),
    "an apostrophe typed in the search still finds a name written without it")
T.check(not Model.matchText("sboat", "Ender’s Boat") and not Model.matchText("boatsann", "The Boats’ ‘Ann’"),
    "a mark at the edge of a word joins nothing")
do
    local view = onHome({ entry(1, "Ender’s Boat"), entry(2, "Zinnia") })
    view.query = "enders"
    T.eq(shown(view:list({ copy("lamp", 5, "The Ender's Lamp") })), "lamp.epub | Ender’s Boat (server)", "Home shows what it finds")
end

-- ── 1 and 3. The copy on the Kobo and the server's book ─────────────────
local lamp = { entry(1, "Mara’s Lamp", "Ann O’Dell", 500) }
local function straight() return copy("a", 500, "Mara's Lamp", "Ann O'Dell") end
T.eq(shown(onHome(lamp):list({ straight() })), "a.epub", "a copy with straight apostrophes is the server's book with curly ones")
T.eq(shown(onHome(lamp):list({ copy("a", 501, "Mara's Lamp", "Ann O'Dell") })), "a.epub | Mara’s Lamp (server)",
    "another size is another edition")
T.eq(shown(onHome(lamp):list({ copy("a", 500, "Maras Lamp", "Ann O'Dell") })), "a.epub | Mara’s Lamp (server)",
    "a title that differs by more than its marks is another book")

local gone, second = uuid(90), uuid(91)
local function stale(title, author, size) return copy("old", size or 500, title or "Mara’s Lamp", author or "Ann O’Dell", gone) end
do
    local view, old = onHome(lamp), stale()
    T.eq(shown(view:list({ old })), "old.epub", "a copy linked to a book the catalog no longer has is shown once")
    T.eq(old.storyteller_uuid, uuid(1), "and counts as the server's book")
    T.eq(view.local_books[uuid(1)], old.path, "which is on the Kobo")
    T.eq(old.storyteller_cover_book, nil, "with the cover it had")
    T.check(H.links[old.path] == gone and not H.sidecars[old.path], "nothing is written into the copy")
    T.eq(shown(onHome(lamp):list({ copy("Mara's Lamp", 500, nil, nil, gone) })), "Mara's Lamp.epub",
        "also by its file name when the cover database doesn't know it")
end
-- Each part of the condition, and a title and size that two editions share.
T.eq(shown(onHome(lamp):list({ stale("Mara’s Boat") })), "old.epub | Mara’s Lamp (server)", "another title: both stay")
T.eq(shown(onHome(lamp):list({ stale(nil, "Bob Ray") })), "old.epub | Mara’s Lamp (server)", "another author: both stay")
T.eq(shown(onHome(lamp):list({ stale(nil, nil, 499) })), "old.epub | Mara’s Lamp (server)", "another size: both stay")
T.eq(shown(onHome({ lamp[1], entry(2, "Mara's Lamp", "Ann O'Dell", 500) }):list({ stale() })),
    "old.epub | Mara’s Lamp (server) | Mara's Lamp (server)", "two editions it could be: all stay")
T.eq(shown(onHome({}):list({ stale() })), "old.epub", "without a catalog the copy is shown as before")
-- A link the catalog has decides alone.
do
    local two = { lamp[1], entry(2, "Mara’s Lamp", "Ann O’Dell", 800) }
    local linked = copy("linked", 500, "Mara’s Lamp", "Ann O’Dell", uuid(2))
    T.eq(shown(onHome(two):list({ linked })), "linked.epub | Mara’s Lamp (server)", "a link the catalog has isn't compared")
    T.eq(linked.storyteller_uuid, uuid(2), "it names the book")
end
-- No copy hides another one, in either order.
for _, turned in ipairs({ false, true }) do
    local old, linked = stale(), copy("linked", 800, "Mara’s Lamp", "Ann O’Dell", uuid(1))
    local view = onHome(lamp)
    T.eq(shown(view:list(turned and { linked, old } or { old, linked })), "linked.epub | old.epub", "both copies are shown")
    T.eq(view.local_books[uuid(1)], linked.path, "and the linked one stays the server's book")
    T.eq(old.storyteller_uuid, gone, "the other keeps its own link")
end
do
    local far = "/Far/Mara’s Lamp.epub"
    H.files[far], H.sizes[far] = "EPUB", 500
    local view = onHome(lamp, { [uuid(1)] = { path = far, added_at = 1 } })
    T.eq(shown(view:list({ stale() })), "old.epub | Mara’s Lamp (elsewhere)", "a download in another folder is not hidden by it")
    local plain = copy("b", 500, "Mara’s Lamp", "Ann O’Dell")
    T.eq(shown(view:list({ plain })), "b.epub", "a copy without a link and with the very same title hides it, as before")
    T.eq(shown(view:list({ copy("Mara’s Lamp", 500) })), "Mara’s Lamp.epub", "also when only its file name has the title")
    local spaced = onHome({ entry(1, "Mara’s Lamp", "A. B. Lee", 500) }, view.state.downloads)
    T.eq(shown(spaced:list({ copy("b", 500, "Mara’s Lamp", "AB Lee") })), "b.epub | Mara’s Lamp (elsewhere)",
        "but not when only the spaces in the author's name join it")
    H.files[far] = nil
    T.eq(shown(view:list({ stale() })), "old.epub | Mara’s Lamp (server)", "nor is the book once that file is gone")
    T.eq(shown(view:list({ straight() })), "a.epub | Mara’s Lamp (server)", "also beside a copy that only the marks join to it")
    view = onHome(lamp, { [uuid(1)] = { path = "/Books/old.epub", added_at = 1 } })
    T.eq(shown(view:list({ stale() })), "old.epub", "a download recorded at the copy's own path is the copy")
    view = onHome(lamp)
    view.state["download:" .. uuid(1)] = { waiting = true }
    T.eq(shown(view:list({ stale() })), "old.epub | Mara’s Lamp (server)", "a book in the download queue keeps its cover on Home")
end
-- The server offers a read-aloud, and its plain EPUB has the copy's size.
do
    local both = entry(1, "Mara’s Lamp", "Ann O’Dell", 500)
    both.readaloud = { fileSize = 900, status = "ALIGNED", missing = false }
    T.eq(shown(onHome({ both }):list({ stale() })), "old.epub | Mara’s Lamp (server)", "a plain copy doesn't hide the read-aloud")
    T.eq(shown(onHome({ both }):list({ straight() })), "a.epub | Mara’s Lamp (server)", "nor does one that only the marks join to it")
    T.eq(shown(onHome({ both }):list({ stale(nil, nil, 900) })), "old.epub", "a copy of the read-aloud is the book")
    T.eq(shown(onHome({ both }):list({ copy("b", 500, "Mara’s Lamp", "Ann O’Dell") })), "b.epub",
        "a copy without a link and with the very same title hides it, as before")
    T.eq(shown(onHome({ both, entry(2, "Mara’s Lamp", "Ann O’Dell", 500) }):list({ stale() })),
        "old.epub | Mara’s Lamp (server) | Mara’s Lamp (server)", "a plain EPUB of a second book still leaves it open which one it is")
end
-- A copy without a link whose plain spelling fits two books: the author's whole words choose, within the limits.
do
    local lamps = { entry(1, "Lamps", "J. Lee", 500), entry(2, "Lamps", "Jane Lee", 500) }
    local function here() return copy("a", 500, "Lamps", "J. Lee") end
    local item, far = here(), { [uuid(1)] = { path = "/Far/Lamps.epub", added_at = 1 } }
    T.eq(shown(onHome(lamps):list({ item })), "a.epub | Lamps (server)", "whole words tell two authors apart")
    T.eq(item.storyteller_uuid, uuid(1), "and name the book")
    T.eq(shown(onHome(lamps, far):list({ here() })), "a.epub | Lamps (server) | Lamps (server)", "not one downloaded elsewhere")
    local view = onHome(lamps)
    view.state["download:" .. uuid(1)] = { waiting = true }
    T.eq(shown(view:list({ here() })), "a.epub | Lamps (server) | Lamps (server)", "nor one in the download queue")
    lamps[1].readaloud = { fileSize = 900, status = "ALIGNED", missing = false }
    T.eq(shown(onHome(lamps):list({ here() })), "a.epub | Lamps (server) | Lamps (server)", "nor a read-aloud by its plain EPUB")
    local roads = { entry(1, "Salt — Road", nil, 500), entry(2, "Salt - Road", nil, 501) }
    roads[2].readaloud = { fileSize = 900, status = "ALIGNED", missing = false }
    T.eq(shown(onHome(roads):list({ copy("Salt - Road", 501, "Salt — Road") })),
        "Salt - Road.epub | Salt — Road (server) | Salt - Road (server)", "nor one that only the file name spells alike")
end
-- A copy without a saved title and a book of plain marks: before, its file name was not tried. Now it is, within the limits.
do
    local books = { entry(1, "?", nil, 700), entry(2, "Lamp", nil, 500) }
    T.eq(shown(onHome(books, { [uuid(2)] = { path = "/Far/Lamp.epub", added_at = 1 } }):list({ copy("lamp", 500) })),
        "lamp.epub | ? (server) | Lamp (server)", "a book downloaded elsewhere stays beside the file of its name")
end
-- The plain spelling comes first, the title and then the file name.
do
    local item = copy("a", 500, "Mara's Lamp", "Ann Lee")
    T.eq(shown(onHome({ entry(1, "Mara's Lamp", "Ann Lee", 500), entry(2, "Mara’s Lamp", "Ann Lee", 500) }):list({ item })),
        "a.epub | Mara’s Lamp (server)", "the very same title goes before one with other marks")
    T.eq(item.storyteller_uuid, uuid(1), "and names the book")
    item = copy("Harbor Notes", 500, "Mara's Lamp")
    T.eq(shown(onHome({ entry(1, "Mara’s Lamp", nil, 700), entry(2, "Harbor Notes", nil, 500) }):list({ item })),
        "Harbor Notes.epub | Mara’s Lamp (server)", "so does the very same file name")
    T.eq(item.storyteller_uuid, uuid(2), "and names the book as well")
end
-- A copy Fern downloaded for the book that is gone: one entry, with the cover of its record.
do
    local old, record = stale(), { uuid = gone, title = "Mara’s Lamp", author = "Ann O’Dell" }
    local view = onHome(lamp, { [gone] = { path = old.path, book = record, added_at = 1 } })
    T.eq(shown(view:list({ old })), "old.epub", "a download of the book that is gone is shown once")
    T.eq(old.storyteller_cover_book, record, "with the cover it had")
end

-- ── 4. Authors ──────────────────────────────────────────────────────────
local function sameBook(here, there)
    return shown(onHome({ entry(1, "Lamps", there, 500) }):list({ copy("a", 500, "Lamps", here, H.author_link) })) == "a.epub"
end
for _, link in ipairs({ false, second }) do
    H.author_link = link or nil
    for _, case in ipairs({
        { "Ann Lee", "Joann Leeds", false, "a part of a word is another author" },
        { "Lee", "Leeds", false, "also of a single name" },
        { "Joann Leeds", "Ann Lee", false, "the other way round too" },
        { "Ann Lee\nBob Ray", "Ann Lee", false, "an author the server doesn't name" },
        { "Ann Lee", "Ann Lee", true, "the same author" },
        { "Lee, Ann", "Ann Lee", true, "last name first" },
        { "Ann Lee", "Lee, Ann", true, "last name first on the server" },
        { "Ann Lee", "Bob Ray, Ann Lee", true, "one author out of several" },
        { "Bob Ray\nAnn Lee", "Ann Lee, Bob Ray", true, "several in another order" },
        { "Ann O'Dell", "Ann O’Dell", true, "either apostrophe" },
        { "Ann O'Dell", "Ann ODell", true, "no apostrophe on the server" },
        { "A. B. Lee", "AB Lee", true, "initials with and without spaces" },
        { nil, "Ann Lee", true, "a copy that names no author" },
        { "Ann Lee", nil, true, "a server's book that names none" },
    }) do
        T.eq(sameBook(case[1], case[2]), case[3], case[4])
    end
end
T.check(Model.matchText("ann lee", "Lamps", "Joann Leeds"), "Search still finds parts of words")

-- ── 5. Marks alone ──────────────────────────────────────────────────────
for _, link in ipairs({ false, gone }) do
    link = link or nil
    for _, title in ipairs({ "—", "?", "“…”" }) do
        T.eq(shown(onHome({ entry(1, title, nil, 500) }):list({ copy("lamp", 500, nil, nil, link) })), "lamp.epub | " .. title .. " (server)",
            "a copy without a saved title isn't the book titled " .. title)
        T.eq(shown(onHome({ entry(1, title, nil, 500), entry(2, "Lamp", nil, 500) }):list({ copy("lamp", 500, nil, nil, link) })),
            "lamp.epub | " .. title .. " (server)", "its file name still finds its book beside " .. title)
    end
    T.eq(shown(onHome({ entry(1, "Lamps", "Ann Lee", 500) }):list({ copy("a", 500, "Lamps", "—", link) })), "a.epub | Lamps (server)",
        "an author of marks alone isn't any author")
    T.eq(shown(onHome({ entry(1, "Lamps", "—", 500) }):list({ copy("a", 500, "Lamps", "—", link) })), "a.epub", "but is the same one")
end
T.finish()
