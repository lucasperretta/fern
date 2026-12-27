-- KOBO_RENDER_SCRIPT=phase9/i.lua. Recently opened in every state the reader can see. See phase9/shelves.lua.
local loaded, S = pcall(dofile, "/patches/shelves.lua")
if not loaded then print("KOBO_ERROR " .. tostring(S)); return end
S.run(function()
    local books, R = S.books, S.history
    local AWAY = { "aaaaaaaa-0000-0000-0000-000000000001", "aaaaaaaa-0000-0000-0000-000000000002" }
    S.collections:addItem(books["Copper Winter"], "favorites")
    S.collections:addItem(books["The Salt Orchard"], "favorites")
    S.home.state.books = {
        { uuid = AWAY[1], title = "A Map of Echoes", author = "Theo Lindqvist" },
        { uuid = AWAY[2], title = "Winter Ferries", author = "Sana Okafor" },
    }
    local function history(titles)
        R.hist = {}
        for i, title in ipairs(titles) do
            local file = books[title] or S.library .. "/" .. title .. ".epub"
            R.hist[i] = { file = file, time = 1000 - i * 10, text = title .. ".epub", dim = not books[title], select_enabled = true, mandatory = "" }
        end
    end
    local MIXED = { "The Salt Orchard", "Nightjar Season", "The Drowned Almanac", "Copper Winter", "Low Water",
        "Harbour of Glass", "Letters from the Tidal Observatory, with a Preface on Fog and Other Weather", "An Hour of Snow",
        "The Ninth Ferry", "Field Notes on Moss", "Still Life with Rain" }
    local function away(on)
        local notes = S.lists.removedBooks()
        for i, uuid in ipairs(AWAY) do
            local path = S.library .. "/away-" .. i .. ".epub"
            notes[uuid] = on and { path = path, real = path, opened = 965 - i * 20, collections = {} } or nil
        end
    end
    local function open() S.manager.history:onShowHist() end
    open() -- the notes of the removed downloads are read with the first list
    S.close()
    S.each(function()
        away(true)
        history(MIXED)
        S.scene("recent", open)
        S.badges = { [AWAY[1]] = true, [AWAY[2]] = "36%" }
        S.scene("recent-downloads", open)
        S.badges = nil
        S.scene("recent-page2", function() open(); S.win():turn(1) end)
        S.scene("recent-filter", function() open(); S.tap("filter") end)
        S.scene("recent-filter-collection", function() open(); S.tap("filter"); S.row("Collection") end)
        S.scene("recent-filtered", function() open(); S.tap("filter"); S.row("Deleted") end)
        S.manager.history.filter = "all"; G_reader_settings:delSetting("history_filter")
        S.scene("recent-clear", function() open(); S.tap("filter"); S.row("Remove deleted files…") end)
        S.scene("recent-gone", function() open(); S.hold("The Drowned Almanac") end)
        S.scene("recent-held", function() open(); S.hold("Low Water") end)
        S.scene("recent-held-more", function() open(); S.hold("Low Water"); S.row("More actions") end)
        S.scene("recent-select", function()
            open()
            S.win():startSelection({ [books["Low Water"]] = true, [S.library .. "/The Drowned Almanac.epub"] = true })
        end)
        S.scene("recent-actions", function()
            open()
            S.win():startSelection({ [books["Low Water"]] = true, [books["Copper Winter"]] = true })
            S.tap("actions")
        end)
        S.scene("recent-actions-none", function() open(); S.win():startSelection(); S.tap("actions") end)
        S.scene("recent-search", function() open(); S.win():startSearch(); S.tick(); S.type("win") end)
        S.scene("recent-search-filtered", function()
            open(); S.tap("filter"); S.row("Reading"); S.win():startSearch(); S.tick(); S.type("s"); S.win():hideKeyboard()
        end)
        G_reader_settings:delSetting("history_filter")
        -- From an open book.
        local book = S.reader("Harbour of Glass")
        S.scene("book-recent", function() book.history:onShowHist() end)
        S.scene("book-recent-held", function() book.history:onShowHist(); S.hold("Harbour of Glass") end)
        S.scene("recent-undo", function()
            open(); S.hold("The Drowned Almanac"); S.row("Remove from Recently opened")
        end)
        away(false)
        history({ "Letters from the Tidal Observatory, with a Preface on Fog and Other Weather" })
        S.scene("recent-one", open)
        history({})
        S.scene("recent-none", open)
    end)
end)
