-- run-host:
-- covers: patches/FernHills.lua patches/KoboTheme.lua patches/2-clean-library-grid.lua
-- covers: patches/FernHardcover.lua patches/FernCurrentBook.lua patches/FernRoundedCorners.lua
-- covers: patches/storyteller-home/*.lua assets/home-backgrounds/*
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- The same stock grid as Home, with a late index row and an unreadable catalog picture.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 632, height = 840, settings = {
    show_parent_folder = false, library_show_shelves = false, library_home_background = "off" } }
local home, BB = T.use("grid"), require("ffi/blitbuffer")
for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
local util = require("util")
util.calcFreeMem = function() return 512 * 1048576 end
local hills = T.patch("FernHills")
T.eq(hills.name("  ", "/library/Small_Waves.epub"), "Small Waves", "a cleaned file name")
T.eq(hills.name("  Night   Sky ", "Sky.epub"), "Night Sky", "a title wins")
T.eq(hills.name(nil, "/library/Vol.2"), "Vol.2", "a number is not a file extension")
T.eq(hills.name("\u{2068}Night Sky\u{2069}"), "Night Sky", "Book information and Home use the same seed")
T.eq(hills.name(nil, "/library/Bad\255_Name.epub"), "Bad Name", "invalid file name bytes never reach the renderer")
T.eq(hills.name("Bad\255Title"), "BadTitle", "invalid title bytes are removed")
for _, word in ipairs({ "123456789012345678901234567890", "ภาษาไทยไม่มีเว้นวรรค", "אבגדהוזחטיכלמנס" }) do
    T.eq(hills.split(word, nil, function(s) return #util.splitToChars(s) <= 7 end), word,
        "no inserted hyphens in numbers or scripts without rules")
end
do
    local draw = T.upvalue(hills.face, "draw")
    local printable = T.upvalue(draw, "printable")
    local Font = require("ui/font")
    local face = Font.getFace
    function Font:getFace()
        return { getFallbackFont = function(i)
            if i <= 1 then return { ftsize = { hasGlyph = function(_, cp) return i == 1 and cp == 0x2600 end } } end
        end }
    end
    T.eq(printable("Fog 🫥 at Dusk"), "Fog at Dusk", "a missing emoji leaves no box or double space")
    T.eq(printable("Sun ☀"), "Sun ☀", "an emoji from a fallback font stays")
    T.eq(printable("🫥"), "🫥", "keep the original if nothing else would remain")
    Font.getFace = face
    T.upvalue(hills.face, "draw", function(_, author) T.eq(author, "Author", "clean author before shaping") end)
    hills.face("Book", "Au\255thor", 140, 210)
    T.upvalue(hills.face, "draw", draw)
end
local parts = hills.split("Cloudglassweatherstationkeepers", nil, function(word) return #word <= 11 end)
T.eq(parts, "Cloudglass-\nweather-\nstation-\nkeepers", "unknown language keeps consonant groups together")
local open = io.open
io.open = function(file, ...)
    if file:match("^data/hyph/") then file = T.stock() .. "/" .. file end
    return open(file, ...)
end
for lang, word in pairs({ en = "Cloudglassweatherstationkeepers", de = "Donaudampfschifffahrtsgesellschaft",
        es = "extraordinariamente", ar = "وبالمستكشفين", ja = "小島の手紙と夜空の小道" }) do
    local split = hills.split(word, lang, function(s) return #util.splitToChars(s) <= 9 end)
    T.eq(split:gsub("%-\n", ""), word, lang .. " keeps every character")
    if lang == "ja" or lang == "ar" then T.eq(split, word, lang .. " wraps without inserted hyphens")
    else
        T.check(split:find("-\n", 1, true), lang .. " splits")
        for part in split:gmatch("[^%-%s]+") do
            T.check(#util.splitToChars(part) >= 3, lang .. " has no stranded pair")
        end
    end
end
io.open = open
home.addBooks(50)
home.files["/library/Inside"] = "directory"
home.addBooks(1, "/library/Inside")
home.link("patches")
local db, first, late = require("bookinfomanager"), "/library/book01.epub", "/library/book02.epub"
local get = db.getBookInfo
local loaded, title = false, "No Picture"
function db:getBookInfo(path, with)
    if path == late and not loaded then return end
    if loaded and path == late then return get(self, path, with) end
    return { title = title, authors = "A. Fern", cover_fetched = true, has_cover = false }
end
local images = require("ui/renderimage")
function images:renderImageFile() return nil end
function images:renderCheckerboard() return BB.new(100, 150) end
function images:scaleBlitBuffer(bb, w, h, free)
    if bb:getWidth() == w and bb:getHeight() == h then return bb end
    local scaled = bb:scale(w, h)
    if free ~= false then bb:free() end
    return scaled
end
G_reader_settings:saveSetting("lastfile", first)
home.start()
T.module("kobo_theme", T.patch("KoboTheme"))
local chooser = home.show()
local Tile = T.upvalue(chooser._updateItemsBuildUI, "StorytellerTile")
local function image(path) return home.tile(path)._underline_container[1][1][1] end
home.paint()
T.check(home.tile(first)._fern_current_painted and image(first)._fern_hills, "Continue reading keeps its card")
T.check(image(late)._fern_hills and not home.tile(late).bookinfo_found, "Hills leaves extraction pending")
local before = image(first)._bb
chooser:onGotoPage(1)
T.check(rawequal(before, image(first)._bb), "a warm page borrows the same face")
title = "Another Title"
chooser:onGotoPage(1)
T.check(not rawequal(before, image(first)._bb), "a title change replaces Hills")
loaded = true
home.tile(late):update()
T.check(not image(late)._fern_hills and home.tile(late).bookinfo_found, "a late cover replaces Hills")
-- Idle work prepares a single page. A touch must stop it before the next book.
local function cached(path)
    for key, entry in pairs(Tile._kept()) do
        if key:find("hills|" .. path .. "|", 1, true) then return entry.bb end
    end
end
local next_first = chooser.item_table[chooser.perpage - chooser.nb_cols + 2].path
local next_last = chooser.item_table[2 * chooser.perpage - chooser.nb_cols + 1].path
chooser:onGotoPage(1)
home.paint()
k.ui.advance(0.8)
T.check(not cached(next_first), "no work while turning")
k.ui.advance(0.21)
T.check(cached(next_first) and not cached(next_last), "idle work yields between covers")
k.ui.manager.event_hook:execute("InputEvent")
k.ui.advance(3)
T.check(not cached(next_last), "a touch drops pending work")
chooser.ui.audiobook = { media_engine = { isPlaying = function() return true end } }
chooser:onGotoPage(1)
home.paint()
k.ui.advance(3)
T.check(not cached(next_last), "no preparation during narration")
chooser.ui.audiobook = nil
chooser:onGotoPage(1)
home.paint()
local free = util.calcFreeMem
util.calcFreeMem = function() return 40 * 1048576 end
k.ui.advance(3)
T.check(not cached(next_first) and not cached(next_last), "low memory keeps only visible Hills")
util.calcFreeMem = free
chooser:onGotoPage(1)
home.paint()
k.ui.advance(3)
local prepared = cached(next_last)
T.check(prepared and not cached(chooser.item_table[2 * chooser.perpage].path), "only the next page is prepared")
chooser:onGotoPage(2)
T.check(rawequal(prepared, image(next_last)._bb), "the next page uses the prepared cover")
chooser:onGotoPage(1)
local controller = chooser._storyteller_home
function controller:watchCover() return "/covers/unreadable.jpg" end
home.tile(late).entry.storyteller_cover_book = { title = "Linked" }
home.tile(late):update()
T.check(not image(late)._fern_hills and image(late)._bb:getType() == BB.TYPE_BB8, "a valid local picture wins")
home.tile(first).entry.storyteller_cover_book = { title = "Linked" }
home.tile(first):update()
T.check(image(first)._fern_hills, "a damaged catalog picture never shows checks")
controller.search_open = true
chooser:updateItems()
T.check(not chooser._fern_current_entry and image(first)._fern_hills, "Search uses Hills on the shelf")
local oldest = image(first)._bb
for page = 2, 4 do chooser:onGotoPage(page) end
local count = 0
for _, entry in pairs(Tile._kept()) do
    count = count + 1
    T.check(not rawequal(oldest, entry.bb), "the oldest page is gone")
end
T.check(count > 0 and count <= chooser.perpage * 3, "three pages at most")
T.eq(oldest:getAllocated(), 0, "eviction frees the hidden bitmap")
Tile.release()
T.check(not next((Tile._kept())), "closing Home drops its references")
home.show("/library/Inside")
T.check(image("/library/Inside/book01.epub")._fern_hills, "the file browser draws Hills outside Home")
T.finish()
