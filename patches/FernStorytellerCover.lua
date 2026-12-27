--[[
The Storyteller cover of a local book, as Home draws it.

Home shows the cover the Storyteller server sent, cached on the Kobo under
cache/storyteller-home/<account>/covers/, for a book that is linked exactly:
downloaded from Storyteller to this path (downloads.json), or carrying the
book's uuid in its sidecar (storyteller_book_uuid). This module answers the
same question for any file, so every screen can show the same cover
(maintainer decision, 2026-12-13).

  Cover.pathFor(file)        the cached cover file, or nil
  Cover.fullPathFor(file)    the full-size copy Home keeps for a book on the
                             Kobo (covers/full/<cover_hash>.<ext>), or nil
  Cover.wantFull(file)       ask Home for that copy (a covers/full/<hash>.want
                             marker); render and thumbnail call it
  Cover.render(file)         a new blitbuffer of the cover for a large screen:
                             the full-size copy when there is one, else the
                             cached cover, or nil (the caller frees it)
  Cover.thumbnail(file, w, h) a new blitbuffer of the cover fitted in w × h,
                             or nil (the caller frees it). Each fitted cover
                             is saved once as a small PNG beside the cache
                             (covers/thumbs/), and the last pages' worth are
                             kept decoded and copied, so lists never decode
                             a full cover again
  Cover.bookInfo(file, info) book info for a small card (the panel's cards and
                             the Opening book card): info, the cover browser's
                             record or nil, with the Storyteller cover put in
                             where it has none, and the Storyteller title and
                             author where it has none. A book the cover browser
                             never indexed gets all three
  Cover.bookText(file, info) the same without a cover: only the title and
                             author are filled in, and nothing is decoded.
                             They need no saved cover
  Cover.downloads()          the books Home downloaded, newest first ({ path,
                             added }), and a text that changes with that list
                             and when a full-size cover arrives
A book with no saved Storyteller cover gets nil, and callers keep the book
file's own cover. Every lookup checks the files again, so a full-size copy
that arrives later is used by the next screen that asks.
]]
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local M = {}

local extensions = { "webp", "jpg", "png" }
local KEEP = 16 -- decoded thumbnails kept (more than a 4 × 3 page or a list page)
-- Thumbnails for cards and lists are at most this size: a 4 × 3 Home or
-- Recently opened tile on the Libra Colour (about 300 × 420) and the panel
-- cards fit inside it. One size, so one saved PNG serves them all.
M.THUMB_W, M.THUMB_H = 400, 560

local function mtime(path)
    return lfs.attributes(path, "modification")
end

local function readJSON(path)
    local file = io.open(path, "rb")
    if not file then return end
    local content = file:read("*a")
    file:close()
    local ok, value = pcall(require("json").decode, content)
    if ok and type(value) == "table" then return value end
end

-- The signed-in account's cache folder, as StorytellerHome.lua names it.
local account = { id = nil, dir = nil }
local function accountDir()
    local settings = G_reader_settings and G_reader_settings:readSetting("storyteller_sync")
    if type(settings) ~= "table" or type(settings.server_url) ~= "string"
            or type(settings.auth_token) ~= "string" or settings.auth_token == "" then
        return
    end
    local id = settings.server_url .. "\0" .. settings.auth_token
    if account.id ~= id then
        local sha256 = require("ffi/sha2").sha256
        account.id = id
        account.dir = require("datastorage"):getDataDir() .. "/cache/storyteller-home/" .. sha256(id) .. "/"
    end
    return account.dir
end

-- catalog.json and downloads.json, read again only when they change.
local files = {}
local function load(dir, name)
    local path = dir .. name
    local stamp = mtime(path)
    local entry = files[path]
    if not entry or entry.stamp ~= stamp then
        entry = { stamp = stamp, value = stamp and readJSON(path) or {} }
        files[path] = entry
        if name == "catalog.json" then
            entry.by_uuid = {}
            for _, book in ipairs(entry.value.books or {}) do
                if type(book) == "table" and book.uuid then entry.by_uuid[book.uuid] = book end
            end
        else
            entry.by_path = {}
            for uuid, download in pairs(entry.value) do
                if type(download) == "table" and type(download.path) == "string" then
                    entry.by_path[download.path] = { uuid = uuid, book = download.book }
                end
            end
        end
    end
    return entry
end

-- The sidecar's storyteller_book_uuid, read again only when the sidecar changes.
local sidecars = {}
local function sidecarUuid(file)
    -- Book link updates the open document before KOReader saves its sidecar.
    local reader = package.loaded["apps/reader/readerui"]
    local ui = type(reader) == "table" and reader.instance
    if ui and ui.document and (ui.document.file or ui.document.file_path) == file and ui.doc_settings then
        sidecars[file] = nil
        return ui.doc_settings:readSetting("storyteller_book_uuid")
    end
    local DocSettings = require("docsettings")
    local sidecar = DocSettings:findSidecarFile(file)
    if not sidecar then
        sidecars[file] = nil
        return
    end
    local stamp = mtime(sidecar)
    local entry = sidecars[file]
    if not entry or entry.sidecar ~= sidecar or entry.stamp ~= stamp then
        local ok, uuid = pcall(function()
            return DocSettings:open(file):readSetting("storyteller_book_uuid")
        end)
        entry = { sidecar = sidecar, stamp = stamp, uuid = ok and uuid or nil }
        sidecars[file] = entry
    end
    return entry.uuid
end

-- Home's own rule (StorytellerHome.lua, Home:items and Home:coverFor).
local function coverFile(dir, book)
    if type(book) ~= "table" then return end
    if type(book.cover_hash) == "string" then
        for _, ext in ipairs(extensions) do
            local path = dir .. "covers/" .. book.cover_hash .. "." .. ext
            if lfs.attributes(path, "mode") == "file" then return path end
        end
    end
    local name = book.cached_cover
    if type(name) == "string" and name:match("^%x+%.[a-z]+$") then
        local path = dir .. "covers/" .. name
        if lfs.attributes(path, "mode") == "file" then return path end
    end
end

-- The book a file is linked to, by Home's rule: the sidecar's uuid names the
-- book first, as in Home:items, else a download record for this path.
local function linkedBook(dir, file)
    local catalog = load(dir, "catalog.json")
    local downloads = load(dir, "downloads.json")
    local uuid = sidecarUuid(file)
    if uuid then
        local download = downloads.value[uuid]
        if type(download) == "table" and download.path == file then
            return catalog.by_uuid[uuid] or download.book
        end
        return catalog.by_uuid[uuid]
    end
    local download = downloads.by_path[file]
    if download then return catalog.by_uuid[download.uuid] or download.book end
end

-- The full-size copy Home fetches for a downloaded book (StorytellerHome.lua,
-- startFullCovers): covers/full/<cover_hash>.<ext>.
local function fullCopy(dir, hash)
    if type(hash) ~= "string" or not hash:match("^%x+$") then return end
    for _, ext in ipairs(extensions) do
        local path = dir .. "covers/full/" .. hash .. "." .. ext
        if lfs.attributes(path, "mode") == "file" then return path end
    end
end

-- The copy to show. A cover that changed on the server is not on the Kobo at once:
-- until it is, the cover before it shows, and its copy too.
local function fullFile(dir, book)
    if type(book) ~= "table" then return end
    local copy = fullCopy(dir, book.cover_hash)
    if copy or type(book.cached_cover) ~= "string" then return copy end
    local small = coverFile(dir, book)
    if small == dir .. "covers/" .. book.cached_cover then return fullCopy(dir, book.cached_cover:match("^(%x+)%.")) end
end

local marked = {}
local function lookup(file, pick)
    if type(file) ~= "string" or file == "" then return end
    local ok, result = pcall(function()
        local dir = accountDir()
        if not dir then return end
        local book = linkedBook(dir, file)
        -- A refresh can prune the previous edition while this book stays open.
        local key = dir .. "\0" .. file
        if not book or marked[key] ~= book.cover_hash then marked[key] = nil end
        return pick(dir, book)
    end)
    if not ok then
        logger.warn("Fern Storyteller cover:", result)
        return
    end
    return result
end

function M.pathFor(file)
    return lookup(file, coverFile)
end

function M.fullPathFor(file)
    return lookup(file, fullFile)
end

-- Ask Home for a full-size copy of a linked book on the Kobo: a marker
-- covers/full/<cover_hash>.want holding the book's path. Home fetches the
-- original for each marker (and each download) and drops markers whose book
-- is gone or whose cover changed. A marker is written once: a session memo
-- and the files themselves are checked first, so repaints write nothing.
local function wantFull(dir, book, file)
    local hash = type(book) == "table" and book.cover_hash
    if type(hash) ~= "string" or #hash ~= 64 or not hash:match("^%x+$") then return end
    local key = dir .. "\0" .. file
    if marked[key] == hash then return end
    marked[key] = hash
    if fullCopy(dir, hash) or lfs.attributes(file, "mode") ~= "file" then return end
    local folder = dir .. "covers/full/"
    local marker = folder .. hash .. ".want"
    if lfs.attributes(marker, "mode") == "file" then return end
    require("util").makePath(folder)
    local out = io.open(marker .. ".new", "wb")
    if not out then return end
    local wrote = out:write(file)
    local closed = out:close()
    if not (wrote and closed and os.rename(marker .. ".new", marker)) then
        os.remove(marker .. ".new")
        return
    end
    -- Home, when loaded, starts the fetch on connected Wi-Fi (never turns it on).
    local request = package.loaded.storyteller_home_full_covers
    if type(request) == "function" then pcall(request) end
end

function M.wantFull(file)
    return lookup(file, function(dir, book) return wantFull(dir, book, file) end)
end

local function decode(path, w, h)
    local ok, bb = pcall(function()
        return require("ui/renderimage"):renderImageFile(path, false, w, h)
    end)
    if ok and bb then return bb end
    logger.warn("Fern Storyteller cover: could not decode", path, bb)
end

-- Large screens (sleep screen, Book details, Book cover and the
-- listening lock screen) take the full-size copy; a copy that fails to decode falls back to
-- the cached cover. Thumbnails below always use the cached cover.
function M.render(file)
    local full = M.fullPathFor(file)
    local bb = full and decode(full)
    if bb then return bb, full end
    if full then
        -- A copy that won't decode is removed, so the next fetch replaces it.
        os.remove(full)
        full = nil
    end
    M.wantFull(file)
    local path = M.pathFor(file)
    return path and decode(path), path
end

-- Fit w × h, keeping the cover's shape.
local function fitted(bb, w, h)
    local bw, bh = bb:getWidth(), bb:getHeight()
    if bw <= w and bh <= h then return bb end
    local scale = math.min(w / bw, h / bh)
    local RenderImage = require("ui/renderimage")
    return RenderImage:scaleBlitBuffer(bb, math.max(1, math.floor(bw * scale + 0.5)),
        math.max(1, math.floor(bh * scale + 0.5)), true)
end

-- The saved fitted cover: covers/thumbs/<cover name>-<w>x<h>.png.
local function savedThumb(path, w, h)
    local folder, name = path:match("^(.*/)([^/]+)$")
    return folder .. "thumbs/" .. name:gsub("%.[^.]+$", "") .. "-" .. w .. "x" .. h .. ".png"
end

local function fittedCover(path, stamp, w, h)
    local saved = savedThumb(path, w, h)
    local saved_stamp = mtime(saved)
    if saved_stamp and stamp and saved_stamp >= stamp then
        local bb = decode(saved)
        if bb then return bb end
    end
    local bb = decode(path)
    if not bb then return end
    bb = fitted(bb, w, h)
    local ok, err = pcall(function()
        require("util").makePath(saved:match("^(.*)/"))
        bb:writePNG(saved)
    end)
    if not ok then logger.warn("Fern Storyteller cover: could not save", saved, err) end
    return bb
end

local thumbs = {}
function M.thumbnail(file, w, h)
    local path = M.pathFor(file)
    if not path then return end
    -- A linked book shown in a list or on the Opening book card is on the Kobo:
    -- ask for its full-size copy, so its first large screen is likely sharp.
    M.wantFull(file)
    local stamp = mtime(path)
    for i, entry in ipairs(thumbs) do
        if entry.path == path and entry.stamp == stamp and entry.w == w and entry.h == h then
            if i > 1 then table.insert(thumbs, 1, table.remove(thumbs, i)) end
            return entry.bb:copy(), path
        end
    end
    local bb = fittedCover(path, stamp, w, h)
    if not bb then return end
    table.insert(thumbs, 1, { path = path, stamp = stamp, w = w, h = h, bb = bb })
    while #thumbs > KEEP do table.remove(thumbs).bb:free() end
    return bb:copy(), path
end

local function text(value)
    if type(value) ~= "string" then return end
    value = value:match("^%s*(.-)%s*$")
    return value ~= "" and value or nil
end

-- A record that already has a cover, or hides it, is left as it came.
local function complete(info)
    return info and (info.ignore_cover or info._is_directory or info.has_cover and info.cover_bb)
end

local function fillText(info, book)
    if not info.ignore_meta then
        info.title = text(info.title) or text(book.title)
        info.authors = text(info.authors) or text(book.author)
    end
    return info
end

-- The cover browser has a record only for books one of its lists has shown.
-- Home draws its own tiles, so on a Kobo whose books all came through Home it
-- has none, and the cards that read it (Continue reading, Original narration,
-- Opening) had a title only. Here they get the Storyteller cover, with the
-- title and author of the linked book where the record has none. A hidden
-- cover stays hidden, hidden metadata stays hidden, and a book with no saved
-- Storyteller cover is returned as it came. The caller frees cover_bb.
function M.bookInfo(file, info)
    if info ~= nil and type(info) ~= "table" then return info end
    if complete(info) then return info end
    local book = lookup(file, function(_, linked) return linked end)
    if type(book) ~= "table" then return info end
    local bb = M.thumbnail(file, M.THUMB_W, M.THUMB_H)
    if not bb then return info end
    info = info or {}
    info.cover_bb, info.has_cover = bb, "Y"
    info.cover_w, info.cover_h = bb:getWidth(), bb:getHeight()
    info._fern_storyteller_cover = true
    return fillText(info, book)
end

-- For the Opening book card when it skips covers after a slow decode: info is
-- the cover browser's record read without its cover, or nil.
function M.bookText(file, info)
    if info ~= nil and type(info) ~= "table" then return info end
    if info and (info.has_cover or complete(info)) then return info end
    local book = lookup(file, function(_, linked) return linked end)
    if type(book) ~= "table" then return info end
    return fillText(info or {}, book)
end

function M.downloads()
    local dir = accountDir()
    if not dir then return {}, "" end
    local entry = load(dir, "downloads.json")
    -- Save battery between touches. Both cover workers only read this list.
    -- Full-size covers can arrive without a change to the downloads file.
    local list = entry.sorted
    if not list then
        list = {}
        for path, download in pairs(entry.by_path) do
            local record = entry.value[download.uuid]
            list[#list + 1] = { path = path, added = tonumber(record.added_at) or 0 }
        end
        table.sort(list, function(a, b) return a.added > b.added end)
        entry.sorted = list
    end
    return list, table.concat({ tostring(entry.stamp), #list, list[1] and list[1].added or 0,
        tostring(mtime(dir .. "covers/full")) }, " ")
end

-- For tests.
function M._reset()
    account.id, account.dir = nil, nil
    files, sidecars, marked = {}, {}, {}
    for _, entry in ipairs(thumbs) do entry.bb:free() end
    thumbs = {}
end

return M
