-- run-host: {patches} {stock} {tmp}
-- LuaJIT tests/fern-storyteller-covers.lua <patches directory> <stock KOReader tree> <scratch directory>
-- Host checks for Fern covers (patches/2-fern-storyteller-covers.lua and
-- patches/FernStorytellerCover.lua): every screen shows the cached Storyteller
-- cover, as Home does.
-- - Linking follows Home: the sidecar's storyteller_book_uuid, else a download
--   record for this path; the cover is covers/<cover_hash>.<ext>, else the
--   book's cached_cover. No account, an unlinked book or a cover not saved
--   yet gives nothing, and the file's own cover stays.
-- - getCoverImage (sleep screen, Book details, Book cover, lock screen) returns
--   the Storyteller cover; Book information's original cover stays the file's.
-- - The cover browser's cache (panel cards, Opening card, folders, Recently
--   opened, Collections) swaps in a thumbnail within 400 x 560, frees the old
--   one, keeps hidden covers hidden and never asks to extract it again.
-- - The cover browser's own extraction keeps the file's cover in its database.
-- - Large screens prefer the full-size copy (covers/full/<cover_hash>.<ext>)
--   once it exists, fall back to the cached cover, and small cards ignore it.
-- - A linked book on the Kobo without a copy leaves one marker
--   (covers/full/<hash>.want) asking Home to fetch it.
-- - Thumbnails are fitted once, saved as a small PNG and copied from memory; a
--   restart reads the PNG; a new cover or account is noticed.
-- Images, the file system times and the sidecar are stand-ins.
local patches = assert(arg[1], "usage: luajit tests/fern-storyteller-covers.lua patches stock tmp")
local stock = assert(arg[2], "usage: luajit tests/fern-storyteller-covers.lua patches stock tmp")
local tmp = assert(arg[3], "usage: luajit tests/fern-storyteller-covers.lua patches stock tmp")
if patches:sub(-1) ~= "/" then patches = patches .. "/" end
package.path = stock .. "/frontend/?.lua;" .. package.path
local mods = package.loaded

local failures, checks = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then failures = failures + 1; print("FAIL " .. tostring(message)) end
end
local function eq(a, b, message)
    check(a == b, ("%s: got %s, want %s"):format(message, tostring(a), tostring(b)))
end

-- ── Environment ─────────────────────────────────────────────────────────
local data = tmp .. "/fern-covers"
os.execute("rm -rf '" .. data .. "' && mkdir -p '" .. data .. "'")
local store = {}
G_reader_settings = { -- luacheck: ignore
    readSetting = function(_, key) return store[key] end,
}
local times = {}
local function exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
end
mods["libs/libkoreader-lfs"] = { attributes = function(path, field)
    if not exists(path) then return nil end
    if field == "mode" then return "file" end
    if field == "modification" then return times[path] or 1 end
    return { mode = "file", modification = times[path] or 1 }
end }
mods.logger = { warn = function() end, dbg = function() end }
mods.util = { makePath = function(dir) os.execute("mkdir -p '" .. dir .. "'") end }
mods.datastorage = { getDataDir = function() return data end }
mods["ffi/sha2"] = { sha256 = function(s) return (s:gsub("[^%w]", "_")) end }
local sidecars = {}
mods.docsettings = {
    findSidecarFile = function(_, file) return sidecars[file] and (file .. ".sdr/metadata.lua") end,
    open = function(_, file)
        return { readSetting = function(_, key)
            if key == "storyteller_book_uuid" then return sidecars[file] end
        end }
    end,
}
local decodes, freed = 0, 0
local image_size = {}
local function fakeBB(w, h, path)
    local bb = { w = w, h = h, path = path }
    function bb:getWidth() return self.w end
    function bb:getHeight() return self.h end
    function bb:copy() return fakeBB(self.w, self.h, self.path) end
    function bb:free() freed = freed + 1; self.freed = true end
    function bb:writePNG(file)
        local f = assert(io.open(file, "wb"))
        f:write(self.w .. "x" .. self.h)
        f:close()
        image_size[file] = { self.w, self.h }
    end
    return bb
end
mods["ui/renderimage"] = {
    renderImageFile = function(_, path)
        decodes = decodes + 1
        local size = image_size[path] or { 1200, 1800 }
        return fakeBB(size[1], size[2], path)
    end,
    scaleBlitBuffer = function(_, bb, w, h, free_orig)
        if free_orig then bb:free() end
        return fakeBB(w, h, bb.path)
    end,
}
local original_calls = 0
local BookInfo = {}
function BookInfo:getCoverImage(document, file, force_orig) -- luacheck: ignore
    original_calls = original_calls + 1
    return fakeBB(10, 10, "original:" .. tostring(file or (document and document.file)))
end
mods["apps/filemanager/filemanagerbookinfo"] = BookInfo
local plugin_funcs = {}
mods.userpatch = { registerPatchPluginFunc = function(name, fn) plugin_funcs[name] = fn end }
local bim_rows = {}
local BookInfoManager = {}
function BookInfoManager:getBookInfo(path, get_cover) -- luacheck: ignore
    local row = bim_rows[path]
    if not row then return nil end
    local info = {}
    for k, v in pairs(row) do info[k] = v end
    if get_cover and row.has_cover then info.cover_bb = fakeBB(row.cover_w, row.cover_h, "bim:" .. path) end
    return info
end
function BookInfoManager.isCachedCoverInvalid() return true end
local extracted
function BookInfoManager:extractBookInfo(path) -- luacheck: ignore
    extracted = BookInfo:getCoverImage(nil, path)
    if path == "/books/broken.epub" then error("broken book") end
    return "done"
end
mods.bookinfomanager = BookInfoManager

local function write(path, content)
    os.execute("mkdir -p '" .. path:match("^(.*)/") .. "'")
    local f = assert(io.open(path, "wb"))
    f:write(content)
    f:close()
end
-- json needs lpeg, which the host lacks: Lua table literals stand in for the files.
local function literal(v)
    if type(v) == "table" then
        local out = {}
        for k, x in pairs(v) do out[#out + 1] = "[" .. literal(k) .. "]=" .. literal(x) end
        return "{" .. table.concat(out, ",") .. "}"
    end
    return type(v) == "string" and ("%q"):format(v) or tostring(v)
end
local json = {
    encode = literal,
    decode = function(s) return assert(loadstring("return " .. s))() end,
}
mods.json = json
local function account(url, token)
    store.storyteller_sync = { server_url = url, auth_token = token }
    return data .. "/cache/storyteller-home/" .. ((url .. "\0" .. token):gsub("[^%w]", "_")) .. "/"
end

-- ── Load ────────────────────────────────────────────────────────────────
local chunk = assert(loadfile(patches .. "2-fern-storyteller-covers.lua"))
chunk()
local Cover = assert(mods.fern_storyteller_cover, "the patch shares FernStorytellerCover.lua")
check(plugin_funcs.coverbrowser, "the cache hook waits for the cover browser")
plugin_funcs.coverbrowser()
plugin_funcs.coverbrowser() -- a second plugin load wraps nothing twice

-- ── No account, no link ─────────────────────────────────────────────────
eq(Cover.pathFor("/books/a.epub"), nil, "no account: no cover")
local bb = BookInfo:getCoverImage(nil, "/books/a.epub")
eq(bb.path, "original:/books/a.epub", "no account: the file's own cover")

local dir = account("https://st.example", "token-1")
write(dir .. "catalog.json", json.encode({ books = {
    { uuid = "u-down", cover_hash = "aa11" },
    { uuid = "u-side", cover_hash = "bb22" },
    { uuid = "u-cached", cover_hash = "cc33", cached_cover = "dd44.webp" },
    { uuid = "u-none", cover_hash = "ee55" },
} }))
write(dir .. "downloads.json", json.encode({
    ["u-down"] = { path = "/books/down.epub" },
    ["u-none"] = { path = "/books/none.epub" },
    ["u-cached"] = { path = "/books/cached.epub" },
    ["u-relinked-old"] = { path = "/books/relinked.epub", book = { uuid = "u-relinked-old", cover_hash = "aa11" } },
}))
write(dir .. "covers/aa11.jpg", "x")
write(dir .. "covers/bb22.webp", "x")
write(dir .. "covers/dd44.webp", "x")
sidecars["/books/side.epub"] = "u-side"
sidecars["/books/stray.epub"] = "u-unknown"
sidecars["/books/relinked.epub"] = "u-side"

-- ── Linking, as Home does ───────────────────────────────────────────────
eq(Cover.pathFor("/books/down.epub"), dir .. "covers/aa11.jpg", "downloaded: its cover by hash")
eq(Cover.pathFor("/books/side.epub"), dir .. "covers/bb22.webp", "sidecar uuid: its cover")
eq(Cover.pathFor("/books/cached.epub"), dir .. "covers/dd44.webp", "no file for the hash: cached_cover")
eq(Cover.pathFor("/books/none.epub"), nil, "linked, cover not saved yet: nothing")
eq(Cover.pathFor("/books/stray.epub"), nil, "uuid not in the catalog: nothing")
eq(Cover.pathFor("/books/other.epub"), nil, "unlinked: nothing")
eq(Cover.pathFor("/books/relinked.epub"), dir .. "covers/bb22.webp", "relinked: the sidecar's book wins, as on Home")
eq(Cover.pathFor(nil), nil, "no file: nothing")

-- ── getCoverImage ───────────────────────────────────────────────────────
original_calls = 0
local cover, path = BookInfo:getCoverImage({ file = "/books/down.epub" })
eq(cover and cover.path, dir .. "covers/aa11.jpg", "open book: the Storyteller cover")
eq(path, dir .. "covers/aa11.jpg", "and its file")
cover = BookInfo:getCoverImage(nil, "/books/side.epub")
eq(cover and cover.path, dir .. "covers/bb22.webp", "a file by path: the Storyteller cover")
eq(original_calls, 0, "the file's cover is not opened")
cover = BookInfo:getCoverImage(nil, "/books/down.epub", true)
eq(cover.path, "original:/books/down.epub", "Book information's original cover stays the file's")
cover = BookInfo:getCoverImage(nil, "/books/other.epub")
eq(cover.path, "original:/books/other.epub", "unlinked: the file's cover")

-- ── The cover browser's extraction keeps the file's cover ───────────────
plugin_funcs.coverbrowser()
eq(BookInfoManager:extractBookInfo("/books/down.epub"), "done", "extraction: the result passes through")
eq(extracted and extracted.path, "original:/books/down.epub", "extraction: the database gets the file's cover")
check(not pcall(BookInfoManager.extractBookInfo, BookInfoManager, "/books/broken.epub"), "extraction: errors pass through")
cover = BookInfo:getCoverImage(nil, "/books/down.epub")
eq(cover.path, dir .. "covers/aa11.jpg", "after extraction, even a failed one: the Storyteller cover again")

-- ── The cover browser's cache ───────────────────────────────────────────
bim_rows["/books/down.epub"] = { has_cover = "Y", cover_fetched = "Y", cover_w = 200, cover_h = 300, cover_sizetag = "400x600" }
bim_rows["/books/side.epub"] = { cover_fetched = "Y" }
bim_rows["/books/pending.epub"] = { has_cover = "Y", cover_w = 200, cover_h = 300 }
sidecars["/books/pending.epub"] = "u-side"
bim_rows["/books/hidden.epub"] = { has_cover = "Y", cover_fetched = "Y", cover_w = 200, cover_h = 300, ignore_cover = "Y" }
sidecars["/books/hidden.epub"] = "u-side"
bim_rows["/books/other.epub"] = { has_cover = "Y", cover_fetched = "Y", cover_w = 200, cover_h = 300 }
freed, decodes = 0, 0
local info = BookInfoManager:getBookInfo("/books/down.epub", true)
eq(info.cover_bb.path, dir .. "covers/aa11.jpg", "cache: the Storyteller thumbnail")
check(info.cover_bb.w <= 400 and info.cover_bb.h <= 560, "cache: within 400 x 560")
eq(info.cover_bb.w, 373, "cache: the cover's shape is kept (1200 x 1800 → 373 x 560)")
local saved = dir .. "covers/thumbs/aa11-400x560.png"
check(io.open(saved, "rb"), "cache: the fitted cover is saved as a small PNG")
eq(info.cover_w .. "x" .. info.cover_h, info.cover_bb.w .. "x" .. info.cover_bb.h, "cache: sizes follow the thumbnail")
eq(info.has_cover, "Y", "cache: has a cover")
check(freed >= 1, "cache: the replaced thumbnail is freed")
eq(BookInfoManager.isCachedCoverInvalid(info, { max_cover_w = 900, max_cover_h = 1200 }), false,
    "cache: a Storyteller thumbnail is never extracted again")
check(BookInfoManager.isCachedCoverInvalid({}, {}) == true, "cache: other books keep the stock size check")
info = BookInfoManager:getBookInfo("/books/side.epub", true)
eq(info.cover_bb and info.cover_bb.path, dir .. "covers/bb22.webp", "cache: a book without its own cover gets one")
info = BookInfoManager:getBookInfo("/books/hidden.epub", true)
eq(info.cover_bb.path, "bim:/books/hidden.epub", "cache: a hidden cover stays as it was")
info = BookInfoManager:getBookInfo("/books/pending.epub", true)
eq(info.cover_bb.path, "bim:/books/pending.epub", "cache: not fetched yet, nothing is swapped in")
info = BookInfoManager:getBookInfo("/books/other.epub", true)
eq(info.cover_bb.path, "bim:/books/other.epub", "cache: unlinked keeps its thumbnail")
info = BookInfoManager:getBookInfo("/books/down.epub", false)
eq(info.cover_bb, nil, "cache: no cover asked, none made")
eq(BookInfoManager:getBookInfo("/books/unindexed.epub", true), nil, "cache: not indexed stays nil")

-- ── Decoded once, changes noticed ───────────────────────────────────────
decodes = 0
local a = BookInfoManager:getBookInfo("/books/down.epub", true).cover_bb
local b = BookInfoManager:getBookInfo("/books/down.epub", true).cover_bb
eq(decodes, 0, "a kept thumbnail is not decoded again")
check(a ~= b, "each caller gets its own copy")
write(dir .. "catalog.json", json.encode({ books = { { uuid = "u-down", cover_hash = "ff66" } } }))
times[dir .. "catalog.json"] = 2
write(dir .. "covers/ff66.png", "x")
eq(Cover.pathFor("/books/down.epub"), dir .. "covers/ff66.png", "a new cover in the catalog is noticed")
times[dir .. "covers/ff66.png"] = 1
decodes = 0
BookInfoManager:getBookInfo("/books/down.epub", true)
eq(decodes, 1, "the new cover is decoded")
times[dir .. "covers/ff66.png"] = 5
BookInfoManager:getBookInfo("/books/down.epub", true)
eq(decodes, 2, "a rewritten cover file is decoded again")
-- After a restart (memory empty) the saved PNG is read, not the full cover.
Cover._reset()
local reads = {}
local render = mods["ui/renderimage"].renderImageFile
mods["ui/renderimage"].renderImageFile = function(self, path, ...)
    reads[#reads + 1] = path
    return render(self, path, ...)
end
times[dir .. "covers/thumbs/ff66-400x560.png"] = 6
info = BookInfoManager:getBookInfo("/books/down.epub", true)
eq(reads[1], dir .. "covers/thumbs/ff66-400x560.png", "after a restart: the saved small PNG is decoded")
eq(#reads, 1, "after a restart: the full cover is not decoded")
times[dir .. "covers/ff66.png"] = 9
Cover._reset()
reads = {}
BookInfoManager:getBookInfo("/books/down.epub", true)
eq(reads[1], dir .. "covers/ff66.png", "a cover newer than its saved PNG is decoded again")
mods["ui/renderimage"].renderImageFile = render

-- ── Full-size copies for large screens ──────────────────────────────────
eq(Cover.fullPathFor("/books/down.epub"), nil, "no full-size copy yet")
eq(BookInfo:getCoverImage(nil, "/books/down.epub").path, dir .. "covers/ff66.png",
    "large screens: the cached cover until a full-size copy arrives")
write(dir .. "covers/full/aa11.webp", "x") -- an older hash's copy
eq(Cover.fullPathFor("/books/down.epub"), nil, "a copy for another cover_hash is not used")
write(dir .. "covers/full/ff66.webp", "x")
eq(Cover.fullPathFor("/books/down.epub"), dir .. "covers/full/ff66.webp", "the current hash's full-size copy")
cover, path = BookInfo:getCoverImage(nil, "/books/down.epub")
eq(cover.path, dir .. "covers/full/ff66.webp", "large screens: a copy that arrived later is used without a restart")
eq(path, dir .. "covers/full/ff66.webp", "and its file")
mods.search = { onMenuHold = function(_, item) return BookInfo:getCoverImage(nil, item.path) end }
plugin_funcs.calibre()
plugin_funcs.calibre()
eq(mods.search:onMenuHold({path="/books/down.epub"}).path, dir .. "covers/ff66.png",
    "Calibre search shows a thumbnail even with a larger copy available")
eq(BookInfo:getCoverImage(nil, "/books/down.epub").path, dir .. "covers/full/ff66.webp",
    "the next large view still uses its full-size copy")
eq(BookInfo:getCoverImage(nil, "/books/down.epub", true).path, "original:/books/down.epub",
    "Book information's original cover stays the file's")
info = BookInfoManager:getBookInfo("/books/down.epub", true)
eq(info.cover_bb.path, dir .. "covers/ff66.png", "small cards keep the cached cover, never the full-size copy")
eq(Cover.fullPathFor("/books/other.epub"), nil, "an unlinked book has no full-size copy")
mods["ui/renderimage"].renderImageFile = function(self, file, ...)
    if file:find("/full/", 1, true) then return nil end
    return render(self, file, ...)
end
eq(BookInfo:getCoverImage(nil, "/books/down.epub").path, dir .. "covers/ff66.png",
    "a full-size copy that fails to decode falls back to the cached cover")
mods["ui/renderimage"].renderImageFile = render
os.remove(dir .. "covers/full/ff66.webp")
eq(BookInfo:getCoverImage(nil, "/books/down.epub").path, dir .. "covers/ff66.png",
    "a removed full-size copy falls back to the cached cover")

-- ── Asking Home for a full-size copy (markers) ──────────────────────────
local long = string.rep("ab", 32)
local side_file = data .. "/books/side-long.epub"
write(side_file, "epub")
sidecars[side_file] = "u-long"
sidecars["/books/nowhere.epub"] = "u-long"
write(dir .. "catalog.json", json.encode({ books = {
    { uuid = "u-down", cover_hash = "ff66" }, { uuid = "u-long", cover_hash = long } } }))
times[dir .. "catalog.json"] = 3
write(dir .. "covers/" .. long .. ".webp", "x")
local asked = 0
mods.storyteller_home_full_covers = function() asked = asked + 1 end
local marker = dir .. "covers/full/" .. long .. ".want"
local function readFile(file)
    local f = io.open(file, "rb")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return content
end
eq(BookInfo:getCoverImage(nil, side_file).path, dir .. "covers/" .. long .. ".webp",
    "a sidecar-linked book without a copy: the cached cover")
eq(readFile(marker), side_file, "and a marker with the book's path asks Home for its copy")
eq(asked, 1, "Home is asked once")
os.remove(marker)
BookInfo:getCoverImage(nil, side_file)
eq(readFile(marker), nil, "repaints write nothing again in this session")
eq(asked, 1, "nor ask again")
Cover._reset()
Cover.thumbnail(side_file, 400, 560)
eq(readFile(marker), side_file, "a small card (Opening, a list) also leaves the marker")
eq(asked, 2, "and asks Home")
os.remove(marker)
Cover._reset()
Cover.render("/books/nowhere.epub")
eq(readFile(marker), nil, "a book file not on the Kobo leaves no marker")
write(dir .. "covers/full/" .. long .. ".webp", "x")
Cover._reset()
eq(Cover.render(side_file).path, dir .. "covers/full/" .. long .. ".webp", "with its copy the large screen is sharp")
eq(readFile(marker), nil, "and no marker is written")
mods.storyteller_home_full_covers = nil
Cover._reset()
os.remove(dir .. "covers/full/" .. long .. ".webp")
check(pcall(Cover.render, side_file), "without Home loaded a marker is still written safely")
eq(readFile(marker), side_file, "the marker waits for Home")

-- The open book changes its link before the sidecar is saved.
local other_hash = string.rep("a", 64)
write(dir .. "catalog.json", json.encode({ books = {
    { uuid = "u-new", cover_hash = other_hash }, { uuid = "u-long", cover_hash = long } } }))
times[dir .. "catalog.json"] = 4
write(dir .. "covers/full/" .. other_hash .. ".webp", "x")
local current_id = "u-new"
mods["apps/reader/readerui"] = { instance = {document = { file = side_file }, doc_settings = {
    readSetting = function(_, key) if key == "storyteller_book_uuid" then return current_id end end,
} } }
eq(Cover.fullPathFor(side_file), dir .. "covers/full/" .. other_hash .. ".webp", "unsaved Book link wins over the sidecar")
eq(Cover.fullPathFor("/books/nowhere.epub"), nil, "another book never borrows the open link")
os.remove(marker)
current_id = "u-long"
Cover.render(side_file)
eq(readFile(marker), side_file, "switching back can request a previously pruned full-size cover")
mods["apps/reader/readerui"] = nil

account("https://st.example", "token-2")
eq(Cover.pathFor("/books/down.epub"), nil, "another account: its own cache")
store.storyteller_sync = { server_url = "https://st.example", auth_token = "" }
eq(Cover.pathFor("/books/down.epub"), nil, "signed out: nothing")

os.execute("rm -rf '" .. data .. "'")
print(("fern-storyteller-covers: %d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
