-- run-host:
-- covers: patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/2-book-opening-hourglass.lua patches/2-fern-storyteller-covers.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/FernStorytellerCover.lua patches/KoboAbout.lua patches/KoboMenuPanel.lua
-- covers: patches/KoboPressFeedback.lua patches/kobo-menu-plan.lua
-- covers: patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-menu-screens.lua patches/kobo-theme-menu.lua settings/filemanager_menu_order.lua
-- covers: settings/reader_menu_order.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
--[[
The three book cards and a book Cover browser has no record of. Its records come from its own lists; Home draws its
own tiles, so on a Kobo whose books all came through Home there are none. The cards are Continue reading on Home's
panel, Original narration in a book's panel, and the Opening book card.
  - Each gets a linked book's Storyteller cover, title and author the first time it is drawn, with one decode.
  - Cover browser still has no record of it, so its lists read the book as before.
  - A record without a cover gets the cover and keeps its own title and author. What was hidden stays hidden.
  - After a slow decode Opening skips covers it would have to decode, and still knows the title and author.
  - A book not linked, one without a saved cover, and a Fern without the patch show what they always did.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local C = T.use("covers")
T.module("apps/reader/readerui", env.class{})

-- ── The account, its catalog and the books on the Kobo ──────────────────
local dir = C.account("https://storyteller.invalid", "fixture")
local function hash(two) return two:rep(32) end
local catalog = {
    { uuid = "u-harbor", title = "Harbor of Small Bells", author = "Ada Example, B. Fixture", cover_hash = hash("a1") },
    { uuid = "u-usb", title = "Notes on Small Weather", author = "M. Placeholder", cover_hash = hash("b2") },
    { uuid = "u-bare", title = "A Book Without Art", author = "J. Fixture", cover_hash = hash("c3") },
    { uuid = "u-anon", title = "Unsigned", author = "", cover_hash = hash("d4") },
}
C.catalog(dir, catalog)
local books = {}
for _, name in ipairs({ "harbor", "usb", "bare", "plain", "anon" }) do
    books[name] = C.data .. "/books/" .. name .. ".epub"
    C.write(books[name], "epub")
end
C.downloads(dir, { ["u-harbor"] = { path = books.harbor }, -- downloaded through Home
    ["u-bare"] = { path = books.bare },                    -- its small cover never arrived
    ["u-anon"] = { path = books.anon } })                  -- the server names no author
C.sidecars[books.usb] = "u-usb" -- linked by its sidecar only
local function cover(two) return dir .. "covers/" .. hash(two) .. ".webp" end
for _, two in ipairs({ "a1", "b2", "d4" }) do C.write(cover(two), "x") end
C.size = { 250, 384 }

-- ── The cards ───────────────────────────────────────────────────────────
C.load()
local Kobo = T.patch("KoboMenuPanel")
Kobo.plan = T.patch("kobo-menu-plan")
-- Fern starts: no card is kept from before.
local Screens
local function restart() Screens = T.patch("kobo-menu-screens")(Kobo) end
restart()
local Opening = T.patch("2-book-opening-hourglass")
local function continueReading(name)
    env.settings.lastfile = books[name]
    local ui = { file_chooser = { path = "/library" } }
    return Kobo.build("home", ui, env.tree("filemanager", {}), { tabs = Screens.home(ui) })[1][1].kobo_card
end
local function originalNarration(name)
    local ui = env.document("cre")
    ui.document.file = books[name]
    ui.doc_props = { title = "From the book file" }
    ui.audiobook = { _init_ok = true, _hasMediaOverlays = function() return true end, media_sync = { state = "stopped" } }
    local function panel() end
    local card
    env.walk(Kobo.build("reader", ui, env.tree("reader", {}), { tabs = Screens.reader(ui, panel), panel_ref = panel }),
        function(item) if item.kobo_narration then card = item.kobo_card end end)
    return card
end
local function opening(name)
    local path = books[name] or C.data .. "/books/" .. name .. ".epub"
    local info, how = Opening.bookInfo(path)
    return Opening.content(path, info), how, info
end
local function shows(card, title, author, image, name)
    T.eq(card.title, title, name .. ": the title")
    T.eq(card.detail or card.author, author, name .. ": the author")
    T.eq(card.cover and card.cover.path, image, name .. ": the cover")
end

-- ── Downloaded through Home, no record ──────────────────────────────────
local card = continueReading("harbor")
T.eq(card.label, "Continue reading", "Home's panel has the Continue reading card")
shows(card, "Harbor of Small Bells", "Ada Example, B. Fixture", cover("a1"), "Continue reading at first draw")
T.check(card.cover.w <= 400 and card.cover.h <= 560, "it is a thumbnail")
T.eq(continueReading("harbor").cover, card.cover, "the next draw takes the same image")
T.check(#C.decoded == 1 and C.looked == 1, "with one decode and one look at Cover browser in all")
T.eq(C.browser:getBookInfo(books.harbor, true), nil, "Cover browser still has no record, so its lists read the book")
local narration = originalNarration("harbor")
T.eq(narration.label, "Original narration", "the book's panel has the Original narration card")
T.eq(narration.cover, card.cover, "with the same image")
local content, how = opening("harbor")
shows(content, "Harbor of Small Bells", "Ada Example, B. Fixture", cover("a1"), "Opening")
T.check(content.cover == card.cover and how == "cover cached", "also the same image")
T.eq(#C.decoded, 1, "no card decodes it again")

-- ── Linked by its sidecar, seen first by Opening ────────────────────────
C.decoded = {}
local info
content, how, info = opening("usb")
shows(content, "Notes on Small Weather", "M. Placeholder", cover("b2"), "Opening at first draw")
T.eq(how, "cover decoded", "it decodes the cover")
T.check(info._fern_storyteller_cover, "fitting a Storyteller cover the first time does not count as a slow cover")
T.eq(originalNarration("usb").cover, content.cover, "Original narration then has the same image")
T.eq(#C.decoded, 1, "one decode for both")

-- ── What a record already knows ─────────────────────────────────────────
local function recorded(name, record)
    C.records[books[name]] = record
    restart()
    return continueReading(name)
end
shows(recorded("usb", { title = "Title in the book file", authors = "Author in the book file" }),
    "Title in the book file", "Author in the book file", cover("b2"), "a record without a cover")
shows(recorded("usb", { title = "Title in the book file", authors = "Author in the book file", ignore_cover = "Y" }),
    "Title in the book file", "Author in the book file", nil, "a hidden cover")
shows(recorded("usb", { ignore_meta = "Y" }), "usb", nil, cover("b2"), "hidden metadata")
C.records = {}
shows(recorded("anon"), "Unsigned", nil, cover("d4"), "a server that names no author")

-- ── A cover that arrives after the first draw ───────────────────────────
-- The card keeps its decoded image until what it would show is another file, or that file has changed.
restart()
T.eq(continueReading("harbor").cover.path, cover("a1"), "the card has the saved cover")
C.write(cover("e5"), "x") -- as old as the first one
catalog[1].cover_hash = hash("e5")
C.catalog(dir, catalog)
T.eq(continueReading("harbor").cover.path, cover("e5"), "a new cover in the catalog shows at the next draw")
C.decoded, C.times[cover("e5")] = {}, 7
continueReading("harbor")
T.eq(table.concat(C.decoded, " "), cover("e5"), "and so does the same file, written again")
local bare = { title = "Bare", has_cover = "Y", cover_fetched = "Y", cover_w = 200, cover_h = 300 }
T.eq(recorded("bare", bare).cover.path, "record of " .. books.bare, "a book whose Storyteller cover never arrived has its own")
C.write(cover("c3"), "x")
T.eq(continueReading("bare").cover.path, cover("c3"), "until it arrives")
os.remove(cover("c3"))
C.records = {}
restart()

-- ── Nothing saved, or not linked ────────────────────────────────────────
shows(continueReading("bare"), "bare", nil, nil, "a linked book whose cover never arrived")
shows(continueReading("plain"), "plain", nil, nil, "a book not linked")
shows((opening("plain")), "plain", nil, nil, "Opening for a book not linked")
local browsed = { title = "Plain", authors = "P. Lain", has_cover = "Y", cover_fetched = "Y", cover_w = 200, cover_h = 300 }
shows(recorded("plain", browsed), "Plain", "P. Lain", "record of " .. books.plain, "a book not linked but with a record")

-- ── After a slow decode ─────────────────────────────────────────────────
restart()
C.slow = Opening.SLOW_COVER_MS + 1
function C.browser:getBookInfo(path) -- the record's cover takes that long
    if not C.records[path] then return nil end
    T.k.clock = T.k.clock + C.slow * 1000
    return { title = "Plain", has_cover = "Y", cover_fetched = "Y", cover_bb = C.image(200, 300, "slow") }
end
C.plugins.run("coverbrowser", {})
T.check(opening("plain").cover, "a cover that took long is still shown")
C.decoded = {}
content, how = opening("harbor")
T.eq(how, "cover skipped (slow decode earlier)", "from then on Opening skips covers it would have to decode")
shows(content, "Harbor of Small Bells", "Ada Example, B. Fixture", nil, "without a record")
shows((opening("usb")), "Notes on Small Weather", "M. Placeholder", nil, "linked by its sidecar")
T.eq(opening("bare").title, "A Book Without Art", "a book whose cover never arrived has its title all the same")
T.eq(opening("anon").author, nil, "no author on the server, no line for one")
C.newBrowser()
C.plugins.run("coverbrowser", {})
C.records[books.usb] = { title = "Title in the book file" }
shows((opening("usb")), "Title in the book file", "M. Placeholder", nil, "a record without an author")
C.records[books.usb] = { ignore_meta = "Y" }
shows((opening("usb")), "usb", nil, nil, "hidden metadata after a slow decode")
C.records = {}
shows((opening("other")), "other", nil, nil, "a book not linked, after a slow decode")
T.eq(#C.decoded, 0, "none of them decodes anything")

-- ── Without the patch ───────────────────────────────────────────────────
package.loaded.fern_storyteller_cover = nil
C.newBrowser()
T.eq(opening("harbor").title, "harbor", "after a slow decode Opening has the file name")
Opening._resetSlowCovers()
restart()
shows(continueReading("harbor"), "harbor", nil, nil, "Continue reading without the patch")
T.eq(originalNarration("harbor").cover, nil, "Original narration without the patch")
shows((opening("harbor")), "harbor", nil, nil, "Opening without the patch")
T.finish()
