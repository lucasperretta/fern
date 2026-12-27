-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg icons/lucide-fine/*.svg
-- covers: patches/*.lua patches/storyteller-home/*.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- tier: everyday
-- From an open book to Home, and to Search on Home: the book closes once, then Home shows its first folder. A
-- close that fails leaves the next tap working. Home arrives with one paint and one full refresh.
-- Room for every compiled pixel loop: LuaJIT otherwise gives one up at times and paints ten times slower.
require("jit.opt").start("maxtrace=8000", "sizemcode=128", "maxmcode=65536", "maxside=4000", "tryside=64")
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local clock = 0 -- it moves with every look at it, so a task planned by a task waits for the next tick
local k = T.koreader({ ui = "stock", now = function() clock = clock + 1; return clock end })
local H = T.use("bars")
local home, manager = H.home, k.ui.manager
home.start()
-- The ribbons, over the cover grid's patch as on the Kobo. A block stands for each: its shape is ribbon.lua's subject.
T.patch("2-fern-home-progress").paint = function(bb, bounds, progress)
    if progress then bb:paintRect(bounds.x + 20, bounds.y, 60, 90, require("ffi/blitbuffer").Color8(progress.done and 200 or 90)) end
end
k.screen.waveform_color_reagl = false
require("datetime").secondsToHour = function() return "10:00" end -- a new minute refreshes the clock
H.start()
home.paint()
local chrome = H.chrome
check(chrome.StatusBar and chrome.StatusPopups and chrome.browser_footer, "the panel finds the status bar and its popups here")
eq(chrome.homePath(), "/library", "Home is the Home folder")
check(chrome.isHome({ path = "/library/" }) and not chrome.isHome({ path = "/library/Sea" }), "with or without a slash, and no folder in it")
check(chrome.hasHomeStatusBar(home.manager.instance) and not chrome.hasHomeStatusBar({}), "and says whether its status bar shows")

-- A book over Home, as stock's reader closes it.
local function book(close)
    local reader = T.use("widgets").class{ covers_fullscreen = true, closes = 0 }:new{ document = {} }
    function reader:onClose()
        self.closes = self.closes + 1
        if close then close(self) end
        self.document = nil
        manager:close(self)
    end
    manager:show(reader)
    return reader
end

do -- Home is still there, in another folder.
    home.show("/library/Sea")
    local reader = book()
    local before = false
    local close, marked = reader.onClose, nil
    function reader:onClose() marked = self.fern_going_home; close(self) end
    chrome.goHome(reader, false, function() before = reader.closes == 0 end)
    chrome.goHome(reader)
    eq(reader.closes, 0, "the tap is answered before the book closes")
    k.ui.tick()
    check(before and reader.closes == 1, "a second tap does not close it twice")
    eq(marked, true, "Audiobook Read-Along can tell this close from Exit")
    eq(home.chooser().path, "/library", "Home shows its own folder, not the last one")
    chrome.goHome(reader)
    k.ui.tick()
    eq(reader.closes, 1, "a book that is closed is left alone")
end

do -- Home is gone: a new one.
    manager:close(home.manager.instance)
    check(not home.manager.instance, "no Home")
    chrome.goHome(book())
    k.ui.tick()
    check(home.manager.instance and home.chooser().path == "/library" and manager:isWidgetShown(home.manager.instance), "one is opened")
    home.paint()
end

do -- Search from a book opens Home's field.
    local chooser = home.chooser()
    local Field = T.use("widgets").class{ dimen = require("ui/geometry"):new{ w = 1264, h = 117 } }
    local controller = { attachSearch = function(self) return self.search_open and Field or nil end,
        catalogStatus = function() return "ready" end, serverBooksVisible = function() return true end }
    local real = chooser._storyteller_home
    H.storyteller(controller)
    chrome.goHome(book(), true)
    k.ui.tick()
    check(not controller.search_open, "first Home shows")
    k.ui.tick()
    check(controller.search_open and chooser._library_search_overlay, "then the search field")
    controller.search_open = false
    chooser:updatePageInfo()

    -- Home closed again in between: nothing to search on.
    chrome.goHome(book(), true)
    k.ui.tick()
    chooser._storyteller_home = real
    manager:close(home.manager.instance)
    k.ui.tick()
    check(not controller.search_open, "a Home that is gone opens no field")
    home.manager:showFiles("/library")
end

do -- What fails does not lock the reader in the book.
    local fails = true
    local reader = book(function() if fails then error("close failed") end end)
    chrome.goHome(reader)
    local ok, err = pcall(k.ui.tick)
    check(not ok and tostring(err):find("close failed") and reader.closes == 1, "the error is not hidden")
    eq(reader.fern_going_home, nil, "a later close, such as Exit, does not pass for the way to Home")
    fails = false
    chrome.goHome(reader)
    k.ui.tick()
    check(reader.closes == 2 and not reader.document, "and the next tap closes the book")
    reader = book()
    ok, err = pcall(chrome.goHome, reader, false, function() error("menu failed") end)
    check(not ok and tostring(err):find("menu failed") and reader.closes == 0, "neither is one from closing the menu first")
    chrome.goHome(reader)
    k.ui.tick()
    eq(reader.closes, 1, "the next tap works too")
end
-- What reaches the screen on the way to Home, a frame at a time, and how often Home is painted.
local screen, updates, paints = k.screen, {}, 0
for _, mode in ipairs({ "UI", "Partial", "FlashUI", "Full", "Fast" }) do
    screen["refresh" .. mode .. "Imp"] = function(_, x, y, w, h, dither)
        updates[#updates + 1] = ("%s %d,%d %dx%d%s"):format(mode, x, y, w, h, dither and " dithered" or "")
    end
end
local paintWindow = home.manager.paintTo
function home.manager:paintTo(...) paints = paints + 1; return paintWindow(self, ...) end
local function picture()
    local size = screen.bb.stride * screen.bb:getHeight()
    local copy = require("ffi").new("uint8_t[?]", size)
    require("ffi").copy(copy, screen.bb.data, size)
    return copy
end
local function shows(copy) return require("ffi").C.memcmp(copy, screen.bb.data, require("ffi").sizeof(copy)) == 0 end
-- The updates of every frame until nothing is due.
local function frames()
    local list = {}
    for _ = 1, 6 do
        updates = {}
        k.ui.tick()
        manager:_repaint()
        if #updates > 0 then list[#list + 1] = table.concat(updates, "; ") end
    end
    return table.concat(list, " | ")
end
-- Stock's reader asks for a full refresh when it closes.
local function closeFull(self) self.document = nil; manager:close(self, "full") end

for _, sideways in ipairs({ false, true }) do
    for _, night in ipairs({ false, true }) do
        local what = (sideways and "sideways" or "upright") .. (night and ", Night mode" or ", Light mode")
        G_reader_settings:saveSetting("fm_rotation_mode", sideways and 1 or 0)
        if screen.night_mode ~= night then screen:toggleNightMode() end
        local size = sideways and "1680x1264" or "1264x1680"
        local full = "Full 0,0 " .. size .. " dithered"
        screen:setRotationMode(sideways and 1 or 0)
        -- From a tap, and from a task: then what Home plans while it opens comes after its first paint.
        local function arrives(way, leave)
            for _, start in ipairs({ "a tap", "a task" }) do
                local go = leave()
                frames()
                paints = 0
                if start == "a task" then manager:nextTick(go) else go() end
                local name = ("%s, %s, from %s"):format(what, way, start)
                eq(frames(), full, name .. ": one full refresh")
                eq(paints, 1, name .. ": one paint of Home")
                if start == "a task" and sideways == night then -- each orientation and each mode once
                    local shown = picture()
                    manager:setDirty("all", "ui")
                    manager:_repaint()
                    check(shows(shown), name .. ": nothing is missing from the picture")
                end
            end
        end
        local function noHome() if home.manager.instance then manager:close(home.manager.instance) end end
        arrives("the Home icon", function()
            noHome()
            local reader = book(closeFull)
            return function() chrome.goHome(reader) end
        end)
        arrives("KOReader's own way to the file browser", function()
            noHome()
            local reader = book(closeFull)
            return function() reader:onClose(); home.manager:showFiles("/library") end
        end)
        arrives("no book under it", function()
            noHome()
            return function() home.manager:showFiles("/library") end
        end)
        arrives("a Home that stayed open under the book", function()
            local reader = book(closeFull)
            return function() chrome.goHome(reader) end
        end)
        arrives("a folder that stayed open under the book", function()
            home.show("/library/Sea")
            local reader = book(closeFull)
            return function() chrome.goHome(reader) end
        end)
    end
end

do -- What changes once Home is on screen gets an update of its own: no second full refresh covers for it.
    G_reader_settings:saveSetting("fm_rotation_mode", 0)
    screen:setRotationMode(0)
    if screen.night_mode then screen:toggleNightMode() end
    local full = "Full 0,0 1264x1680 dithered"
    local status = "ready"
    local shelf = { attachSearch = function() end, dispose = function() end, useCurrentAccount = function() end,
        items = function(_, items) return items end, refresh = function() end, visible = function() return true end,
        serverBooksVisible = function() return true end, catalogStatus = function() return status end }
    -- Leaves a book, lets `change` happen right after Home's first paint, and returns the updates that follow.
    local function after(what, change, later, built)
        if home.manager.instance then manager:close(home.manager.instance) end
        local reader = book(closeFull)
        frames()
        manager:nextTick(function()
            reader:onClose()
            home.manager:showFiles("/library")
            H.storyteller(shelf)
            if built then built() end
            manager:nextTick(change or function() end)
        end)
        k.ui.tick()
        updates = {}
        manager:_repaint()
        eq(table.concat(updates, "; "), full, what .. ": Home arrives with one full refresh")
        if later then clock = clock + 2 * 1000000 end
        local list = frames()
        local shown = picture()
        manager:setDirty("all", "ui")
        manager:_repaint()
        check(shows(shown), what .. ": the picture is the one a new paint gives")
        return list
    end
    local function region(d) return ("%d,%d %dx%d"):format(d.x, d.y, d.w, d.h) end
    local BookList = require("ui/widget/booklist")
    for _, tile in ipairs(home.tiles()) do BookList.setBookInfoCacheProperty(tile.entry.path, "been_opened", false) end
    eq(after("nothing changes"), "", "nothing changes: nothing follows")

    local list = after("the Sync badge", function() status = "error"; shelf.catalog_changed() end)
    eq(list, "UI " .. region(H.buttons()["refresh-cw"].dimen) .. " dithered", "the Sync badge refreshes its button")
    status = "ready"

    H.radios.wifi = "off"
    list = after("the Wi-Fi mark", function() H.radios.wifi = "connected"; H.status():radioChanged() end)
    check(list:find("^UI %d+,0 %d+x%d+ dithered$") and not list:find("1264"), "a mark of the status bar refreshes its place: " .. list)
    H.radios.wifi = "off"

    local path = home.tiles()[2].entry.path
    list = after("a ribbon", nil, nil, function() BookList.book_info_cache[path] = nil end)
    check(list:find("^UI %d+,%d+ %d+x%d+ dithered$") and not list:find("1264"), "a ribbon read after the paint refreshes its tile: " .. list)

    home.covers[path] = false
    list = after("a late cover", function() home.covers[path] = nil end, true)
    check(list:find("^UI %d+,%d+ %d+x%d+ dithered$") and not list:find("1264"), "a cover that comes later refreshes its tile: " .. list)

    list = after("a new book", function() home.files["/library/another.epub"] = "file"; home.chooser():refreshPath() end)
    eq(list, full, "a change of the books keeps its full refresh")

    -- Home is left for a folder before it was ever on screen: the full refresh was Home's.
    manager:close(home.manager.instance)
    frames()
    home.manager:showFiles("/library")
    home.chooser():changeToPath("/library/Sea")
    eq(frames(), "UI 0,0 1264x1680 dithered", "a folder opened before Home's first paint: no full refresh")
    home.show("/library")
    frames()

    -- Search from a book: its field comes a moment after Home, over the status bar.
    local Field = T.use("widgets").class{ dimen = require("ui/geometry"):new{ w = 1264, h = 117 } }
    function Field.paintTo(_, bb, x, y) bb:paintRect(x + 30, y + 30, 400, 40, require("ffi/blitbuffer").COLOR_BLACK) end
    function shelf:attachSearch() return self.search_open and Field or nil end
    manager:close(home.manager.instance)
    local reader, showFiles = book(closeFull), home.manager.showFiles
    frames()
    function home.manager.showFiles(...) showFiles(...); H.storyteller(shelf) end
    chrome.goHome(reader, true)
    list, home.manager.showFiles = frames(), showFiles
    eq(list, full .. " | UI " .. region(home.chooser()._library_search_overlay.dimen) .. " dithered",
        "Search from a book: one full refresh of Home, then the field's own")
end
T.eq(table.concat(H.missing_icons, " "), "", "every icon it asked for ships with Fern")
T.finish()
