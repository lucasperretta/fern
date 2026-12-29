-- run-host:
-- covers: patches/FernHills.lua
-- covers: patches/2-book-opening-hourglass.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-popup-icons/opening-clock.svg
-- tier: everyday
-- Opening a book: the book card takes the place of stock's notice and only that, is drawn once before the reader
-- starts, shows the saved reading progress, and never waits long for a cover.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local start = T.use("opening")
local BOOK = "/books/Tidewater Lanterns.epub"
-- Does the card itself ask for a dithered refresh? Stock also takes the hint of any window it draws.
local function asksForDithering(O, card)
    for _, request in ipairs(O.UI.refreshes) do
        if request.widget == card and type(request.mode) == "function" then return (select(3, request.mode())) end
    end
    return "no request"
end

do -- One refresh, and the reader.
    local O = start()
    local card = O.open(BOOK)
    local region = O.k.screen_refreshes[1]
    check(#O.k.screen_refreshes == 1 and region.mode == "UI" and O.repaints == 1, "the card is drawn once, with one ui refresh")
    check(region.x == 152 and region.y == 697 and region.w == 960 and region.h == 286 + 5, "of the card and its shadow")
    eq(asksForDithering(O, card), true, "it asks for a dithered refresh, since it has a cover")
    check(region.dither, "and the screen gets one")
    eq(#O.opened, 0, "the reader has not started")
    local freed = O.freed
    O.UI.tick()
    check(#O.UI.windows() == 0 and O.opened[1] == BOOK, "the card closes and the reader opens the book")
    check(O.freed > freed and not card.clock, "what it held is freed")
    local last = O.UI.refreshes[#O.UI.refreshes]
    local mode, area = last.mode()
    check(last.widget == nil and mode == "ui" and area.y == 697 and area.h == 286 + 5, "what is below draws its area again")
    O = start()
    card = O.open("/books/no cover.epub")
    eq(asksForDithering(O, card), true, "a Hills cover asks for dithering")
    check(O.k.screen_refreshes[1].dither, "and the screen gets that")
end

do -- A question still open, such as Restore or Discard, stays under the card.
    local O = start()
    local question = T.use("widgets").class{ modal = true, dimen = require("ui/geometry"):new{ x = 0, y = 0, w = 1, h = 1 }, paintTo = function() end }:new{}
    O.UI.manager:show(question)
    local card = O.open(BOOK)
    check(card.name == "fern_opening_card" and #O.shadows == 1, "the card is above an open question, and drawn")
end

do -- Seamless reloads, and errors.
    local O = start()
    local shown = O.open(BOOK, true)
    check(shown == O.notices[1] and shown.invisible, "a seamless reload keeps stock's invisible notice")
    check(#O.targets == 0 and O.info.decodes + O.info.plain == 0, "and reads nothing about the book")

    O = start()
    O.failure = "stock broke"
    local ok, err = pcall(O.open, BOOK)
    O.failure = nil
    check(not ok and tostring(err):find("stock broke"), "an error in stock's code is passed on")
    O.UI.tick()
    check(#O.UI.windows() == 0 and #O.opened == 0 and #O.targets == 0, "the card closes all the same")
    local Notice = package.loaded["ui/widget/infomessage"]
    eq(rawget(Notice, "new"), nil, "stock's notices are its own again")
    O.open(BOOK)
    eq(Notice:new{ text = "Saved.", timeout = 0.0 }.text, "Saved.", "also after a book was opened")

    O = start()
    O.reader_failure = "no reader engine"
    O.open(BOOK)
    O.UI.tick()
    eq(O.targets[#O.targets], false, "a book that can't be opened leaves the loading bar alone")
    local window = O.UI.windows()[1]
    check(window and window.text:match("^No reader engine"), "and stock says so")
end

do -- When the card can't be built.
    local O = start()
    package.loaded.kobo_popup = nil
    local real = dofile
    dofile = function(path) -- luacheck: ignore
        if path:find("KoboPopup.lua", 1, true) then error("no popup module") end
        return real(path)
    end
    local shown = O.open(BOOK)
    dofile = real -- luacheck: ignore
    check(shown == O.notices[1] and shown.text == "Opening book…" and shown.icon == "lucide-fine/hourglass", "a plain notice with an hourglass shows")
    check(O.logged("falling back"), "which the log says")
    O = start{ settings = { library_hardcover = false } }
    package.loaded["ui/widget/imagewidget"].getSize = function() error("cover resize failed") end
    check(O.open(BOOK) == O.notices[1] and O.logged("cover resize failed"), "also when the cover can't be resized")
end

do -- The time covers take.
    local O = start()
    local function open(path) O.logs = {}; O.open(path); O.UI.tick() end
    open(BOOK)
    check(O.info.decodes == 1 and (O.logged("Fern opening card: shown in") or ""):find("book info 5 ms, cover decoded", 1, true), "the log says what the cover took")
    open(BOOK)
    check(O.info.decodes == 1 and O.logged("cover cached"), "the same book again uses the cover kept")
    O.info.ms = 150
    open("/books/storyteller.epub")
    check(O.info.decodes == 2 and not O.logged("uncached covers skipped"), "a Storyteller cover, fitted once, may take longer")
    open("/books/long.epub")
    check(O.info.decodes == 3 and O.logged("uncached covers skipped"), "after another slow one no more covers are read")
    local images = #O.images
    O.logs = {}
    local card = O.open("/books/no author.epub")
    check(O.info.decodes == 3 and O.info.plain == 1 and #O.images == images + 1, "a Hills cover stands in for the skipped picture")
    eq(O.info.asked, 0, "and nothing decodes one on the way")
    check(card.parts[3].widget.text == "The Glass Orchard" and O.logged("cover skipped"), "with its title")
    O.UI.tick()
    open(BOOK)
    eq(#O.images, images + 2, "a cover kept still shows")
end

do -- The reading progress.
    local O = start()
    local painted, asked, saved = {}, {}, nil
    package.loaded.fern_home_progress = { progressOf = function(path) asked[#asked + 1] = path; return saved end }
    package.loaded.fern_loading_bar.paint = function(_, x, y, w, h, part) painted[#painted + 1] = { x = x, y = y, w = w, h = h, part = part } end
    for i, part in ipairs{ 0, 0.42, 1 } do
        saved = part > 0 and { part = part } or nil
        local card = O.open(BOOK)
        check(#painted == i and painted[i].part == part and asked[i] == BOOK, "the saved progress is read again and drawn once: " .. part)
        local target, slot = O.targets[#O.targets], card:slotRect()
        check(#O.targets == 2 * i - 1 and target.fixed, "the loading bar must not draw over it")
        check(target.x == slot.x and target.y == slot.y and target.w == slot.w and target.h == slot.h and painted[i].x == slot.x, "in that place")
        O.UI.tick()
        eq(O.targets[#O.targets], false, "until the book is open")
    end
    eq(O.info.decodes, 1, "the cover is decoded once")
    O = start()
    package.loaded.fern_loading_bar = nil
    O.open(BOOK)
    O.UI.tick()
    check(#O.targets == 0 and O.opened[1] == BOOK, "without the loading bar the book opens as well")
end
T.finish()
