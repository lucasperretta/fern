-- run-host:
-- covers: patches/*.lua patches/storyteller-home/*.lua patches/fern-shelf-icons/*.svg
-- covers: patches/kobo-menu-icons/*/*.svg assets/home-backgrounds/* icons/lucide-fine/*.svg
-- covers: tests/support/*.lua tests/home/s*/*.lua tests/phase9/support/*.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local lists = T.use("lists")

local function order(entries, file)
    for _, entry in ipairs(entries or {}) do
        if entry.file == file then return entry.order end
    end
end

local function observe(C, file, action)
    local write, saved = C.write, {}
    function C:write(...)
        write(self, ...)
        saved[#saved + 1] = dofile(file)
    end
    local ok, err = pcall(action)
    C.write = write
    T.check(ok, tostring(err))
    return saved
end

local function newCollection(L, name)
    L.row("New collection")
    L.sheet().input():setText(name)
    L.sheet():activate("primary")
    L.k.ui.tick()
end

local function scenario(kind)
    local L = lists{ books = 5 }
    local C, M = require("readcollection"), package.loaded.fern_shelf_list
    local first, existing, missing = L.path .. "/book01.epub", L.path .. "/book02.epub", L.path .. "/book03.epub"
    local favorite, failed = L.path .. "/book04.epub", L.path .. "/book05.epub"
    local file = require("datastorage"):getSettingsDir() .. "/collection.lua"
    local note = require("datastorage"):getDataDir() .. "/settings/fern-removed-downloads.json"
    C:addCollection("Sea")
    C:addCollection("Sky")
    if kind ~= "new" then C:addCollection("Hill") end
    for _, book in ipairs{ first, existing, missing, favorite, failed } do C:addItem(book, "Sea") end
    C:addItem(existing, "Sky")
    C:addItem(missing, "Sky")
    C:addItem(favorite, "favorites")
    C.coll_settings.Sea.filter = { show = { status = { new = true } } }
    C:write()

    L.manager().collections:onShowColl("Sea")
    L.paint()
    L.tap("more")
    L.row("Select books")
    for _, book in ipairs{ "book01", "book02", "book03", "book05" } do L.tap(book) end
    L.tap("actions")
    L.row("Move to collection")
    L.row("Sky")
    if kind == "new" then newCollection(L, "Hill") else L.row("Hill") end

    if kind == "stale" then
        newCollection(L, "Bay")
        C:removeCollection("Sky")
        C:write()
        local saves = observe(C, file, function() L.row("Save") end)
        T.eq(#saves, 0, "a vanished destination aborts before any write")
        T.check(C.coll.Sea[first] and not C.coll.Hill[first] and not C.coll.Bay and not L.undo,
            "a vanished destination leaves the book and gives no success notice")
        return
    end

    -- Remove download finishes while the chooser is open.
    L.home.files[missing] = nil
    M.removedBooks()["77777777-0000-0000-0000-000000000000"] =
        { path = missing, real = missing, collections = { Sea = 3, Sky = 2 }, opened = 100 }
    assert(M.saveRemovedBooks())
    local record = L.read(note)

    -- The file can be looked up for one destination but disappears during the next lookup.
    local ffiUtil = require("ffi/util")
    local add, realpath = C.addItemsMultiple, ffiUtil.realpath
    function C:addItemsMultiple(...)
        local lookups = 0
        function ffiUtil.realpath(path)
            if path == failed then
                lookups = lookups + 1
                if lookups == 3 then return nil end
            end
            return realpath(path)
        end
        local ok, err = pcall(add, self, ...)
        ffiUtil.realpath = realpath
        assert(ok, err)
    end
    local move = observe(C, file, function() L.row("Save") end)
    C.addItemsMultiple = add
    T.eq(#move, 2, "two saves for Move")
    local both, moved = move[1] or {}, move[2] or {}
    T.check(order(both.Sea, first) == 1 and order(both.Sky, first) and order(both.Hill, first),
        "the first Move save has both source and destinations")
    T.check(not order(moved.Sea, first) and order(moved.Sky, first) and order(moved.Hill, first),
        "the second Move save removes only the source membership")
    T.check(order(both.Sea, failed) == 5 and order(moved.Sea, failed) == 5
        and not order(moved.Sky, failed) and not order(moved.Hill, failed), "an incomplete add leaves the book in the source")
    T.eq(L.undo and L.undo.text, "2 books moved to 2 collections", "only moved books count")
    T.eq(L.read(note), record, "Move keeps the Remove download record")

    local undo = observe(C, file, function() L.undo.undo() end)
    T.eq(#undo, 2, "two saves for Undo")
    both = undo[1] or {}
    local restored = undo[2] or {}
    T.check(order(both.Sea, first) == 1 and order(both.Sky, first) and order(both.Hill, first),
        "the first Undo save has both source and destinations")
    T.check(order(restored.Sea, first) == 1 and order(restored.Sea, existing) == 2 and not order(restored.Sky, first)
        and restored.Hill and #restored.Hill == 0, "Undo restores the original manual order and removes its destination entries")
    for _, saved in ipairs{ move, undo } do
        for _, snapshot in ipairs(saved) do
            T.eq(order(snapshot.favorites, favorite), 1, "each save preserves Favorites")
            T.eq(order(snapshot.Sky, existing), 1, "each save preserves an existing destination membership")
            T.check(snapshot.Sea.settings.filter.show.status.new, "each save preserves the source filter")
        end
    end
    T.eq(L.read(note), record, "Undo keeps the Remove download record")
end

scenario()
scenario("new")
scenario("stale")
T.finish()
