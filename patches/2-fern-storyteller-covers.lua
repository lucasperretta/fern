--[[
Fern covers: every screen shows a book's Storyteller cover, as Home does
(maintainer decision, 2026-12-13).

Home already draws the cover the Storyteller server sent, cached on the Kobo.
Other screens asked KOReader for the book file's own cover. Two hooks send
them to the cached Storyteller cover instead (FernStorytellerCover.lua):

- FileManagerBookInfo:getCoverImage: the sleep screen, Book details (and the
  end-of-book page), the full-screen Book cover viewer and the listening lock
  screen. These large screens get the full-size copy Home keeps for a
  linked book on the Kobo when there is one. Book information's "original cover"
  (force_orig) stays the file's.
- BookInfoManager:getBookInfo (the cover browser's cache): the Continue
  reading and narration cards in the panel, the Opening card, the covers in
  a folder opened from Home, and Recently opened and Collections. A book whose
  cover is hidden (ignore_cover) stays hidden.

A book the cover browser has no record of yet (its lists never showed it) is
left to those lists, which index it when they draw it. The three cards don't
wait for that: they ask FernStorytellerCover.bookInfo for the Storyteller
cover, title and author (kobo-menu-screens.lua, bookInfo).

The cover browser's own extraction is left alone, so its database keeps the
file's covers and deleting this patch needs no cache rebuild.

A book with no saved Storyteller cover (not downloaded or linked, or its
cover not fetched yet) keeps the file's cover. Delete this file to return
every screen to the file's cover; Home is unaffected.
]]
local logger = require("logger")
local userpatch = require("userpatch")

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Cover = package.loaded.fern_storyteller_cover
if not Cover then
    local ok, loaded = pcall(dofile, directory .. "FernStorytellerCover.lua")
    if not ok then
        logger.warn("Fern covers: FernStorytellerCover.lua did not load:", loaded)
        return
    end
    Cover = loaded
    package.loaded.fern_storyteller_cover = Cover
end

-- Thumbnails at most this size (FernStorytellerCover.lua).
local THUMB_W, THUMB_H = Cover.THUMB_W or 400, Cover.THUMB_H or 560

-- Set while the cover browser extracts a book into its database.
local extracting = 0
local calibre_thumbnail

local BookInfo = require("apps/filemanager/filemanagerbookinfo")
if not BookInfo._fern_storyteller_cover then
    BookInfo._fern_storyteller_cover = true
    local getCoverImage = BookInfo.getCoverImage
    function BookInfo:getCoverImage(document, file, force_orig)
        if not force_orig and extracting == 0 then
            if file and file == calibre_thumbnail then
                local small, path = Cover.thumbnail(file, 300, 450)
                if small then return small, path end
                return getCoverImage(self, document, file, force_orig)
            end
            local bb, path = Cover.render(file or (document and document.file))
            if bb then return bb, path end
        end
        return getCoverImage(self, document, file, force_orig)
    end
end

-- Calibre also calls getCoverImage, but a held search result only needs
-- a thumbnail. Scope that exception to the result being shown.
userpatch.registerPatchPluginFunc("calibre", function()
    local search = package.loaded.search
    if type(search) ~= "table" or type(search.onMenuHold) ~= "function" or search._fern_thumbnail then return end
    local hold = search.onMenuHold
    search._fern_thumbnail = true
    local function finish(previous, ok, ...)
        calibre_thumbnail = previous
        if not ok then error((...), 0) end
        return ...
    end
    function search:onMenuHold(item, ...)
        local previous = calibre_thumbnail
        calibre_thumbnail = item and item.path
        return finish(previous, pcall(hold, self, item, ...))
    end
end)

userpatch.registerPatchPluginFunc("coverbrowser", function()
    local ok, BookInfoManager = pcall(require, "bookinfomanager")
    if not ok or not BookInfoManager or BookInfoManager._fern_storyteller_cover then return end
    BookInfoManager._fern_storyteller_cover = true
    local getBookInfo = BookInfoManager.getBookInfo
    function BookInfoManager:getBookInfo(filepath, get_cover)
        local info = getBookInfo(self, filepath, get_cover)
        -- Not fetched yet: the menus drop this info unfreed and ask again later.
        if not (get_cover and type(info) == "table") or info.ignore_cover or info._is_directory
                or not info.cover_fetched then
            return info
        end
        local bb = Cover.thumbnail(filepath, THUMB_W, THUMB_H)
        if bb then
            if info.cover_bb and info.cover_bb.free then info.cover_bb:free() end
            info.cover_bb, info.has_cover = bb, "Y"
            info.cover_w, info.cover_h = bb:getWidth(), bb:getHeight()
            info._fern_storyteller_cover = true
        end
        return info
    end
    local extractBookInfo = BookInfoManager.extractBookInfo
    local function finish(ok, ...)
        extracting = extracting - 1
        if not ok then error((...), 0) end
        return ...
    end
    function BookInfoManager:extractBookInfo(...)
        extracting = extracting + 1
        return finish(pcall(extractBookInfo, self, ...))
    end
    -- The size check compares the cached thumbnail with the file's own cover.
    -- A Storyteller cover is not that thumbnail: never ask to extract it again,
    -- or every repaint would start another extraction.
    local isCachedCoverInvalid = BookInfoManager.isCachedCoverInvalid
    function BookInfoManager.isCachedCoverInvalid(bookinfo, cover_specs)
        if type(bookinfo) == "table" and bookinfo._fern_storyteller_cover then return false end
        return isCachedCoverInvalid(bookinfo, cover_specs)
    end
end)
