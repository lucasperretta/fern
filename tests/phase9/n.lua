-- run-host:
-- covers: patches/FernNavigation.lua patches/2-fern-reading-lists.lua patches/FernWindow.lua
-- covers: forks/audiobook.koplugin/miniicon.lua
-- covers: forks/audiobook.koplugin/playerbar.lua
-- covers: patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua
-- covers: patches/FernNumber.lua
-- covers: patches/2-fern-consistency-jump-undo.lua patches/KoboUndo.lua forks/audiobook.koplugin/audiobookplayer.lua
-- tier: everyday
-- Chapters, Go to page, Skim, page numbers, Book map, Page browser and stock's small questions and number
-- windows (FernNavigation.lua), and the way in from stock's own methods (2-fern-reading-lists.lua). What
-- matters most: nothing moves the reader before a jump is asked for, each jump leaves the way back, and a
-- question's Cancel changes nothing.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
-- A tap on a control that has to be there.
local function tap(view, id, held)
    check(view:control(id), "a control " .. tostring(id))
    return view:activate(id, held)
end

local function scene(land)
    local k = T.koreader{ ui = "stock", width = land and 1680 or 1264, height = land and 1264 or 1680, color = true }
    local widgets = T.use("widgets")
    local Theme = T.patch("KoboTheme")
    Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
    return k, T.patch("FernNavigation")
end

local TOC = { { "The Harbor", 1, 1 }, { "The Pier", 1, 2 }, { "A Folded Chart", 8, 2 }, { "The Ninth Marker", 24, 2 }, { "Rain at Noon", 41, 2 },
    { "The Crossing", 63, 1 }, { "The Ferryman’s Rope", 64, 2 }, { "Names in Brass", 97, 2 }, { "Afterword", 290, 1 } }
-- An invented book of 312 pages. `log` keeps what it was asked to do, in order.
local function book(o)
    o = o or {}
    local ui = { page = 34, doc_props = { display_title = "The Quiet Sea" }, log = {}, settings = o.settings or {}, dialog = {} }
    local function log(what) ui.log[#ui.log + 1] = what end
    local function no() return false end
    ui.getCurrentPage = function() return ui.page end
    function ui:handleEvent(e)
        log(e.handler .. ":" .. tostring(e.args[1]))
        if e.handler == "onGotoPage" then self.page = e.args[1] end
    end
    ui.document = { getPageCount = function() return 312 end, hasHiddenFlows = no, getPageFlow = function() return 0 end,
        getCurrentPage = function() return ui.page end, getPageXPointer = function(_, p) return "x" .. p end,
        getPageMap = function() return { { label = "i", page = 2, xpointer = "x2" }, { label = "ii", page = 30, xpointer = "x30" }, { label = "1", page = 60, xpointer = "x60" } } end }
    ui.doc_settings = { has = function(_, k) return ui.settings[k] ~= nil end, readSetting = function(_, k) return ui.settings[k] end,
        saveSetting = function(_, k, v) ui.settings[k] = v end, delSetting = function(_, k) ui.settings[k] = nil end }
    ui.link = { addCurrentLocationToStack = function() log("remember") end, onGoBackLink = function() log("back"); ui.page = 34 end }
    ui.view = { shouldInvertBiDiLayoutMirroring = no, footer = { setTocMarkers = function() end } }
    ui.rolling = { onGotoXPointer = function(_, x) log("xpointer:" .. x) end }
    ui.pagemap = { ui = ui, wantsPageLabels = function() return o.labels or false end, cleanPageLabel = function(_, s) return s end,
        getXPointerPageLabel = function(_, x) return ({ x34 = "ii", x60 = "1" })[x] end, getLastPageLabel = function() return "1" end,
        getPageLabelProps = function(_, label) if label == "ii" then return 2, 30 elseif label == "1" then return 3, 60 end end }
    ui.annotation = { annotations = { { page = 3 }, { page = 60 } } }
    ui.bookmark = { getBookmarkPageNumber = function(_, a) return a.page end, onPageUpdate = function() end,
        toggleBookmark = function(_, p) log("bookmark:" .. p) end }
    ui.handmade = { isHandmadeTocEnabled = function() return o.hand end, isHandmadeTocEditEnabled = function() return o.hand end,
        isHandmadeHiddenFlowsEnabled = no, isHandmadeHiddenFlowsEditEnabled = no, hasPageTocItem = no,
        addOrEditPageTocItem = function(_, p) log("chapter:" .. p) end }
    local items, depth = {}, 0
    for i, v in ipairs(o.toc or TOC) do items[i] = { title = v[1], page = v[2], depth = v[3], xpointer = "x" .. v[2] }; depth = math.max(depth, v[3]) end
    local function at(p) local r for i, v in ipairs(items) do if v.page <= p then r = i end end return r end
    ui.toc = { ui = ui, toc = items, pageno = ui.page, fillToc = function() end, getMaxDepth = function() return depth end,
        getTocIndexByPage = function(_, p) return at(p) end, cleanUpTocTitle = function(_, t) return t end,
        getTitle = function() return "Table of contents" end, getTocTitleByPage = function(_, p) return at(p) and items[at(p)].title or "" end,
        getTocTicksFlattened = function() local t = {} for i, v in ipairs(items) do t[i] = v.page end return t end,
        getPreviousChapter = function(_, p) local r for _i, v in ipairs(items) do if v.page < p then r = v.page end end return r end,
        getNextChapter = function(_, p) for _i, v in ipairs(items) do if v.page > p then return v.page end end end }
    ui.gotopage = { ui = ui, getPinnedPageNumber = function() return ui.settings.pinned_page end,
        onPinPage = function(_, _page, remove) log(remove and "unpin" or "pin"); ui.settings.pinned_page = not remove and ui.page or nil end,
        onGoToPinnedPage = function() log("pinned") end, onShowGotoDialog = function() log("goto") end }
    ui.thumbnail = { ui = ui, tidyCache = function() log("tidy") end, cancelPageThumbnailRequests = function() end, asked = 0,
        getPageThumbnail = function(t) t.asked = t.asked + 1 end }
    function ui.said(want)
        local got = table.concat(ui.log, " ")
        ui.log = {}
        return T.eq(got, want, "what the book was asked")
    end
    return ui
end
local function press(view, id, ges)
    local c = assert(view:control(id), "no control " .. id)
    return view:onGesture{ ges = ges or "tap", pos = { x = view.dimen.x + c.x + c.w / 2, y = view.dimen.y + c.y + c.h / 2 } }
end
local function type_(view, keys) for i = 1, #keys do tap(view, "key:" .. keys:sub(i, i)) end end

for _i, land in ipairs({ false, true }) do
    local k, Nav = scene(land)
    local write = T.use("written-text")
    local ui = book()

    -- Chapters: the group of the current chapter is open, the others closed, and a chapter jumps with a way back.
    local v = Nav.chapters(ui.toc)
    eq(v.dimen.w, land and 1680 or 1264, "Chapters fills the page")
    check(v:control("4:The Ninth Marker"), "the current chapter shows")
    check(not v:control("7:The Ferryman’s Rope"), "another part stays closed")
    press(v, "6:The Crossing")
    check(v:control("7:The Ferryman’s Rope"), "a tap on a part opens it")
    ui.said("")
    v:onBack()
    ui.said("")
    v = Nav.chapters(ui.toc)
    check(v:control("7:The Ferryman’s Rope"), "a part opened before is still open")
    press(v, "7:The Ferryman’s Rope")
    check(v.closed, "a chapter closes the page")
    ui.said("remember onGotoXPointer:x64")
    -- A held chapter only shows its whole title.
    v = Nav.chapters(ui.toc)
    press(v, "4:The Ninth Marker", "hold")
    check(not v.closed and #k.ui.windows() == 2, "a held chapter shows its title")
    k.ui.reset()
    ui.said("")
    -- Search keeps the parts of what it finds, and says when there is nothing.
    v = Nav.chapters(ui.toc)
    tap(v, "search")
    write(v, "chapters", "brass")
    tap(v, "find")
    check(v:control("6:The Crossing") and v:control("8:Names in Brass"), "the chapter found, under its part")
    check(not v:control("7:The Ferryman’s Rope"), "the others are out")
    write(v, "chapters", "zebra")
    tap(v, "find")
    check(not v:control("8:Names in Brass"), "no results")
    v:onBack()
    ui.said("")
    -- No contents.
    v = Nav.chapters(book{ toc = {} }.toc)
    check(not v:control("search"), "nothing to search without contents")
    k.ui.reset()

    -- Go to page: digits, limits, percent, and no movement on Cancel or outside.
    v = Nav.goTo(ui.gotopage)
    tap(v, "go")
    check(not v.closed, "Go to page waits for a number")
    type_(v, "999")
    tap(v, "go")
    check(not v.closed, "999 is no page here")
    tap(v, "cancel")
    ui.said("")
    v = Nav.goTo(ui.gotopage)
    type_(v, "97")
    v:onGesture{ ges = "tap", pos = { x = 0, y = 0 } }
    check(v.closed, "a tap outside closes")
    ui.said("")
    v = Nav.goTo(ui.gotopage)
    type_(v, "0")
    tap(v, "go")
    check(not v.closed, "0 is no page")
    tap(v, "key:clear")
    type_(v, "97")
    tap(v, "key:delete")
    tap(v, "key:7")
    tap(v, "go")
    ui.said("remember onGotoPage:97")
    ui.page = 34
    v = Nav.goTo(ui.gotopage)
    tap(v, "segment:true")
    type_(v, "50")
    tap(v, "go")
    ui.said("remember onGotoPercent:50")
    -- The pinned page: Remove asks first.
    v = Nav.goTo(ui.gotopage)
    tap(v, "pinned")
    check(not v.closed, "no pinned page to go to")
    tap(v, "pin")
    tap(v, "unpin")
    tap(k.ui.windows()[2], "cancel")
    ui.said("pin")
    eq(ui.settings.pinned_page, 34, "Cancel keeps the pinned page")
    tap(v, "unpin")
    tap(k.ui.windows()[2], "primary")
    ui.said("unpin")
    tap(v, "cancel")

    -- Skim: every step moves the book, the first one leaves the way back.
    v = Nav.skim(ui.gotopage)
    ui.said("")
    tap(v, "+10")
    tap(v, "chapter-next")
    ui.said("remember onGotoPage:44 onGotoPage:63")
    tap(v, "bookmark-next")
    check(ui.log[1] == nil, "no bookmark after this page: the arrow does nothing")
    tap(v, "bookmark-prev")
    ui.said("onGotoPreviousBookmarkFromPage:false")
    ui.page = 2
    tap(v, "−10")
    check(ui.page >= 1, "Skim stops at the first page")
    ui.log = {}
    v:onBack()
    ui.said("")
    -- Dragging the bar moves the book once, when the finger lifts.
    ui.page = 34
    v = Nav.skim(ui.gotopage)
    local c = v:control("bar")
    local y = v.dimen.y + c.y + c.h / 2
    v:onGesture{ ges = "pan", pos = { x = v.dimen.x + c.slide.x + c.slide.w / 4, y = y } }
    v:onGesture{ ges = "pan", pos = { x = v.dimen.x + c.slide.x + c.slide.w / 2, y = y } }
    eq(#ui.log, 0, "nothing moves during the drag")
    v:onGesture{ ges = "pan_release", pos = { x = v.dimen.x + c.slide.x + c.slide.w / 2, y = y } }
    eq(#ui.log, 2, "one move at the end: the way back and the page")
    check(ui.page > 150 and ui.page < 163, "to the middle of the book")
    v:close()
    ui.log, ui.page = {}, 34

    -- Page numbers of the printed book.
    v = Nav.pageNumbers(ui.pagemap)
    tap(v, 3)
    ui.said("remember xpointer:x60")

    -- Book map: a tap opens Page browser there, or goes there when the switch is off.
    v = Nav.bookMap(ui.thumbnail)
    tap(v, "line:41Rain at Noon")
    eq(#k.ui.windows(), 2, "Page browser over the map")
    local pages = k.ui.windows()[2]
    check(pages:control("page:41"), "at the chapter's page")
    ui.said("")
    pages:onBack()
    check(not v.closed, "Back returns to the map")
    v:onBack()
    ui.said("tidy")
    G_reader_settings:saveSetting("book_map_tap_to_page_browser", false)
    v = Nav.bookMap(ui.thumbnail)
    tap(v, "line:41Rain at Noon")
    ui.said("tidy remember onGotoPage:41")
    G_reader_settings:delSetting("book_map_tap_to_page_browser")
    ui.page = 34
    -- Its menu: the flat view and the levels are kept with the book.
    v = Nav.bookMap(ui.thumbnail)
    tap(v, "menu")
    tap(k.ui.windows()[2], "flat")
    eq(ui.settings.book_map_flat, true, "flat view kept")
    check(v:control("piece:31"), "the row of ten that holds page 31")
    k.ui.reset()
    ui.settings, ui.log = {}, {}

    -- Page browser: the first tap chooses, the second opens; a held page gets its bookmark.
    v = Nav.pageBrowser(ui.thumbnail)
    check(ui.thumbnail.asked >= 6, "asks for the pages on screen")
    local other = land and 35 or 35
    tap(v, "page:" .. other)
    ui.said("")
    check(not v.closed, "one tap only chooses")
    tap(v, "page:" .. other, true)
    ui.said("bookmark:35")
    tap(v, "page:" .. other)
    ui.said("tidy remember onGotoPage:35")
    ui.page = 34
    v = Nav.pageBrowser(ui.thumbnail, 1)
    v:onPageBack()
    check(v:control("page:1"), "nothing before the first page")
    v:onPageForward()
    check(not v:control("page:1"), "the next pages")
    k.ui.reset()
    ui.log = {}
    -- While chapters are being edited, holding offers that too.
    local hand = book{ hand = true }
    v = Nav.pageBrowser(hand.thumbnail)
    tap(v, "page:35", true)
    hand.said("")
    tap(k.ui.windows()[2], "chapter")
    hand.said("chapter:35")
    k.ui.reset()

    -- Printed page labels: typed as they are, and only those the book has.
    local printed = book{ labels = true }
    eq(Nav.typedPage(printed, "ii"), 30, "a page label with letters")
    check(Nav.typedPage(printed, "7") == nil, "a label the book does not have")
    eq(Nav.pageLabel(printed, 34), "ii", "labels where the reader wants them")
end

-- ── Stock's own windows ─────────────────────────────────────────────────
do
    local k, Nav = scene()
    local UI = k.ui.manager
    local ConfirmBox, SpinWidget = require("ui/widget/confirmbox"), require("ui/widget/spinwidget")
    Nav.install()
    local yes, no = 0, 0
    local function ask(text)
        UI:show(ConfirmBox:new{ text = text, ok_callback = function() yes = yes + 1 end, cancel_callback = function() no = no + 1 end })
        return k.ui.windows()[1]
    end
    local v = ask("Clear location history?")
    check(v.controls, "the question is Fern's")
    v:onBack()
    eq(yes, 0, "Back clears nothing")
    eq(no, 1, "stock hears the Cancel")
    v = ask("Exit KOReader?")
    tap(v, "primary")
    eq(yes, 1, "Exit runs stock's own callback")
    k.ui.reset()
    -- Another question is not touched.
    v = ask("An unknown question?")
    check(v and not v.controls, "an unknown question stays as it is")
    k.ui.reset()
    -- A number is written only by Set, once.
    local got = {}
    local function spin()
        UI:show(SpinWidget:new{ title_text = "Characters per page", value = 1500, value_min = 500, value_max = 3000, value_step = 10, default_value = 1500,
            callback = function(s) got[#got + 1] = s.value end })
        return k.ui.windows()[1]
    end
    v = spin()
    tap(v, "plus:1")
    tap(v, "cancel")
    eq(#got, 0, "Cancel writes nothing")
    v = spin()
    tap(v, "plus:1")
    tap(v, "set")
    eq(got[1], 1510, "Set writes the value")
    eq(#got, 1, "once")
    k.ui.reset()
    -- Two fields: Autoturn, with Disable.
    local off, time = 0, nil
    v = Nav.fromTime{ title_text = "Autoturn time", min = 0, sec = 45, min_max = 60, sec_max = 59, min_default = 0, sec_default = 30, ok_always_enabled = true,
        callback = function(t) time = t.min * 60 + t.sec end, cancel_callback = function() off = off + 1 end }
    tap(v, "cancel")
    check(time == nil and off == 0, "Autoturn: Cancel changes nothing")
    v = Nav.fromTime{ title_text = "Autoturn time", min = 1, sec = 45, min_max = 60, sec_max = 59, min_default = 0, sec_default = 30, ok_always_enabled = true,
        callback = function(t) time = t.min * 60 + t.sec end, cancel_callback = function() off = off + 1 end }
    tap(v, "set")
    eq(time, 105, "Autoturn: minutes and seconds")
    k.ui.reset()
    -- The switch off: stock's own window.
    G_reader_settings:saveSetting("kobo_reader_sheets_off", true)
    v = ask("Clear location history?")
    check(v and not v.controls, "off: stock's question")
    G_reader_settings:delSetting("kobo_reader_sheets_off")
    k.ui.reset()
    -- No text on screen names KOReader.
    for _i, list in ipairs({ Nav.questions, Nav.help, Nav.notices }) do
        for _key, entry in pairs(list) do
            for _j, text in pairs(entry) do
                if type(text) == "string" then check(not text:find("KOReader", 1, true), "Fern's name: " .. text) end
            end
        end
    end
end

-- ── Three thousand entries ──────────────────────────────────────────────
do
    local k, Nav = scene()
    local write = T.use("written-text")
    local toc = {}
    for i = 1, 3000 do toc[i] = { "The Keeper Counts the Boats of Pier Number " .. i, i, 1 } end
    -- One part at the end, to open and close.
    toc[3001], toc[3002] = { "The Last of the Northern Piers", 3001, 1 }, { "The Boat That Came Back after the First Snow", 3002, 2 }
    local ui = book{ toc = toc }
    ui.toc.cleanUpTocTitle = function(t, title) t.cleaned = (t.cleaned or 0) + 1; return title end
    ui.page, ui.toc.pageno = 3001, 3001
    local n = 0
    for _i, name in ipairs({ "textboxwidget", "textwidget" }) do
        local class = require("ui/widget/" .. name)
        local new = class.new
        class.new = function(c, o) n = n + 1; return new(c, o) end
    end
    local v = Nav.chapters(ui.toc)
    local function measured(what, run)
        n, ui.toc.cleaned = 0, 0
        run()
        check(n < 150, what .. ": " .. n .. " texts laid out")
        check(ui.toc.cleaned < 150, what .. ": " .. ui.toc.cleaned .. " titles prepared")
    end
    measured("a page turn", function() v:onPageBack() end)
    v:onPageForward()
    measured("a part opened", function() tap(v, "3001:The Last of the Northern Piers") end)
    measured("and closed", function() tap(v, "3001:The Last of the Northern Piers") end)
    measured("a search", function()
        tap(v, "search")
        write(v, "chapters", "Pier")
        tap(v, "find")
    end)
    k.ui.reset()
    -- A page number is as wide as its digits.
    eq(v:numberWidth("1024", 33), v:measure("1024", 33), "the width kept for a page number")

    local labels = {}
    for i = 1, 3000 do labels[i] = { label = "The Harbor Edition of the Northern Shore " .. i, page = i, xpointer = "x" .. i } end
    ui.document.getPageMap = function() return labels end
    v = Nav.pageNumbers(ui.pagemap)
    measured("Publisher page numbers, a page turn", function() v:onPageForward() end)
    k.ui.reset()
end

-- ── Page browser: every option of its menu ──────────────────────────────
do
    local k, Nav = scene()
    local ui = book()
    local settings = ui.settings
    ui.toc.toc[4].depth, ui.toc.toc[5].depth = 3, 3
    ui.toc.getMaxDepth = function() return 3 end
    -- What the book and the reader saved with stock's own menu.
    settings.page_browser_toc_depth = 2
    settings.page_browser_thumbnails_pagenums = 1
    G_reader_settings:saveSetting("page_browser_thumbnails_pagenums", 0)
    local v = Nav.pageBrowser(ui.thumbnail)
    local function marks()
        local c = v:control("bar")
        local count = 0
        for _i, item in ipairs(v.items) do if item.w == 4 and item.h == 56 and item.y > c.y then count = count + 1 end end
        return count
    end
    local function numbers()
        local said = 0
        for _i, item in ipairs(v.items) do if item.widget and tostring(item.widget.text):match("^%d+$") then said = said + 1 end end
        return said
    end
    eq(marks(), 5, "the chapters of the first two levels, each page once")
    eq(numbers(), 3, "the book's own value: the first page of each row")
    tap(v, "menu")
    local menu = k.ui.windows()[2]
    -- Off and on again: the level and the way of showing numbers come back.
    tap(menu, "ticks")
    eq(settings.page_browser_toc_depth, 0, "no chapters on the bar")
    eq(marks(), 0, "and none drawn")
    tap(menu, "ticks")
    eq(settings.page_browser_toc_depth, 2, "the saved level is back")
    tap(menu, "numbers")
    eq(settings.page_browser_thumbnails_pagenums, 0, "no page numbers")
    eq(numbers(), 0, "and none drawn")
    tap(menu, "numbers")
    eq(settings.page_browser_thumbnails_pagenums, 1, "the saved way is back")
    -- Each option by itself.
    tap(menu, "first")
    eq(settings.page_browser_thumbnails_pagenums, 2, "every page, for this book")
    eq(G_reader_settings:readSetting("page_browser_thumbnails_pagenums"), 2, "and for books without a value, as stock does")
    eq(numbers(), 9, "a number under every page")
    tap(menu, "plus:levels")
    eq(settings.page_browser_toc_depth, 3, "one level more")
    eq(marks(), 7, "all chapters")
    check(not require("ui/uimanager") or menu:control("plus:levels").enabled == false, "no fourth level")
    tap(menu, "minus:levels"); tap(menu, "minus:levels")
    eq(settings.page_browser_toc_depth, 1, "the main chapters")
    k.ui.reset()
    -- Off in one visit, on in the next.
    v = Nav.pageBrowser(ui.thumbnail)
    tap(v, "menu"); tap(k.ui.windows()[2], "ticks")
    k.ui.reset()
    v = Nav.pageBrowser(ui.thumbnail)
    tap(v, "menu"); tap(k.ui.windows()[2], "ticks")
    eq(settings.page_browser_toc_depth, 1, "the level outlives the visit")
    k.ui.reset()
    -- Contents the reader made have a level of their own.
    ui.handmade.isHandmadeTocEnabled = function() return true end
    v = Nav.pageBrowser(ui.thumbnail)
    eq(marks(), 7, "all levels until one is chosen")
    tap(v, "menu"); tap(k.ui.windows()[2], "minus:levels")
    eq(settings.page_browser_toc_depth_handmade_toc, 2, "saved apart")
    eq(settings.page_browser_toc_depth, 1, "the book's own stays")
    k.ui.reset()
    -- No value yet: off and on leaves none behind.
    ui = book()
    v = Nav.pageBrowser(ui.thumbnail)
    tap(v, "menu"); tap(k.ui.windows()[2], "ticks"); tap(k.ui.windows()[2], "ticks")
    eq(ui.settings.page_browser_toc_depth, nil, "all levels, as before")
    k.ui.reset()
end

-- ── Image viewer and Manual crop ────────────────────────────────────────
for _i, land in ipairs({ false, true }) do
    local k, Nav = scene(land)
    local BB = require("ffi/blitbuffer")
    local H, W_ = k.screen:getHeight(), k.screen:getWidth()
    package.loaded.fern_navigation = Nav
    local Viewer = require("ui/widget/imageviewer")
    local ButtonTable, TitleBar = require("ui/widget/buttontable"), require("ui/widget/titlebar")
    T.patch("2-fern-reading-lists")
    local function tapAt(widget, bar, id)
        local c = assert(bar:control(id), "no control " .. id)
        return widget:handleEvent({ handler = "onGesture", args = { { ges = "tap", time = 0,
            pos = require("ui/geometry"):new{ x = bar.dimen.x + c.x + c.w / 2, y = bar.dimen.y + c.y + c.h / 2, w = 0, h = 0 } } } })
    end
    -- A picture that is drawn again for each size, as a book's own drawings are.
    local sizes, freed = {}, false
    local function picture(factor, w, h)
        if factor == false then freed = true return end
        sizes[#sizes + 1] = factor
        return BB.new(60, 40), factor == 0 and math.min(w / 60, h / 40) or factor
    end
    local viewer = Viewer:new{ image = picture, fullscreen = true, title_text = "A folded chart", caption = "Drawn by the keeper.", image_disposable = true }
    check(rawget(ButtonTable, "new") == nil and rawget(TitleBar, "new") == nil, "stock's parts are untouched outside")
    check(viewer.button_table.rect and viewer.title_bar.rect and viewer.captioned_title_bar.rect, "the bars are Fern's")
    require("ui/uimanager"):show(viewer)
    local canvas = BB.new(W_, H)
    local function paint() viewer:paintTo(canvas, 0, 0) end
    paint()
    eq(viewer.frame_elements:getSize().h, H, "bars and picture fill the screen")
    viewer:onTap(nil, { pos = require("ui/geometry"):new{ x = W_ / 2, y = H / 2, w = 0, h = 0 } })
    check(viewer.buttons_visible, "a tap on the picture shows the buttons")
    paint()
    eq(viewer.frame_elements:getSize().h, H, "and with the buttons too")
    local bar = viewer.button_table
    check(bar.dimen.y + bar.dimen.h <= H and bar.dimen.y > H / 2, "the buttons are at the bottom")
    -- HD zoom: each step asks for the picture at its new size.
    local before = #sizes
    viewer:onZoomIn(0.5)
    check(#sizes == before + 1 and sizes[#sizes] > 1, "zoom draws the picture again, larger")
    paint()
    tapAt(viewer, bar, "scale")
    eq(sizes[#sizes], 1, "Original size")
    paint()
    eq(bar:labelOf("scale"), "Scale", "the button says what it does next")
    tapAt(viewer, bar, "scale")
    eq(sizes[#sizes], 0, "Scale fits it again")
    paint()
    tapAt(viewer, bar, "rotate")
    check(viewer.rotated and bar:labelOf("rotate") == "No rotation", "Rotate")
    paint()
    tapAt(viewer, viewer.captioned_title_bar, "caption")
    check(not viewer.caption_visible and viewer.frame_elements[1] == viewer.title_bar, "the caption closes")
    paint()
    tapAt(viewer, viewer.title_bar, "caption")
    check(viewer.caption_visible, "and opens")
    paint()
    tapAt(viewer, bar, "close")
    eq(#k.ui.windows(), 0, "Close")
    check(freed and bar.closed and viewer.title_bar.closed, "nothing stays behind")
    -- A very long caption scrolls and leaves room for the picture.
    viewer = Viewer:new{ image = BB.new(60, 40), fullscreen = true, title_text = "", caption = ("Drawn by the keeper in the last winter. "):rep(300) }
    check(viewer.frame_elements[1]:getSize().h < H / 2 and viewer.captioned_title_bar.textViews, "a long caption takes a third of the screen")
    viewer:onCloseWidget()
    -- The pages of an animation have a bar.
    viewer = Viewer:new{ image = { BB.new(8, 8), BB.new(8, 8), BB.new(8, 8), image_disposable = true }, fullscreen = true, with_title_bar = false }
    check(viewer.progress_bar.rect, "the bar is Fern's")
    viewer:onShowNextImage()
    eq(viewer.progress_bar.at, 0.5, "it follows the picture")
    viewer:onCloseWidget()

    -- Manual crop: the page takes what the buttons leave, Cancel keeps the margins, Apply crop saves them.
    local Cropping = require("apps/reader/modules/readercropping")
    T.module("ui/widget/bboxwidget", nil)
    local events, view = {}, { zoom_mode = "page", dimen = require("ui/geometry"):new{ x = 0, y = 0, w = W_, h = H }, state = { page = 4 }, recalculate = function() end }
    local crop = Cropping:new{ view = view, document = { configurable = { text_wrap = 0 }, bbox = {}, getPageBBox = function() return { x0 = 1, y0 = 2, x1 = 3, y1 = 4 } end } }
    crop.ui = { handleEvent = function(_, e)
        events[#events + 1] = e.handler
        if e.handler == "onSetDimensions" then view.dimen = e.args[1] end
    end }
    for _j, how in ipairs({ "Cancel", "Apply crop" }) do
        view.dimen = require("ui/geometry"):new{ x = 0, y = 0, w = W_, h = H }
        check(crop:onPageCrop("manual"), "Manual crop opens")
        local strip = crop.crop_dialog[2][1][1]
        check(strip.rect, "its buttons are Fern's")
        eq(view.dimen.h + strip:getSize().h, H, "the page ends above them")
        strip:paintTo(BB.new(W_, H), 0, view.dimen.h)
        crop.bbox_widget.getModifiedPageBBox = function() return { x0 = 10, y0 = 20, x1 = 30, y1 = 40 } end
        crop.bbox_widget.handleEvent = function() end
        events = {}
        tapAt(crop.crop_dialog, strip, how)
        eq(#k.ui.windows(), 0, how .. " closes it")
        local saved = crop.document.bbox[4]
        if how == "Cancel" then eq(saved, nil, "Cancel keeps the margins")
        else eq(saved and saved.x0, 10, "Apply crop saves the new ones") end
        check(strip.closed, "nothing stays behind")
    end
    -- A fault in Fern's bar leaves stock's, and off means stock's.
    local make = Nav.buttonBar
    Nav.buttonBar = function() error("broken") end
    crop:onPageCrop("manual")
    check(not crop.crop_dialog[2][1][1].rect, "a fault: stock's buttons")
    k.ui.reset()
    Nav.buttonBar = make
    G_reader_settings:saveSetting("kobo_reader_sheets_off", true)
    crop:onPageCrop("manual")
    check(not crop.crop_dialog[2][1][1].rect, "off: stock's buttons")
    viewer = Viewer:new{ image = BB.new(8, 8), fullscreen = true }
    check(not viewer.button_table.rect, "off: stock's image viewer")
    k.ui.reset()
    G_reader_settings:delSetting("kobo_reader_sheets_off")
end

-- ── Under the narration player ──────────────────────────────────────────
-- Narration that was still preparing shows its player above an open page. The player is Audiobook
-- Read-Along's own, touch code included: what doesn't land on it, it hands to the window below.
for _i, land in ipairs({ false, true }) do
    for _j, form in ipairs({ "bottom", "minified" }) do
        local k, Nav = scene(land)
        local UI, Geom, Event = k.ui.manager, require("ui/geometry"), require("ui/event")
        local where = form .. (land and ", landscape" or ", upright")
        T.module("audiobook_gettext", function(s) return s end)
        local Player = dofile(T.plugin() .. "/audiobookplayer.lua")
        local ui = book{ toc = (function()
            local list = {}
            for i = 1, 60 do list[i] = { "Chapter " .. i, i * 5, 1 } end
            return list
        end)() }
        local below = 0
        local reader = { name = "reader", dimen = Geom:new{ x = 0, y = 0, w = k.screen:getWidth(), h = k.screen:getHeight() },
            paintTo = function() end, handleEvent = function(_, e) if e.handler == "onGesture" then below = below + 1 end return true end }
        local player
        local function narrate()
            local opts = { player_opens_as = form }
            player = Player:new{ ui_widget = reader, start_minimized = true, title = "The Quiet Sea", volume_pct = 60, playback_speed = 1,
                plugin = { getSetting = function(_, key, value) if opts[key] == nil then return value end return opts[key] end,
                    setSetting = function(_, key, value) opts[key] = value end } }
            player:show()
            local windows = k.ui.windows()
            check(windows[#windows] == player, "the player is on top, " .. where)
        end
        local function touch(ges, x, y, direction)
            local at = Geom:new{ x = x, y = y, w = 0, h = 0 }
            check(y < player.dimen.y or x < player.dimen.x, "beside the player, " .. where)
            UI:sendEvent(Event:new("Gesture", { ges = ges, pos = at, end_pos = at, direction = direction, time = 0 }))
        end
        local function touchControl(v, id)
            local c = assert(v:control(id), "no control " .. id)
            touch("tap", v.dimen.x + c.x + c.w / 2, v.dimen.y + c.y + 4)
        end
        UI:show(reader)
        local v = Nav.chapters(ui.toc)
        narrate()
        touch("swipe", 300, 500, "west")
        eq(v.page, 2, "a swipe turns the page of Chapters, " .. where)
        touch("swipe", 300, 500, "east")
        -- A window above the page keeps the touches, and so does one above the player.
        local over = Nav.window{ title = "Over the page", body = function() return 60 end }
        touch("swipe", 300, 500, "west")
        eq(v.page, 1, "nothing for the page under a window, " .. where)
        over:close()
        local speed = { _plugin_chrome = true, dimen = reader.dimen, paintTo = function() end, handleEvent = function() end }
        UI:show(speed)
        touch("swipe", 300, 500, "west")
        v:handleEvent(Event:new("Gesture", { ges = "swipe", pos = Geom:new{ x = 300, y = 500, w = 0, h = 0 }, direction = "west", time = 0 }))
        eq(v.page, 1, "nor under a window of the player, " .. where)
        UI:close(speed)
        touchControl(v, "1:Chapter 1")
        check(v.closed, "a tap on a chapter goes there, " .. where)
        ui.said("remember onGotoXPointer:x5")
        UI:close(player)
        v = Nav.chapters(ui.toc)
        narrate()
        touchControl(v, "close")
        check(v.closed, "× closes Chapters, " .. where)
        UI:close(player)
        v = Nav.goTo(ui.gotopage)
        narrate()
        touchControl(v, "key:7")
        local cancel = v:control("cancel")
        if v.dimen.y + cancel.y + 4 < player.dimen.y then touchControl(v, "cancel") else touch("tap", 4, 4) end
        check(v.closed, "Go to page closes, " .. where)
        eq(below, 0, "the book gets none of it, " .. where)
        k.ui.reset()
    end
end

-- ── Page browser and the thumbnail cache ────────────────────────────────
-- KOReader's own thumbnail module and its cache. Only the drawing in another process is left out:
-- a finished picture lands in the cache as that process's answer would.
do
    local k, Nav = scene()
    local UI, Geom = k.ui.manager, require("ui/geometry")
    local BB = require("ffi/blitbuffer")
    local painted, spoiled = {}, 0
    T.module("ui/widget/imagewidget", { new = function(_, o)
        return { paintTo = function()
            if o.image.freed then spoiled = spoiled + 1 end
            painted[#painted + 1] = o.image.page
        end }
    end })
    T.module("persist", { getCodec = function() return {} end })
    local Thumbnail = dofile(T.stock() .. "/frontend/apps/reader/modules/readerthumbnail.lua")
    local Tile = require("document/tilecacheitem")
    local ui, broken, drawn = book(), {}, {}
    ui.document.render_color, ui.document.color_bb_type = true, BB.TYPE_BBRGB32
    ui.menu = { registerToMainMenu = function() end }
    function Thumbnail:startTileGeneration(request)
        drawn[#drawn + 1] = request.page
        return not broken[request.page]
    end
    function Thumbnail:checkTileGeneration(request)
        local w, h = request.width, request.height
        local tile = Tile:new{ size = w * h * 4, pageno = request.page,
            bb = { page = request.page, getWidth = function() return w end, getHeight = function() return h end, free = function(bb) bb.freed = true end } }
        self.tile_cache:insert(request.hash, tile)
        if request.when_generated_callback then request.when_generated_callback(tile, request.batch_id, true) end
        return false
    end
    local thumbnail = Thumbnail:new{ ui = ui }
    ui.thumbnail = thumbnail
    local function waiting()
        local n = 0
        for _i, list in pairs(thumbnail.thumbnails_requests) do n = n + #list end
        return n
    end
    -- Everything asked for is drawn, or 300 steps have passed.
    local function settle()
        for _i = 1, 300 do
            if not (thumbnail.req_in_progress or next(thumbnail.thumbnails_requests)) then return true end
            k.ui.advance(0.2)
        end
        return false
    end
    ui.page = 1
    local v = Nav.pageBrowser(thumbnail)
    local function look(from, what)
        painted = {}
        v:paintTo(k.screen.bb, 0, 0)
        if not settle() then return check(false, "drawn at last, " .. what) end
        painted = {}
        v:paintTo(k.screen.bb, 0, 0)
        table.sort(painted)
        eq(table.concat(painted, " "), table.concat((function() local t = {} for i = 0, 8 do t[i + 1] = from + i end return t end)(), " "), what)
    end
    look(1, "the first screen")
    for screen = 1, 15 do v:onPageForward(); look(screen * 9 + 1, "screen " .. screen + 1 .. ", forward") end
    for screen = 14, 0, -1 do v:onPageBack(); look(screen * 9 + 1, "screen " .. screen + 1 .. ", back") end
    eq(spoiled, 0, "no picture the cache had freed")
    -- The cache goes while the page is open, as after a rendering change.
    thumbnail:resetCache()
    look(1, "asked for again after the cache was cleared")
    eq(spoiled, 0, "none of the cleared ones is painted")
    -- A picture that is ready refreshes its own box.
    v:onPageForward()
    v:onPageForward()
    while #k.ui.refreshes > 0 do table.remove(k.ui.refreshes) end
    settle()
    eq(spoiled, 0, "nor while they come in")
    eq(#k.ui.refreshes, 9, "one refresh for each of the nine")
    local box = v.shown[19]
    local region = k.ui.refreshes[1].region
    check(region.x == box.x and region.y == box.y and region.w == box.w and region.h == box.h, "of its own box only")

    -- Quick page turns: only the pages on screen wait, and theirs come next.
    v:close()
    thumbnail:resetCache()
    G_reader_settings:saveSetting("page_browser_preload_thumbnails", true)
    v = Nav.pageBrowser(thumbnail)
    for _i = 1, 12 do v:onPageForward() end
    eq(waiting(), 27, "the nine on screen, and the nine to draw ahead on each side")
    drawn = {}
    settle()
    eq(drawn[1], 109, "the first one on screen is drawn first")
    check(#drawn <= 27, "and no page of the screens gone by: " .. #drawn)
    G_reader_settings:delSetting("page_browser_preload_thumbnails")
    v:close()

    -- A page that can't be drawn is asked for once, and again when it comes up again.
    thumbnail:resetCache()
    broken[5], drawn = true, {}
    v = Nav.pageBrowser(thumbnail)
    local function tries()
        local n = 0
        for _i, page in ipairs(drawn) do if page == 5 then n = n + 1 end end
        return n
    end
    local function paintAll()
        for _i = 1, 5 do v:paintTo(k.screen.bb, 0, 0); settle() end
    end
    paintAll()
    eq(tries(), 1, "one try")
    tap(v, "page:3")
    paintAll()
    eq(tries(), 1, "choosing another page asks for nothing")
    check(v:control("page:5"), "the empty box can still be chosen")
    v:onPageForward(); paintAll()
    broken[5] = nil
    v:onPageBack(); paintAll()
    eq(tries(), 2, "shown again: a second try")
    look(1, "and the picture")
    k.ui.reset()
end

-- ── The way back over Skim ──────────────────────────────────────────────
-- The real bar and the real patch that offers it after a jump.
for _i, land in ipairs({ false, true }) do
    for _j, position in ipairs({ "center", "bottom", "top" }) do
        local k, Nav = scene(land)
        local UI, Event, Geom = k.ui.manager, require("ui/event"), require("ui/geometry")
        local where = position .. (land and ", landscape" or ", upright")
        local ui = book()
        local Link = { ui = ui, location_stack = {} }
        function Link:addCurrentLocationToStack() table.insert(self.location_stack, { page = ui.page }) end
        function Link:onGoBackLink() ui:handleEvent(Event:new("GotoPage", table.remove(self.location_stack).page)) end
        ui.link = T.module("apps/reader/modules/readerlink", Link)
        T.module("apps/reader/modules/readergoto", {})
        T.patch("KoboPopup")
        local Undo = T.patch("KoboUndo")
        T.patch("2-fern-consistency-jump-undo")
        if position ~= "center" then G_reader_settings:saveSetting("skim_dialog_position", position) end
        local v = Nav.skim(ui.gotopage)
        local function touch(c, d)
            UI:handleInputEvent(Event:new("Gesture", { ges = "tap", time = 0, pos = Geom:new{ x = d.x + c.x + c.w / 2, y = d.y + c.y + c.h / 2, w = 0, h = 0 } }))
            k.ui.tick()
        end
        touch(v:control("chapter-next"), v.dimen)
        eq(ui.page, 41, "one tap: the next chapter, " .. where)
        local bar = Undo.current()
        check(bar, "the way back is offered, " .. where)
        local box = bar.dimen
        for _n, c in ipairs(v.controls) do
            check(not box:intersectWith(Geom:new{ x = v.dimen.x + c.x, y = v.dimen.y + c.y, w = c.w, h = c.h }), "clear of " .. tostring(c.id) .. ", " .. where)
        end
        check(box.y >= 0 and box.y + box.h <= k.screen:getHeight(), "whole on the screen, " .. where)
        touch(v:control("chapter-next"), v.dimen)
        eq(ui.page, 63, "a second tap: the one after it, " .. where)
        eq(Undo.current(), nil, "and the bar is gone, " .. where)
        v:close()
        ui.page, Link.location_stack = 34, {}
        v = Nav.skim(ui.gotopage)
        touch(v:control("+10"), v.dimen)
        bar = Undo.current()
        touch({ x = 0, y = 0, w = bar.button.dimen.w, h = bar.button.dimen.h }, bar.button.dimen)
        eq(ui.page, 34, "back where it was, " .. where)
        check(not v.closed, "Skim stays, " .. where)
        touch(v:control("+1"), v.dimen)
        eq(ui.page, 35, "and goes on from there, " .. where)
        check(Undo.current(), "with a new way back, " .. where)
        v:close()
        -- Outside Skim the bar stands where it always did.
        Undo.dismiss()
        ui.page, Link.location_stack = 34, {}
        Nav.jump(ui, 97)
        k.ui.tick()
        local after = Undo.current().dimen
        Undo.dismiss()
        Undo.show{ button = "Back to p. 34", undo = function() end }
        eq(after.y, Undo.current().dimen.y, "the usual place after another jump, " .. where)
        Undo.dismiss()
        G_reader_settings:delSetting("skim_dialog_position")
        k.ui.reset()
    end
end

-- ── The start value of Chapters ─────────────────────────────────────────
for _i, land in ipairs({ false, true }) do
    local k, Nav = scene(land)
    package.loaded.fern_navigation = Nav
    local Menu = require("ui/widget/menu")
    local set = G_reader_settings
    local keys = { "items_per_page", "items_font_size", "toc_items_per_page", "toc_items_font_size", "fern_toc_items_start" }
    local function clean() for _n, key in ipairs(keys) do set:delSetting(key) end end
    local function row()
        local v = Nav.chapters(book().toc)
        local h = v:control("1:The Harbor").h
        k.ui.reset()
        return h
    end
    -- KOReader's own start, with Fern's note taken around it.
    local Toc = dofile(T.stock() .. "/frontend/apps/reader/modules/readertoc.lua")
    T.module("apps/reader/modules/readertoc", Toc)
    T.patch("2-fern-reading-lists")
    local function firstBook()
        return Toc:new{ ui = { menu = { registerToMainMenu = function() end },
            document = { canHaveAlternativeToc = function() return not land end } } }
    end
    local old_choice = "toc_items_with_dots"
    set:saveSetting(old_choice, true)
    local items = {}
    firstBook():addToMainMenu(items)
    check(items[old_choice] == nil, "Fern leaves the obsolete control out of the native menu")
    check(items.table_of_contents and items.toc_items_show_chapter_length, "Chapters and chapter length still register")
    eq(set:readSetting(old_choice), true, "menu registration leaves a saved choice alone")
    set:delSetting(old_choice)
    clean()
    local drawn = row()
    firstBook()
    eq(set:readSetting("toc_items_per_page"), 14, "KOReader saves 14 when the first book opens")
    eq(row(), drawn, "the row stays as drawn")
    set:saveSetting("toc_items_font_size", Menu.getItemFontSize(14))
    eq(row(), drawn, "with the font size its settings save too")
    clean()
    set:saveSetting("items_per_page", 8)
    set:saveSetting("items_font_size", 30)
    firstBook()
    eq(set:readSetting("toc_items_per_page"), 8, "the file browser's number is copied")
    eq(row(), drawn, "and is no choice")
    set:saveSetting("items_per_page", 12)
    set:delSetting("items_font_size")
    firstBook()
    eq(row(), drawn, "nor after the file browser's number changed")
    set:saveSetting("toc_items_per_page", 6)
    check(row() > drawn, "a number the reader chose counts")
    set:saveSetting("toc_items_per_page", 8)
    set:saveSetting("toc_items_font_size", 40)
    check(row() > drawn, "and so does a font size")
    clean()
end

-- ── The way in, and stock behind it ─────────────────────────────────────
do
    local k = scene()
    package.loaded.fern_navigation = nil
    local write = T.use("written-text")
    local stock = {}
    local function module(path, names)
        local class = {}
        for _i, name in ipairs(names) do class[name] = function() stock[#stock + 1] = name; return true end end
        T.module("apps/reader/modules/" .. path, class)
        return class
    end
    local Toc = module("readertoc", { "onShowToc" })
    local Goto = module("readergoto", { "onShowGotoDialog", "onShowSkimtoDialog" })
    module("readerpagemap", { "onShowPageList" })
    module("readerthumbnail", { "onShowBookMap", "onShowPageBrowser" })
    module("readersearch", { "onShowFindAllResults" })
    local Hand = module("readerhandmade", {})
    local saved
    local UI = k.ui.manager
    function Hand:addOrEditPageTocItem()
        local dialog
        dialog = { input = "The Pier", buttons = { { { text = "Cancel", callback = function() end },
            { text = "Save", callback = function() saved = dialog:getInputText() end } } }, onShowKeyboard = function() saved = "keyboard" end }
        UI:show(dialog)
        dialog:onShowKeyboard()
    end
    T.patch("2-fern-reading-lists")
    local ui = book()
    ui.toc.onShowToc = Toc.onShowToc
    ui.toc:onShowToc()
    eq(#stock, 0, "Chapters is Fern's")
    k.ui.reset()
    ui.gotopage.onShowSkimtoDialog = Goto.onShowSkimtoDialog
    ui.gotopage:onShowSkimtoDialog()
    eq(#stock, 0, "Skim is Fern's")
    k.ui.reset()
    -- A fault while Fern's page is built opens stock's.
    ui.toc.fillToc = function() error("broken") end
    ui.toc:onShowToc()
    eq(stock[1], "onShowToc", "a fault: stock's list")
    k.ui.reset()
    -- The chapter title window: stock's Save does the work, without its keyboard.
    Hand:addOrEditPageTocItem(34)
    local v = k.ui.windows()[1]
    check(v and v.controls, "the chapter title window is Fern's")
    eq(saved, nil, "stock's hidden dialog opens no keyboard")
    tap(v, "cancel")
    eq(saved, nil, "Cancel keeps the chapter")
    Hand:addOrEditPageTocItem(34)
    v = k.ui.windows()[1]
    write(v, "text", "The Long Pier")
    tap(v, "set")
    eq(saved, "The Long Pier", "Save hands the title to stock")
    k.ui.reset()
    G_reader_settings:saveSetting("kobo_reader_sheets_off", true)
    ui.toc:onShowToc()
    eq(#stock, 2, "off: stock's list")
end
T.finish()
