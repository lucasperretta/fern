-- run-host:
-- covers: assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-wood.jpg
-- covers: patches/2-clean-library-grid.lua patches/2-kobo-home-sheets.lua patches/FernCurrentBook.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernScrollBar.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-menu-icons/ink/book.svg
-- covers: patches/kobo-menu-icons/ink/cloud.svg patches/kobo-menu-icons/ink/download.svg
-- covers: patches/kobo-menu-icons/ink/ellipsis.svg patches/kobo-menu-icons/ink/list-checks.svg
-- covers: patches/kobo-menu-icons/ink/list.svg patches/kobo-menu-icons/ink/plus.svg
-- covers: patches/kobo-menu-icons/ink/x.svg patches/kobo-menu-icons/muted/arrow.svg
-- covers: patches/storyteller-home/StorytellerBookActions.lua patches/storyteller-home/StorytellerHome.lua
-- covers: patches/storyteller-home/StorytellerHomeModel.lua
-- covers: patches/storyteller-home/StorytellerHomeSearch.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua patches/kobo-menu-icons/ink/book-check.svg
-- covers: patches/kobo-menu-icons/ink/back.svg patches/kobo-menu-icons/ink/folder.svg
-- covers: patches/kobo-menu-icons/ink/grid.svg
-- covers: assets/home-backgrounds/shelf-mono-ledge.png
-- covers: patches/FernRoundedCorners.lua
-- covers: patches/FernHills.lua
-- covers: patches/FernHomeColors.lua
-- tier: everyday
--[[
Storyteller on Home as a whole: the cover grid sets it up, the catalog arrives, a tap downloads a book and the
next one opens it, windows that close over Home leave no trace, and nothing keeps running after Exit. The parts
have tests of their own.
  - Real: the cover grid's patch and what it loads (Storyteller's controller, catalog model, Search, tiles, the
    actions of the Home book sheet and the transport), Fern's sheets, stock's FileManager, file chooser, Cover
    browser and UI manager, stock's JSON and sidecars, and the files Home writes: the catalog, the downloads, the
    queue and the books, in a temporary folder.
  - Stand-ins: the list of the library's files and Cover browser's database (in memory), images, icons and text
    (sizes only), the network manager, the server behind the socket, TLS and HTTP modules, the workers (they run
    inside the test, at once), the ZIP reader, the clock, and stock's function that opens a file. That one only
    keeps the path, so opening a book ends there: no reader starts.
]]
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local shelf = T.use("shelf")
local function exists(path) local file = io.open(path, "rb"); if file then file:close() end; return file ~= nil end

local function request(L, index, resource, token)
    local sent = L.server.requests[index]
    eq(sent and sent.path, "/base/api/v2/" .. resource, "request " .. index .. " asks for " .. resource)
    eq(sent and sent.headers.authorization, "Bearer " .. token, resource .. " uses the current sign-in")
end

do -- From the catalog to an open book.
    local L = shelf()
    L.write(L.path .. "/Tidewater.epub", "another book")
    L.write(L.path .. "/Undertow.pdf", "a third one")
    L.start()
    local home = L.home
    check(L.controller() and home.tiles()[1].menu == home.chooser(), "Storyteller is set up on Home")
    eq(L.titles(), "book01.epub | book02.epub | book03.epub | Tidewater.epub | Undertow.pdf | Tidewater | Undertow", "the catalog's books are beside the local ones")
    eq(#L.server.requests, 2, "the catalog first, then one account check")
    request(L, 1, "books", "mock-auth")
    request(L, 2, "user", "mock-auth")

    L.tap("Tidewater")
    eq(L.downloads(), 1, "the download starts on the tap")
    L.run()
    eq(#L.server.requests, 3, "the download needs no further account check")
    local downloaded = L.path .. "/Tidewater (11111111-1).epub"
    eq(L.read(downloaded), L.server.EPUB, "it is saved in the Home folder")
    eq(L.read(L.path .. "/Tidewater.epub"), "another book", "next to another book with the same name, which stays as it was")
    local settings = require("docsettings"):open(downloaded)
    check(settings:readSetting("storyteller_book_uuid") == L.books[1][1] and settings:isTrue("storyteller_first_open"), "it is linked to its Storyteller book")
    eq(L.titles(), "book01.epub | book02.epub | book03.epub | Tidewater (11111111-1).epub | Tidewater.epub | Undertow.pdf | Undertow", "Home shows the file in the catalog book's place")
    eq(#L.opened, 0, "and opens nothing by itself")
    L.tap("Tidewater (11111111-1).epub")
    check(#L.opened == 1 and L.opened[1] == downloaded and L.downloads() == 1, "the next tap opens it")

    L.tap("book01.epub")
    check(#L.opened == 2 and L.opened[2] == L.path .. "/book01.epub", "a local book opens on the first tap")

    L.hold("Undertow")
    L.sheets.tap("Download book")
    L.run()
    L.sheets.tap("Open book")
    check(#L.opened == 3 and L.opened[3] == L.path .. "/Undertow.epub", "a book downloaded from its Home book sheet opens from the same sheet")
end

do -- The file of a book goes while its Home book sheet is open. The heading names Storyteller only for a book the
   -- catalog has at that moment, and the catalog is asked only once the file is gone.
    local NAMED, ALONE = "Ada Example · Storyteller", "Ada Example"
    local function scene(name, options)
        local L = shelf{ size = options.copy and 1000 or nil } -- what the library's list gives as the file's size
        local file = L.path .. "/Tidewater.epub"
        local manager = require("bookinfomanager")
        local getBookInfo = manager.getBookInfo
        function manager:getBookInfo(...)
            local info = getBookInfo(self, ...)
            if info then info.authors = "Ada Example" end
            return info
        end
        if options.copy then L.write(file, L.server.EPUB) end -- its title, author and size are the catalog book's
        L.start()
        if not options.copy then
            L.tap("Tidewater")
            L.run()
        end
        eq(L.downloads(), options.copy and 0 or 1, name .. ": where the file is from")
        eq(L.home.tile(file).entry.storyteller_uuid, L.books[1][1], name .. ": Home knows the Storyteller book")
        local function lose()
            table.remove(L.books, 1)
            L.controller():refresh(true)
            L.run()
        end
        if options.before then lose() end
        local home, asked = L.controller(), 0
        local resolveBook = home.resolveBook
        home.resolveBook = function(...) asked = asked + 1; return resolveBook(...) end
        L.hold("Tidewater.epub")
        local sheet = L.sheets.top()
        eq(sheet.header_detail, ALONE, name .. ": on the Kobo, the author alone")
        L.sheets.tap("More actions")
        L.sheets.back()
        sheet:refresh()
        eq(asked, 0, name .. ": nothing is asked while the file is there")
        if options.during then lose() end
        if options.sign_out then L.k.settings.storyteller_sync = nil end
        check(L.sheets.top() == sheet and sheet.header_detail == ALONE, name .. ": the sheet is still open")
        os.remove(file)
        L.home.files[file] = nil
        asked = 0
        L.sheets.tap("Open book")
        eq(sheet.header_detail, options.detail, name .. ": once its file is gone")
        check(#L.opened == 0 and L.sheets.labels() == "", name .. ": the sheet has no action left")
        eq(asked, 1, name .. ": asked once")
    end
    scene("a download", { detail = NAMED })
    scene("a download the catalog has lost", { before = true, detail = ALONE })
    scene("a download the catalog loses meanwhile", { during = true, detail = ALONE })
    scene("a download, signed out meanwhile", { sign_out = true, detail = ALONE })
    scene("a copy matched by title and size", { copy = true, detail = NAMED })
    scene("a copy the catalog loses meanwhile", { copy = true, during = true, detail = ALONE })
end

do -- A server reached without encryption gets nothing.
    local L = shelf{ server_url = "http://storyteller.example/base/" }
    L.start()
    check(#L.server.logged > 0, "the log says why")
    check(L.controller() and #L.server.requests == 0 and L.server.opened == 0, "no request goes to an http address")
    eq(L.titles(), "book01.epub | book02.epub | book03.epub", "the local books show")
end

do -- Each new sign-in gets one account check, even for the same reader.
    local L = shelf()
    local settings = L.k.settings.storyteller_sync
    L.k.settings.storyteller_sync = nil
    L.start()
    check(L.server.opened == 0 and L.titles() == "book01.epub | book02.epub | book03.epub", "signed out, nothing is asked and the local books show")
    L.controller():refresh(true)
    L.run()
    eq(#L.server.requests, 0, "a refresh while signed out asks for nothing")

    L.k.settings.storyteller_sync = settings
    for _, token in ipairs({ "mock-auth", "renewed-auth" }) do
        settings.auth_token = token
        local before = #L.server.requests
        L.controller():refresh(true)
        eq(#L.server.requests, before + 1, "the catalog starts immediately after sign-in")
        request(L, before + 1, "books", token)
        L.run()
        eq(#L.server.requests, before + 2, "one account check follows the catalog")
        request(L, before + 2, "user", token)
        L.controller():refresh(true)
        L.run()
        eq(#L.server.requests, before + 3, "the next refresh asks only for the catalog")
        request(L, before + 3, "books", token)
    end
end

do -- Windows over Home.
    local L = shelf()
    L.start()
    local k, manager = L.k, L.k.ui.manager
    local function full(from)
        local count = 0
        for i = from + 1, #k.screen_refreshes do if k.screen_refreshes[i].mode == "Full" then count = count + 1 end end
        return count
    end
    L.hold("book02.epub")
    local sheet = L.sheets.top()
    check(sheet.kobo_sheet and sheet ~= L.home.manager.instance, "a hold opens the Home book sheet")
    L.home.paint()
    local before = #k.screen_refreshes
    sheet:close()
    L.home.paint()
    eq(full(before), 1, "a window that closes over the covers ends in one full refresh")
    before = #k.screen_refreshes
    L.home.paint()
    eq(#k.screen_refreshes, before, "and then nothing more")

    local Window = T.use("widgets").class{ paintTo = function() end }
    local function window(more)
        local widget = Window:new{ dimen = require("ui/geometry"):new{ x = 0, y = 800, w = 1264, h = 400 } }
        for name, value in pairs(more or {}) do widget[name] = value end
        manager:show(widget)
        L.home.paint()
        return widget
    end
    local first, second = window(), window()
    before = #k.screen_refreshes
    manager:close(second)
    L.home.paint()
    eq(full(before), 0, "with another window still open Home waits")
    manager:close(first)
    L.home.paint()
    eq(full(before), 1, "until the last one closes")
    local timed = window{ timeout = 3 }
    before = #k.screen_refreshes
    manager:close(timed)
    L.home.paint()
    eq(full(before), 0, "a notice that goes away by itself does not flash the screen")
    local bar = window{ dimen = require("ui/geometry"):new{ x = 0, y = 0, w = 1264, h = 20 } }
    before = #k.screen_refreshes
    manager:close(bar)
    L.home.paint()
    eq(full(before), 0, "nor does one that was over the status bar only")
end

do -- Exit while a book downloads and another waits.
    local L = shelf()
    -- Let the catalog arrive, then keep the account check running through both taps.
    L.server.queue = { function(request)
        L.hold_workers = true
        return L.server.answer(request)
    end }
    L.start()
    local state, account = L.controller().state, L.workers[2]
    check(#L.workers == 2 and state.identity_job and state.identity_job.pid == account.pid
        and account.running, "the account check is still running")
    L.tap("Tidewater")
    local worker, download = L.workers[3], state["download:" .. L.books[1][1]]
    check(worker and download and download.pid == worker.pid and worker.running, "the download starts without waiting for the account check")
    L.tap("Undertow")
    L.run()
    check(#L.workers == 3 and worker.running and not worker.killed and account.running,
        "one worker downloads and the second book waits while the account check continues")
    L.k.ui.manager:quit()
    check(worker and worker.killed and not worker.running, "Exit stops the download")
    check(account and account.killed and not account.running, "Exit stops the account check")
    local left = #L.workers
    L.k.ui.advance(120)
    eq(#L.workers, left, "and nothing starts afterwards")
    check(not exists(L.path .. "/Tidewater.epub"), "no half of a book is on Home")
end

do -- Selecting books.
    local L = shelf()
    L.start()
    local manager = L.home.manager.instance
    manager:onToggleSelectMode()
    L.home.paint()
    L.tap("Tidewater")
    check(not next(manager.selected_files) and L.downloads() == 0, "a book that is not on the Kobo can't be selected, and is not downloaded")
    L.tap("book01.epub")
    check(manager.selected_files[L.path .. "/book01.epub"] and #L.opened == 0, "a tap on a local book selects it")
    -- The check is drawn last, in the corner of the cover.
    local tile = L.home.tile(L.path .. "/book01.epub")
    local checks = 0
    local Icon = T.use("widgets").IconWidget
    local paint = Icon.paintTo
    function Icon:paintTo(bb, x, y)
        if self.icon == "lucide-fine/check" then
            checks = checks + 1
            check(x > tile.dimen.x + tile.dimen.w / 2 and x < tile.dimen.x + tile.dimen.w and y > tile.dimen.y + tile.dimen.h / 2, "in the lower right corner of its cover")
        end
        return paint(self, bb, x, y)
    end
    L.k.ui.manager:setDirty(manager, "ui")
    L.home.paint()
    eq(checks, 1, "the selected book has a check, the others none")
    Icon.paintTo = paint
    L.home.chooser():selectAllFilesInFolder(true)
    local count = 0
    for path in pairs(manager.selected_files) do count = count + 1; check(path:find("/book0%d%.epub$"), "Select all takes local books: " .. path) end
    eq(count, 3, "all of them")
end

do -- Search and rotation.
    local L = shelf()
    L.start()
    L.controller().query = "tide" -- what the search field sets; the field itself is in search.lua
    L.controller():rebuild(true)
    L.home.paint()
    eq(L.titles(), "Tidewater", "Search shows what matches")
    local before = L.controller()
    L.home.rotate(true)
    L.home.paint()
    check(L.controller() ~= before and L.controller().query == "tide" and L.titles() == "Tidewater", "a rotation keeps the search")
end
T.finish()
