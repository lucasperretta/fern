-- KOBO_RENDER_SCRIPT=phase9/h.lua. Collections & favorites in every state the reader can see. See phase9/shelves.lua.
local loaded, S = pcall(dofile, "/patches/shelves.lua")
if not loaded then print("KOBO_ERROR " .. tostring(S)); return end
S.run(function()
    local C, books = S.collections, S.books
    local function fill(name, list)
        if not C.coll[name] then C:addCollection(name) end
        for file in pairs(C.coll[name]) do C.coll[name][file] = nil end
        for _, title in ipairs(list) do C:addItem(books[title] or S.library .. "/" .. title .. ".epub", name) end
    end
    local function missing(name, title) -- as the list keeps a book whose file is gone
        local file = S.library .. "/" .. title .. ".epub"
        C.coll[name][file] = { file = file, text = title .. ".epub", order = 100, missing = true,
            attr = { size = 0, access = 0, modification = 0, change = 0 } }
    end
    local function base()
        for name in pairs(C.coll) do if name ~= "favorites" then C:removeCollection(name) end end
        C.coll_default = nil
        fill("favorites", { "The Salt Orchard", "Copper Winter", "Paper Lanterns", "Small Hours", "Low Water" })
        fill("Sea stories", { "Harbour of Glass", "The Ninth Ferry", "Low Water", "Winter Ferries", "The Borrowed Coast" })
        fill("Part 9", { "Field Notes on Moss", "Still Life with Rain" })
        fill("Part 10", { "A Map of Echoes" })
        fill("To lend", {})
        C.coll_default, C.coll_settings["Sea stories"].default = "Sea stories", true
        C.coll_settings["Part 9"].folders = { [S.library .. "/Essays"] = { subfolders = false } }
    end
    local list = S.manager.collections
    local function overview() list:onShowCollList(); local win = S.win(); if win.view.name then win:back() end end
    local function one(name) list:onShowColl(name) end
    local function many()
        for i = 1, 11 do fill("Reading group, part " .. i, { S.titles[i], S.titles[i + 1], S.titles[i + 2] }) end
        fill("Letters and observatories of the northern coast, collected in the long winter", { S.titles[7], S.titles[3] })
    end
    local function long() fill("Sea stories", S.titles); missing("Sea stories", "The Drowned Almanac") end

    S.each(function()
        base()
        S.scene("overview", overview)
        S.scene("overview-held", function() overview(); S.hold("Sea stories") end)
        S.scene("favorites-held", function() overview(); S.hold("Favorites") end)
        S.scene("overview-sort", function() overview(); S.tap("sort") end)
        S.scene("overview-new", function() overview(); S.tap("plus") end)
        S.scene("overview-remove", function() overview(); S.hold("To lend"); S.row("Remove collection…") end)
        S.scene("collection", function() one("Sea stories") end)
        S.scene("collection-more", function() one("Sea stories"); S.tap("more") end)
        S.scene("collection-filter", function() one("Sea stories"); S.tap("filter") end)
        S.scene("collection-sort", function() one("Sea stories"); S.tap("sort") end)
        S.scene("collection-held", function() one("Sea stories"); S.hold("Low Water") end)
        S.scene("collection-files", function()
            one("Sea stories"); S.hold("Low Water"); S.row("More actions"); S.row("Files & folders")
        end)
        S.scene("collection-empty", function() one("To lend") end)
        S.scene("collection-add", function() one("To lend"); S.tap("card") end)
        S.scene("collection-marks", function() one("Part 9") end)
        S.scene("collection-filter-on", function()
            one("Sea stories"); S.tap("filter"); S.row("Reading"); S.tap("filter")
        end)
        C.coll_settings["Sea stories"].filter = nil
        S.scene("collection-actions-none", function() one("Sea stories"); S.win():startSelection(); S.tap("actions") end)
        S.scene("collection-select", function()
            one("Sea stories")
            S.win():startSelection({ [books["Low Water"]] = true, [books["Winter Ferries"]] = true })
        end)
        S.scene("collection-actions", function()
            one("Sea stories")
            S.win():startSelection({ [books["Low Water"]] = true, [books["Winter Ferries"]] = true })
            S.tap("actions")
        end)
        S.scene("collection-search", function()
            one("Sea stories")
            S.win():startSearch(); S.tick()
            S.type("ferr")
        end)
        S.scene("collection-search-closed", function()
            one("Sea stories")
            S.win():startSearch(); S.tick()
            S.type("ferr")
            S.win():hideKeyboard()
        end)
        S.scene("collection-pick", function() one("Sea stories"); S.win():addBook("Sea stories") end)
        S.scene("collection-choose", function() one("Sea stories"); S.lists.addSelected(S.win(), {
            title = "Add to collection", files = { [books["Low Water"]] = true }, exclude = "Sea stories" }) end)
        -- From an open book.
        local book = S.reader("Harbour of Glass")
        S.scene("book-overview", function() book.collections:onShowCollList(); S.win():back() end)
        S.scene("book-collection", function() book.collections:onShowColl("Sea stories") end)
        S.scene("book-collection-more", function() book.collections:onShowColl("Sea stories"); S.tap("more") end)
        S.scene("book-collection-held", function() book.collections:onShowColl("Sea stories"); S.hold("Harbour of Glass") end)
        S.scene("book-collection-files", function()
            book.collections:onShowColl("Sea stories"); S.hold("Harbour of Glass"); S.row("More actions"); S.row("Files & folders")
        end)
        long()
        S.scene("long", function() one("Sea stories"); S.win():turn(1) end)
        S.scene("long-held", function() one("Sea stories"); S.win():turn(1); S.hold("The Drowned Almanac") end)
        S.scene("long-filtered", function()
            one("Sea stories"); S.tap("filter"); S.row("Deleted")
        end)
        C.coll_settings["Sea stories"].filter = nil
        S.scene("long-select", function()
            one("Sea stories"); S.win():turn(1); S.win():startSelection(); S.tap("The Drowned Almanac"); S.tap(S.titles[14])
        end)
        S.scene("long-value", function()
            one("Sea stories"); S.tap("filter"); S.row("Series"); S.row(S.long_series)
        end)
        C.coll_settings["Sea stories"].filter = nil
        many()
        S.scene("many-choose", function() one("Sea stories"); S.lists.addSelected(S.win(), {
            title = "Add to collection", files = { [books["Low Water"]] = true } }); S.row("Part 9") end)
        S.scene("many", overview)
        S.scene("many-arrange", function() overview(); S.tap("sort"); S.row("Manual sorting"); S.row("Part 9") end)
    end)
end)
