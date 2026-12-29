-- run-host:
-- covers: patches/FernHills.lua
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: patches/2-clean-library-grid.lua patches/2-fern-library-folder.lua patches/2-kobo-home-sheets.lua
-- covers: patches/FernCurrentBook.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernScrollBar.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/storyteller-home/StorytellerBookActions.lua patches/storyteller-home/StorytellerHome.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
-- The books of an open Home folder view change: renamed, deleted, or read anew behind it. The sheet follows with
-- one refresh of its own, also when it gets smaller, and Home flashes only once the folder closes. One background
-- job at a time reads covers: the folder waits for the job that runs, and Home's request waits for the folder's.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", settings = { show_parent_folder = false, library_hardcover = false } })
local home = T.use("grid")
-- Home with Storyteller, which brings the full refresh that Home gets when a window over it closes.
for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
T.module("apps/reader/readerui", T.use("widgets").class{})
home.link("patches")
local F = T.use("folder")
local Geom, manager, books = require("ui/geometry"), k.ui.manager, require("bookinfomanager")
local chooser, instance = home.chooser(), home.manager.instance
local SCREEN, ON_HOME = Geom:new{ x = 0, y = 0, w = 1264, h = 1680 }, "/library/book03.epub"
local function path(name) return F.SEA .. "/" .. name .. ".epub" end
local function at(area) return area and ("%d %d %d %d"):format(area.x, area.y, area.w, area.h) or "none" end

local function rename(from, to) -- the database knows books by their path, so it has no cover for the new name yet
    home.files[path(from)], home.files[path(to)], home.covers[path(to)] = nil, "file", false
end
local function known(name) home.covers[path(name)], F.unfinished[path(name)] = nil, nil end -- its cover was read
local function shows(name)
    local cached = F.view().cache[path(name)]
    return F.item(path(name)) ~= nil and cached ~= nil and cached.bb ~= nil and not cached.none
end
local function draw() F.sent = {}; F.asked(); home.paint() end
local function second() F.sent = {}; F.asked(); k.ui.advance(1); home.paint() end
-- Stock reads the list again after a change, and Home asks for its own refreshes. `during` comes in the same frame.
local function change(during)
    F.sent = {}
    F.asked()
    chooser:refreshPath()
    if during then during() end
    home.paint()
end
local function one(mode, area, what)
    eq(#F.sent, 1, what .. ": one refresh")
    local sent = F.sent[1]
    eq(sent.mode .. (sent.dither and ", dithered" or ""), mode .. ", dithered", what .. ": its kind")
    eq(at(sent), at(area), what .. ": its area, to the pixel")
end
local function tileAlone(name, what)
    one("UI", F.view():screenTile(select(2, F.item(path(name)))), what)
    check(shows(name), what .. ": it is there")
end
local function begin() F.jobs, F.stopped = {}, 0 end
local function ended() F.extracting = nil; second() end

local paints, paintTo = 0, instance.paintTo
function instance.paintTo(...) paints = paints + 1; return paintTo(...) end
home.covers[F.LATE] = nil
F.open()
home.paint()
local bounds = F.panel():bounds()
eq(#F.jobs, 0, "with every cover known, no job starts")

do -- A book renamed, and its cover.
    paints = 0
    rename("Atides", "Atlas")
    change()
    check(not F.item(path("Atides")) and F.item(path("Atlas")).text == "Atlas", "a renamed book has its new name")
    eq(paints, 1, "Home's new list is painted behind the folder, once")
    one("Full", bounds, "a book renamed")
    eq(table.concat(F.jobs, ", "), "Atlas", "its cover is read again, and no other")
    known("Atlas")
    ended()
    tileAlone("Atlas", "the cover of a renamed book")
end

do -- Home reads covers of its own first, and the folder changes twice meanwhile.
    begin()
    home.covers[ON_HOME] = false
    rename("Atlas", "Alder")
    rename("book04", "Basalt")
    chooser:refreshPath()
    home.covers[ON_HOME] = nil
    rename("Alder", "Aster")
    change()
    second()
    eq(table.concat(F.jobs, ", ") .. " / " .. F.stopped, "book03 / 0", "Home's job runs undisturbed")
    known("Basalt")
    second()
    tileAlone("Basalt", "a cover that comes in while the folder waits")
    ended()
    eq(table.concat(F.jobs, ", "), "book03, Aster", "then one job for the folder, with what is still missing")
    known("Aster")
    ended()
    check(shows("Aster"), "and its cover shows")
end

do -- One book after the other is renamed while the job for the first still runs.
    begin()
    rename("book05", "book05b")
    change()
    eq(table.concat(F.jobs, ", "), "book05b", "the first renamed book is asked for")
    F.unfinished[path("book05b")] = true
    home.covers[ON_HOME] = false
    for _, name in ipairs({ "book06", "book07", "book08" }) do
        rename(name, name .. "b")
        change()
        second()
    end
    change() -- the list read again, the folder as it was
    second()
    eq(table.concat(F.jobs, ", ") .. " / " .. F.stopped, "book05b / 0", "its job goes on, although Home wants covers too")
    check(not shows("book05b"), "a book the job has only begun has no cover yet")
    known("book05b")
    second()
    check(shows("book05b"), "its cover shows when it is in")
    ended()
    eq(table.concat(F.jobs, ", "), "book05b, book06b book07b book08b", "then one job for the books renamed meanwhile")
    known("book06b"); known("book07b"); known("book08b")
    ended()
    check(shows("book06b") and shows("book07b") and shows("book08b"), "and their covers show")
    eq(table.concat(F.jobs, ", ") .. " / " .. F.stopped, "book05b, book06b book07b book08b, book03 / 0", "Home's request follows, and nothing was stopped")
    local looks = 0
    for _, task in ipairs(manager._task_queue) do if task.action == chooser.items_update_action then looks = looks + 1 end end
    eq(looks, 1, "Home looks for its covers again, once")
    home.covers[ON_HOME] = nil
    ended()
end

do -- A cover that is there by the time the folder would ask.
    begin()
    rename("book05b", "book05c")
    chooser:refreshPath()
    known("book05c")
    draw()
    check(#F.jobs == 0 and shows("book05c"), "a cover that is in already is not read again")
end

for _, other in ipairs({ false, true }) do -- Only Home waits, also when the folder itself needs no cover.
    begin()
    F.extracting, home.covers[ON_HOME] = { "a running job" }, false
    change()
    second()
    eq(#F.jobs, 0, "Home's request waits for the running job")
    if other then
        books:extractInBackground({ { filepath = "/pictures/cover.png", cover_specs = {} } })
        eq(table.concat(F.jobs, ", "), "cover", "the request of another list goes out at once")
    end
    ended()
    eq(table.concat(F.jobs, ", "), other and "cover, book03" or "book03", "and Home's follows when the job is done")
    home.covers[ON_HOME] = nil
    ended()
end

do -- The list read again, with the folder as it was.
    local view = F.view()
    home.files["/library/book99.epub"] = "file"
    change()
    check(F.view() == view and #F.asked() == 0, "a new book on Home does not build the folder again")
    change()
    check(F.view() == view and #F.asked() == 0, "nor does a list that is the same")
    one("Full", SCREEN, "Home keeps the refresh it asked for")
end

do -- A page without covers.
    F.press("RPgBack")
    home.paint()
    F.ignored[path("book22")], F.ignored[path("book22b")] = "Y", "Y"
    rename("book22", "book22b")
    known("book22b")
    change()
    check(F.view().page == 3 and F.item(path("book22b")), "the folder stays on its page")
    one("Full", bounds, "a book renamed on a page with a Hills cover")
    F.press("RPgFwd")
    home.paint()
end

do -- From the dialog for the name: it and the keyboard close in the same frame.
    rename("Aster", "Avon")
    known("Avon")
    manager:setDirty(nil, function() return "flashui", Geom:new{ x = 0, y = 1100, w = 1264, h = 580 } end)
    manager:setDirty(nil, function() return "ui", Geom:new{ x = 200, y = 400, w = 864, h = 300 } end)
    change()
    one("Full", { x = 0, y = bounds.y, w = 1264, h = 1680 - bounds.y }, "a book renamed in its dialog")
end

do -- Books deleted.
    home.files[path("book22b")] = nil
    change()
    check(#F.view().items == 24 and F.view().pages == 2, "a deleted book leaves the folder")
    eq(at(F.panel():bounds()), at(bounds), "which keeps its size while it has more than one page")
    one("Full", bounds, "a book deleted")

    for file in pairs(home.files) do if file:match("^/library/Sea/book%d%d%w?%.epub$") then home.files[file] = nil end end
    for file in pairs(home.files) do if file:match("^/library/Sea/Basalt") then home.files[file] = nil end end
    paints = 0
    manager:setDirty(nil, "ui", Geom:new{ x = 100, y = 300, w = 1064, h = 900 }) -- the book's sheet has just closed
    change(function() manager:setDirty(nil, "ui", Geom:new{ x = 300, y = 600, w = 664, h = 400 }) end) -- the question too
    local small = F.panel():bounds()
    check(#F.view().items == 3 and F.view().pages == 1, "with one page left there is no pager")
    check(small.h < bounds.h and bounds:contains(small), "and the sheet is smaller")
    eq(paints, 1, "Home is painted once, where the sheet no longer is")
    one("Full", bounds, "a sheet that gets smaller refreshes the place it had, so Home shows again around it")
    -- Whatever of the old sheet were left would be gone after everything is drawn again.
    local screen = k.screen.bb
    local size = tonumber(screen.stride) * screen.h
    local left = require("ffi").string(screen.data, size)
    screen:fill(require("ffi/blitbuffer").COLOR_BLACK)
    manager:setDirty("all", "ui")
    home.paint()
    check(left == require("ffi").string(screen.data, size), "nothing of the old sheet is left")
end

do -- Closed while its job is due.
    begin()
    rename("Avon", "Azure")
    chooser:refreshPath()
    manager:_repaint()
    F.panel():close()
    draw()
    one("Full", SCREEN, "Home, as the folder closes")
    second()
    second()
    eq(#F.jobs, 0, "a closed folder reads no covers")
    change()
    one("Full", SCREEN, "a change on Home after that")
    known("Azure")
end

do -- Closed while Home's request waits.
    F.open()
    home.paint()
    begin()
    F.extracting, home.covers[ON_HOME] = { "a running job" }, false
    rename("Azure", "Amber")
    change()
    second()
    eq(#F.jobs, 0, "Home's request waits")
    F.panel():close()
    k.ui.tick()
    eq(table.concat(F.jobs, ", "), "book03", "and goes out as the folder closes")
    known("Amber")
end

do -- A book opened from the folder: Home closes with it.
    F.extracting = nil
    second()
    F.open()
    home.paint()
    begin()
    F.extracting, home.covers[ON_HOME] = { "a running job" }, false
    change()
    second()
    F.panel():close()
    manager:close(instance)
    second()
    second()
    eq(#F.jobs, 0, "a Home that closed asks for nothing")
end
T.finish()
