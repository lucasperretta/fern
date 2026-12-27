-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg patches/*.lua
-- covers: patches/kobo-menu-icons/ink/*.svg patches/kobo-menu-icons/muted/arrow.svg
-- covers: patches/storyteller-home/*.lua
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- tier: everyday
--[[
Select books as the person sees it: "N selected" in the Home footer and the checks on the covers, drawn by the real
Home, its Storyteller controller, sheets, footer and Home folder view (support/shelf.lua), and the books an action
gets. Read right after opening, after taps on another book and the same one, and after a page turn; from More
actions on the Home book sheet, from More in the Home footer, and from a book in the Home folder view.
Adding to a collection ends at stock's list of collections, a stand-in that chooses one.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local shelf = T.use("shelf")

-- Twenty books on Home, two pages of them, and four in the folder Sea on the second page.
local function scene()
    local L = shelf()
    local k, home, W = L.k, L.home, T.use("widgets")
    local Event, Geom = require("ui/event"), require("ui/geometry")

    -- What the status bar and the footer ask for.
    require("ui/bidi").mirroredUILayout = function() return false end
    W.TextWidget.use_xtext = true
    T.module("ui/widget/networksetting", {})
    T.module("apps/reader/modules/readermenu", W.class{})
    T.module("apps/reader/readerui", W.class{})
    function k.ui.manager.waitForVSync() end
    local powerd = k.device.powerd
    function powerd.getCapacity() return 99 end
    function powerd.isCharging() return false end
    function powerd.isCharged() return false end
    function powerd.invalidateCapacityCache() end

    home.addBooks(20, L.path)
    home.addBooks(4, L.path .. "/Sea")
    local show = home.show
    function home.show(...)
        T.patch("2-fern-library-folder")
        T.patch("2-material-library-icons")
        package.loaded.kobo_reader_chrome.StatusPopups.status = function(_, known)
            return not known and { wifi = "off", bluetooth = "off" } or nil
        end
        return show(...)
    end
    L.start()

    -- Where the last drawing put a selected book's check.
    local checks = {}
    local paint = W.IconWidget.paintTo
    function W.IconWidget:paintTo(bb, x, y)
        if self.icon == "lucide-fine/check" then checks[#checks + 1] = { x = x, y = y } end
        return paint(self, bb, x, y)
    end
    function L.manager() return home.manager.instance end
    function L.view()
        local folder = L.manager()._fern_folder
        return folder and T.upvalue(folder.turn, "state").view
    end
    local function covers() -- name and rectangle of the covers in front
        local found, view = {}, L.view()
        if view then
            for _, item in ipairs(view.items) do found[#found + 1] = { item.path, item._fern_bounds } end
        else
            for _, tile in ipairs(home.tiles()) do found[#found + 1] = { tile.entry.path, tile.dimen } end
        end
        return found
    end
    local function names(paths)
        for i, path in ipairs(paths) do paths[i] = path:sub(#L.path + 2):gsub("%.epub$", "") end
        table.sort(paths)
        return table.concat(paths, " ")
    end
    -- Draws what waits, nothing else: "1 selected: book02", the footer's text and the covers with a check.
    function L.seen()
        checks = {}
        home.paint()
        local marked = {}
        for _, cover in ipairs(covers()) do
            for _, at in ipairs(checks) do
                if cover[2]:contains(Geom:new{ x = at.x, y = at.y, w = 1, h = 1 }) then marked[#marked + 1] = cover[1] end
            end
        end
        local middle = home.chooser()._kobo_bottom_panel[1][2]
        return (middle[1] or middle).text .. ": " .. names(marked)
    end
    local function touch(ges, at)
        k.ui.manager:sendEvent(Event:new("Gesture", { ges = ges, time = 0,
            pos = Geom:new{ x = at.x + math.floor(at.w / 2), y = at.y + math.floor(at.h / 2), w = 0, h = 0 } }))
        k.ui.tick()
    end
    function L.touch(ges, name)
        for _, cover in ipairs(covers()) do
            if cover[1] == L.path .. "/" .. name or cover[1] == L.path .. "/" .. name .. ".epub" then return touch(ges, cover[2]) end
        end
        error(name .. " is not on the screen", 2)
    end
    function L.more()
        local function find(widget)
            if type(widget) ~= "table" then return end
            if widget.callback and widget.icon and widget.icon:match("[^/]+$") == "more" then return widget end
            for _, child in ipairs(widget) do
                local found = find(child)
                if found then return found end
            end
        end
        touch("tap", find(home.chooser()._kobo_bottom_panel).dimen)
    end
    function L.selectFrom(name)
        L.touch("hold", name)
        L.sheets.tap("More actions")
        L.sheets.tap("Select books")
    end
    -- Actions → Add to collection: the title of the sheet, and the books the collection gets.
    function L.collect()
        local got
        require("readcollection").addItemsMultiple = function(_, files)
            got = {}
            for file in pairs(files) do got[#got + 1] = file end
        end
        L.manager().collections.onShowCollList = function(_, _, choose) choose({ Favorites = true }) end
        L.manager():onShowPlusMenu()
        local title = L.sheets.top().title
        L.sheets.tap("Add to collection")
        return title .. ": " .. names(got)
    end
    return L
end

do -- From More actions on the Home book sheet.
    local L = scene()
    L.selectFrom("book02")
    eq(L.seen(), "1 selected: book02", "the footer counts the book the selection starts with")
    L.touch("tap", "book03")
    eq(L.seen(), "2 selected: book02 book03", "a tap on another book adds it")
    L.touch("tap", "book03")
    eq(L.seen(), "1 selected: book02", "another takes it back")
    L.home.chooser():onNextPage()
    eq(L.seen(), "1 selected: ", "the next page keeps the count")
    L.home.chooser():onPrevPage()
    eq(L.seen(), "1 selected: book02", "and the page before still has the check")
    eq(L.collect(), "1 book selected: book02", "an action gets that book")
    L.home.paint()
    check(not L.manager().selected_files, "and ends the selection")
    L.selectFrom("book02")
    L.home.paint()
    L.touch("tap", "book02")
    eq(L.seen(), "0 selected: ", "a tap on the first book takes it out")
end

do -- From More in the Home footer: no book yet.
    local L = scene()
    L.more()
    L.sheets.tap("Select books")
    eq(L.seen(), "0 selected: ", "nothing is selected")
    L.touch("tap", "book03")
    eq(L.seen(), "1 selected: book03", "a tap selects a book")
    L.touch("tap", "book04")
    L.home.chooser():onNextPage()
    eq(L.seen(), "2 selected: ", "the next page keeps the count")
    eq(L.collect(), "2 books selected: book03 book04", "an action gets both")
end

do -- From a book in the Home folder view.
    local L = scene()
    L.home.chooser():onNextPage()
    L.home.paint()
    L.touch("tap", "Sea")
    L.home.paint()
    L.selectFrom("Sea/book02")
    eq(L.seen(), "1 selected: Sea/book02", "the footer counts the book under the open folder")
    check(L.view(), "which stays open")
    L.touch("tap", "Sea/book03")
    eq(L.seen(), "2 selected: Sea/book02 Sea/book03", "a tap adds another")
    L.touch("tap", "Sea/book02")
    eq(L.seen(), "1 selected: Sea/book03", "a tap on the first takes it out")
    eq(L.collect(), "1 book selected: Sea/book03", "an action gets the one that is left")
end
T.finish()
