-- run-host:
-- covers: patches/FernHills.lua
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: patches/2-clean-library-grid.lua patches/2-fern-library-folder.lua patches/2-kobo-home-sheets.lua
-- covers: patches/FernCurrentBook.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernScrollBar.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/storyteller-home/StorytellerHomeTile.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- What a touch in the Home folder view does: swipes and both halves of the pager turn its pages, round the ends
-- too, a tap opens or selects a book, a hold asks for its sheet, and a folder inside opens as the file browser.
-- Every touch goes through stock's window manager. Changes to the folder's books are in folder-view-changes.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader({ ui = "stock", settings = { show_parent_folder = false, library_hardcover = false } })
local home, F = T.use("grid"), T.use("folder")
local Geom, chooser, PIECES = require("ui/geometry"), home.chooser(), F.SEA .. "/Short pieces"
local function at(area) return area and ("%d %d %d %d"):format(area.x, area.y, area.w, area.h) or "none" end
F.open()
home.paint()

-- One gesture, and what stopped it. True when nothing did.
local function touch(what, ...)
    local ok, err = xpcall(F.gesture, debug.traceback, ...)
    T.check(ok, what .. " runs without an error: " .. tostring(err):match("[^\n]*"))
    return ok
end

do -- Turning pages.
    local grid, bounds = F.view(), F.panel():bounds()
    local middle = Geom:new{ x = bounds.x, y = bounds.y + 300, w = bounds.w, h = 100 }
    local half = math.floor(grid.width / 2)
    local left = Geom:new{ x = grid.dimen.x, y = grid.dimen.y + grid.height - grid.pager_h, w = half, h = grid.pager_h }
    local right = Geom:new{ x = left.x + half, y = left.y, w = half, h = left.h }
    T.eq(grid.pages, 3, "the folder has three pages")
    for _, turn in ipairs({ { "a swipe to the left", { 2, 3, 1 }, "swipe", middle, "west" },
            { "a swipe to the right", { 3, 2, 1 }, "swipe", middle, "east" },
            { "a swipe up", { 2, 3, 1 }, "swipe", middle, "north" }, { "a swipe down", { 3, 2, 1 }, "swipe", middle, "south" },
            { "a tap on the pager's right half", { 2, 3, 1 }, "tap", right },
            { "a tap on the pager's left half", { 3, 2, 1 }, "tap", left } }) do
        for _, page in ipairs(turn[2]) do
            local ok = touch(turn[1], turn[3], turn[4], turn[5])
            home.paint()
            T.eq(ok and grid.page, page, turn[1] .. " turns to page " .. page)
        end
    end
end

do -- Selecting books.
    local instance = home.manager.instance
    instance.selected_files = {}
    home.paint()
    F.asked()
    touch("a tap while selecting", "tap", F.item(F.TIDES)._fern_bounds)
    T.check(F.panel() and instance.selected_files[F.TIDES], "a tap while selecting selects the book and keeps the folder open")
    local asked, bounds = F.asked(), F.item(F.TIDES)._fern_bounds
    T.check(#asked == 1 and asked[1].mode == "ui", "its check is one refresh")
    T.eq(at(asked[1]), at(bounds), "of the cover alone")
    F.draw()
    local dithered
    for _, region in ipairs(F.sent) do dithered = dithered or region.dither and region:contains(bounds) end
    T.check(dithered, "dithered as the cover is")
    touch("another tap", "tap", F.item(F.TIDES)._fern_bounds)
    T.check(F.panel() and not instance.selected_files[F.TIDES], "another tap takes it back")
    instance.selected_files = nil
end

do -- A book.
    local held, opened
    local onMenuHold, util = chooser.onMenuHold, require("apps/filemanager/filemanagerutil")
    chooser.onMenuHold = function(_, item) held = item.path; return true end
    touch("a hold", "hold", F.item(F.TIDES)._fern_bounds)
    T.check(held == F.TIDES and F.panel(), "a hold asks for that book's sheet, over the folder")
    chooser.onMenuHold = onMenuHold
    util.openFile = function(_, path) opened = path end
    touch("a tap", "tap", F.item(F.TIDES)._fern_bounds)
    T.check(opened == F.TIDES and not F.panel(), "a tap opens the book and closes the folder")
end

do -- A folder inside it.
    home.paint()
    F.open()
    home.paint()
    touch("a tap on a folder", "tap", F.item(PIECES)._fern_bounds)
    T.check(not F.panel() and chooser.path == PIECES, "a folder inside it opens as the file browser")
end
T.finish()
