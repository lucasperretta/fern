-- run-host:
-- covers: patches/FernMarks.lua patches/2-fern-reading-annotations.lua patches/FernNavigation.lua
-- covers: patches/FernNumber.lua
-- covers: patches/FernWindow.lua
-- covers: patches/2-fern-dialogs-quiet.lua patches/KoboUndo.lua
-- tier: everyday
-- Bookmarks & highlights, a mark's details, the note editor and Browse annotations (FernMarks.lua), entered
-- through stock's own methods (2-fern-reading-annotations.lua). What matters most: a mark or a note goes only
-- where the reader said, Undo puts the same one back, a draft outlives everything but Save and Discard draft,
-- and a mark in another book is changed in that book's own file.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
-- A tap on a control that has to be there.
local function tap(view, id, held)
    check(view:control(id), "a control " .. tostring(id))
    return view:activate(id, held)
end

local k, UI, write, Marks, M, offers
local function scene(land)
    k = T.koreader{ ui = "stock", width = land and 1680 or 1264, height = land and 1264 or 1680, color = true }
    UI = k.ui.manager
    local widgets = T.use("widgets")
    write = T.use("written-text")
    local Theme = T.patch("KoboTheme")
    Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
    -- The Undo bar itself has its own tests: here it is the text and the way back.
    offers = {}
    T.module("kobo_undo", { show = function(o) offers[#offers + 1] = o; return {} end, dismiss = function() end })
    -- Stock's marks code, as far as the pages call it. Its start is the real one.
    T.module("ui/widget/bookmarkbrowser", { show = function(b) b.stock = true end, showSourceDialog = function() end })
    T.module("ui/widget/textviewer", {})
    local Stock = dofile(T.stock() .. "/frontend/apps/reader/modules/readerbookmark.lua")
    local Bookmark, Highlight = { init = Stock.init, addToMainMenu = Stock.addToMainMenu,
        genShowInItemsMenuItems = Stock.genShowInItemsMenuItems, genSortByMenuItems = Stock.genSortByMenuItems }, { highlight_colors = { { "Yellow", "yellow" }, { "Green", "green" } } }
    function Bookmark.getBookmarkType(item) return item.drawer and (item.note and "note" or "highlight") or "bookmark" end
    function Bookmark:onShowBookmark() self.stock = "list" end
    function Bookmark:onSearchBookmark() self.stock = "search" end
    function Bookmark:showBookmarkDetails() self.stock = "details" end
    function Bookmark:setBookmarkNote() self.stock = "note" end
    function Bookmark:editHighlightedText() self.stock = "text" end
    function Bookmark:getCurrentPageNumber() return 9 end
    function Bookmark:getBookmarkPageNumber(item) return item.page end
    function Bookmark:getBookmarkPageString(page) return tostring(page) end
    function Bookmark:getLatestBookmark() return self.ui.annotation.annotations[1] end
    function Bookmark:setDogearVisibility() end
    function Bookmark:gotoBookmark(page) self.ui.went = page end
    function Bookmark:removeItemByIndex(i) table.remove(self.ui.annotation.annotations, i) end
    function Bookmark:removeItem(_item, i) self:removeItemByIndex(i) end
    function Bookmark:setHighlightedText(i, text, done)
        local item = self.ui.annotation.annotations[i]
        item.text, item.text_edited = text or "stock text", text and true or nil
        done()
    end
    function Highlight:showHighlightNoteOrDialog() self.stock = "note" end
    function Highlight:writePdfAnnotation() end
    T.module("apps/reader/modules/readerbookmark", Bookmark)
    T.module("apps/reader/modules/readerhighlight", Highlight)
    T.patch("2-fern-dialogs-quiet")
    M = T.patch("2-fern-reading-annotations")
    Marks = assert(M.marks, "FernMarks loads")
end

local function book()
    local list = {
        { page = 3, chapter = "The Pier", drawer = "lighten", color = "yellow", text = "a single lamp", note = "low tide", pos0 = "a", pos1 = "b", datetime = "2026-12-01 10:00:00" },
        { page = 8, chapter = "The Pier", datetime = "2026-12-02 10:00:00" },
        { page = 12, chapter = "The Ninth Marker", drawer = "underscore", color = "green", text = "a brass key", pos0 = "c", pos1 = "d", datetime = "2026-12-03 10:00:00" },
    }
    local ui = { doc_props = { display_title = "The Quiet Sea" }, dialog = {}, document = { file = "/books/quiet-sea.epub", configurable = {} } }
    ui.counted = 0
    function ui:handleEvent(e)
        if e.handler == "onAnnotationsModified" then ui.counted = ui.counted + (e.args[1].nb_notes_added or 0) end
    end
    ui.link = { addCurrentLocationToStack = function() ui.remembered = true end }
    ui.annotation = { annotations = list, addItem = function(a, item)
        local at = #a.annotations + 1
        for i, other in ipairs(a.annotations) do if other.page > item.page then at = i break end end
        table.insert(a.annotations, at, item)
        return at
    end }
    ui.bookmark = setmetatable({ ui = ui }, { __index = require("apps/reader/modules/readerbookmark") })
    ui.highlight = setmetatable({ ui = ui }, { __index = require("apps/reader/modules/readerhighlight") })
    return ui, list
end
local function top() local w = k.ui.windows(); return w[#w] end
local function ids(list) local t = {} for i, m in ipairs(list:hits()) do t[i] = m.item.page end return table.concat(t, " ") end

for _i, land in ipairs({ false, true }) do
    scene(land)
    local ui, list = book()
    local one, two, three = list[1], list[2], list[3]

    -- The list opens from stock's method, with a row for each mark. A tap opens its details and moves nothing.
    ui.bookmark:onShowBookmark()
    eq(ui.bookmark.stock, nil, "the list is Fern's")
    local page = top()
    local l = Marks.open(ui)
    page:close()
    eq(ids(l), "3 8 12", "every mark, in the book's order")
    for _j, m in ipairs(l:all()) do check(l.view:control(m.id), "a row for the mark on page " .. m.page) end
    tap(l.view, l:all()[1].id)
    eq(ui.went, nil, "a tap opens the details, not the page")
    top():onPageForward()
    tap(top(), "go")
    eq(ui.went, 8, "Go to bookmark opens the mark that shows")
    check(ui.remembered, "with a way back")
    k.ui.reset()

    -- Tabs, filters and search narrow the list; Reset all filters gives it all back.
    l = Marks.open(ui)
    tap(l.view, "segment:note")
    eq(ids(l), "3", "Notes")
    tap(l.view, "segment:highlight")
    eq(ids(l), "3 12", "Highlights hold those with a note too")
    tap(l.view, "segment:bookmark")
    eq(ids(l), "8", "Bookmarks")
    tap(l.view, "segment:all")
    tap(l.view, "filter")
    tap(top(), "chip:color:green")
    eq(ids(l), "12", "one color")
    tap(top(), "reset")
    eq(ids(l), "3 8 12", "Reset all filters")
    top():onBack()
    tap(l.view, "search")
    write(top(), "query", "TIDE")
    tap(top(), "find")
    eq(ids(l), "3", "a search reads the notes too")
    tap(l.view, "search")
    write(top(), "query", "zebra")
    tap(top(), "cancel")
    eq(ids(l), "3", "Cancel keeps the search before")
    l:reset()
    l:refresh()

    -- One mark removed at once; Undo puts the same one back in its place. A second Undo adds nothing.
    l:remove({ l:all()[1] })
    eq(#list, 2, "removed at once")
    eq(offers[#offers].text, "Highlight deleted", "the bar says what went")
    offers[#offers].undo()
    offers[#offers].undo()
    check(#list == 3 and list[1] == one and one.note == "low tide", "Undo: the same mark, its note too")
    -- Only the note's text.
    ui.counted = 0
    l:remove({ l:all()[1] }, true)
    check(#list == 3 and one.note == nil, "only the note goes")
    eq(offers[#offers].text, "Note deleted", "the bar says so")
    eq(ui.counted, -1, "counted as stock counts it")
    offers[#offers].undo()
    eq(one.note, "low tide", "Undo: the note is back")
    -- A note written since the deletion is newer than what Undo has.
    l:remove({ l:all()[1] }, true)
    one.note = "newer"
    offers[#offers].undo()
    eq(one.note, "newer", "Undo leaves a newer note alone")
    one.note = "low tide"

    -- Several: Remove asks what, Cancel and Back remove nothing, one Undo brings all back.
    tap(l.view, "select")
    check(l.view:control("remove"), "selecting")
    tap(l.view, "remove")
    eq(#k.ui.windows(), 1, "nothing selected, nothing asked")
    tap(l.view, l:all()[1].id)
    tap(l.view, l:all()[2].id)
    tap(l.view, "remove")
    tap(top(), "cancel")
    eq(#list, 3, "Cancel removes nothing")
    tap(l.view, "remove")
    tap(top(), "marks")
    check(#list == 1 and list[1] == three, "the two selected go, the other stays")
    eq(offers[#offers].text, "2 marks removed", "the bar counts them")
    offers[#offers].undo()
    check(list[1] == one and list[2] == two and list[3] == three, "Undo: both back in place")
    tap(l.view, "select")
    l.view:onBack()
    check(not l.view.closed and not l.pick, "Back leaves the selection, not the list")
    -- While a selection is being extended the marks around it are counted by place: none may go.
    ui.highlight.select_mode = true
    tap(l.view, "select")
    tap(l.view, l:all()[1].id)
    tap(l.view, "remove")
    eq(#k.ui.windows(), 1, "nothing goes while a selection is extended")
    ui.highlight.select_mode = nil
    k.ui.reset()

    -- Another book opened meanwhile: Undo does not write into it.
    l = Marks.open(ui)
    l:remove({ l:all()[3] })
    local other = {}
    ui.annotation.annotations = other
    offers[#offers].undo()
    eq(#other, 0, "Undo does not touch another book")
    ui.annotation.annotations = list
    table.insert(list, three)
    k.ui.reset()

    -- ── A note and its draft ────────────────────────────────────────────
    local function edit(i, handed, new) ui.bookmark:setBookmarkNote(i, new, handed); return top() end
    local v = edit(1)
    eq(v:text("note"), "low tide", "the saved note")
    write(v, "note", "low tide, at six")
    tap(v, "cancel")
    eq(one.note, "low tide", "Cancel saves nothing")
    v = edit(1)
    eq(v:text("note"), "low tide, at six", "the draft is back")
    v:onGesture{ ges = "tap", pos = { x = 0, y = 0 } }
    if not v.closed then v:onBack() end -- the first tap outside only closed the keyboard
    -- The same text on another mark is another note.
    v = edit(3)
    eq(v:text("note"), "", "a draft stays with its mark")
    tap(v, "cancel")
    -- A translation joins the draft. Cancel leaves the earlier draft, unless it was edited.
    v = edit(1, "marea baja")
    eq(v:text("note"), "low tide, at six\n\nmarea baja", "the draft, a blank line, the translation")
    tap(v, "cancel")
    v = edit(1)
    eq(v:text("note"), "low tide, at six", "Cancel: the draft from before")
    tap(v, "cancel")
    v = edit(1, "marea baja")
    write(v, "note", "low tide, at six\n\nmarea")
    tap(v, "cancel")
    v = edit(1)
    eq(v:text("note"), "low tide, at six\n\nmarea", "an edited translation is the draft")
    -- Discard draft goes back to the saved note, and keeps the editor.
    tap(v, "discard")
    eq(v:text("note"), "low tide", "Discard draft: the saved note")
    check(not v.closed, "the editor stays")
    tap(v, "cancel")
    v = edit(1)
    eq(v:text("note"), "low tide", "no draft left")
    -- An emptied note reopens empty; Save drops the draft.
    write(v, "note", "")
    tap(v, "cancel")
    v = edit(1)
    eq(v:text("note"), "", "an emptied note reopens empty")
    write(v, "note", "high tide")
    tap(v, "save")
    eq(one.note, "high tide", "Save writes the note")
    v = edit(1)
    eq(v:text("note"), "high tide", "and no draft is left")
    -- An empty note saved is a note deleted: Undo has the old one.
    write(v, "note", " ")
    tap(v, "save")
    eq(one.note, nil, "an empty note is no note")
    offers[#offers].undo()
    eq(one.note, "high tide", "Undo: the note is back")
    k.ui.reset()
    -- "Add note" on a new passage, given up: the highlight goes, the draft waits for the same passage.
    v = edit(3, nil, true)
    write(v, "note", "a thought")
    tap(v, "cancel")
    eq(#list, 2, "the new highlight goes with Cancel")
    table.insert(list, three)
    v = edit(3)
    eq(v:text("note"), "a thought", "the same passage finds its draft")
    tap(v, "discard")
    tap(v, "cancel")

    -- Translate from the note: what was typed comes back, with or without a translation.
    local online, answer = false, nil
    T.module("ui/network/manager", { isOnline = function() return online end, willRerunWhenOnline = function() return false end })
    T.module("ui/translator", { getTargetLanguage = function() return "es" end, getSourceLanguage = function() return "en" end,
        getLanguageName = function(_, code) return code end, loadPage = function() end })
    T.module("ui/trapper", { wrap = function(_, f) f() end, dismissableRunInSubprocess = function() return true, answer end })
    v = edit(1)
    write(v, "note", "high tide?")
    tap(v, "translate")
    check(v.closed and top():control("retry"), "no connection: said, with Retry")
    tap(top(), "back")
    eq(top():text("note"), "high tide?", "Back to note: what was typed")
    online = true
    tap(top(), "translate")
    check(top():control("retry"), "no translation: said, with Retry")
    answer = { { { "una sola lámpara" } }, nil, "en" }
    tap(top(), "retry")
    tap(top(), "add")
    eq(top():text("note"), "high tide?\n\nuna sola lámpara", "Add to note")
    eq(one.note, "high tide", "nothing is saved yet")
    tap(top(), "save")
    eq(one.note, "high tide?\n\nuna sola lámpara", "Save")
    k.ui.reset()

    -- Edit text: stock's method saves it, an empty text is refused.
    ui.bookmark:editHighlightedText(3)
    v = top()
    write(v, "note", "  ")
    tap(v, "save")
    check(not v.closed, "a highlight needs its text")
    write(v, "note", "a brass key, folded")
    tap(v, "save")
    eq(three.text, "a brass key, folded", "the text is changed")
    k.ui.reset()
end

-- A long preview must leave both the footer and the Undo bar clear.
for _, land in ipairs({ true, false }) do
    scene(land)
    local ui, marks = book()
    local text = ("An invented passage with a little more text than can be shown. "):rep(49)
    marks[1].text, marks[1].note = text, text
    ui.annotation.annotations = { marks[1] }
    G_reader_settings:saveSetting("bookmarks_items_max_lines", 10)
    for _, size in ipairs({ false, 42 }) do
        G_reader_settings:saveSetting("bookmarks_items_font_size", size or nil)
        local list = Marks.open(ui)
        local v = list.view
        local function press(id)
            local button = assert(v:control(id))
            local row = assert(v:control(list:all()[1].id))
            check(row.y + row.h <= button.y, "the preview ends above " .. id)
            v:onGesture{ ges = "tap", pos = { x = v.dimen.x + button.x + button.w / 2,
                y = v.dimen.y + button.y + button.h / 2 } }
        end
        press("search")
        check(top().inputs and top().inputs.query, "a tap on Search opens the search field")
        k.ui.reset()
        list = Marks.open(ui)
        v = list.view
        press("select")
        check(list.pick, "a tap on Select selects marks")
        list.bar = { dimen = { y = 980 } }
        list:refresh()
        local row = assert(v:control(list:all()[1].id))
        check(row.y + row.h <= 968, "space for Undo")
        k.ui.reset()
    end
end

-- ── What every install has saved ────────────────────────────────────────
-- Texts laid out or measured, and their bytes, since the last call.
local function layouts()
    local Box, Text = require("ui/widget/textboxwidget"), require("ui/widget/textwidget")
    local n, bytes = 0, 0
    for _i, class in ipairs({ Box, Text }) do
        local new = class.new
        class.new = function(c, o)
            n, bytes = n + 1, bytes + #o.text
            return new(c, o)
        end
    end
    return function()
        local a, b = n, bytes
        n, bytes = 0, 0
        return a, b
    end
end
do
    scene()
    local long = ("The keeper counted every boat that never came back. "):rep(40)
    local ui, list = book()
    list[1].text, list[1].note = long, long
    local function rowHeight()
        local l = Marks.open(ui)
        local h = l.view:control(l:all()[1].id).h
        k.ui.reset()
        return h
    end
    local registered = {}
    ui.bookmark:addToMainMenu(registered)
    local options = registered.bookmarks_settings.sub_item_table
    eq(#options, 7, "line limit, count, font, sorting and three export and import actions")
    eq(options[4].sub_item_table[3].text, "Reverse sorting")
    local returned = 0
    local panel = {ui=ui}
    local page = assert(package.loaded.fern_panel_pages.marks)
    page.open(panel, function() returned = returned + 1 end)
    k.ui.windows()[#k.ui.windows()]:onBack()
    eq(returned, 1)
    function panel:closeMenu() self.closed = true end
    page.open(panel, function() returned = returned + 1 end)
    local view = k.ui.windows()[#k.ui.windows()]
    tap(view, Marks.list(Marks.book(ui)):all()[1].id)
    tap(k.ui.windows()[#k.ui.windows()], "go")
    check(panel.closed and ui.went, "a jump leaves the panel")
    eq(returned, 1)
    k.ui.reset()
    local drawn = rowHeight()
    -- ReaderBookmark:init saves 14 as soon as a book opens, and its settings menu the font size for it.
    local Menu = require("ui/widget/menu")
    G_reader_settings:saveSetting("bookmarks_items_per_page", 14)
    eq(rowHeight(), drawn, "the saved start value keeps two lines of text and two of the note")
    G_reader_settings:saveSetting("bookmarks_items_font_size", Menu.getItemFontSize(14))
    eq(rowHeight(), drawn, "and so does the font size saved for it")
    G_reader_settings:saveSetting("items_per_page", 18)
    G_reader_settings:saveSetting("items_font_size", 20)
    G_reader_settings:saveSetting("bookmarks_items_per_page", 18)
    G_reader_settings:saveSetting("bookmarks_items_font_size", 20)
    eq(rowHeight(), drawn, "the file browser's own values are a start value too")
    G_reader_settings:saveSetting("bookmarks_items_per_page", 24)
    check(rowHeight() < drawn, "a number the reader chose makes the rows smaller")
    G_reader_settings:saveSetting("bookmarks_items_max_lines", 4)
    check(rowHeight() > drawn, "and so do the lines the reader chose")
    for _i, key in ipairs({ "items_per_page", "items_font_size", "bookmarks_items_font_size", "bookmarks_items_max_lines" }) do G_reader_settings:delSetting(key) end

    -- The first book copies the file browser's number, which changes later. With the note Fern takes then,
    -- only another number is the reader's.
    local set, Stock = G_reader_settings, require("apps/reader/modules/readerbookmark")
    local function firstBook() Stock.init(setmetatable({ ui = { menu = { registerToMainMenu = function() end } } }, { __index = Stock })) end
    set:delSetting("bookmarks_items_per_page")
    set:saveSetting("items_per_page", 20)
    set:saveSetting("items_font_size", 30)
    firstBook()
    eq(set:readSetting("bookmarks_items_per_page"), 20, "KOReader copies the file browser's number")
    eq(set:readSetting("bookmarks_items_font_size"), 30, "and its font size")
    eq(rowHeight(), drawn, "20 when the first book opened")
    set:saveSetting("items_per_page", 12)
    set:delSetting("items_font_size")
    firstBook()
    eq(rowHeight(), drawn, "and 12 in the file browser later")
    set:saveSetting("bookmarks_items_per_page", 24)
    check(rowHeight() < drawn, "the reader's 24 for the marks list still counts")
    set:saveSetting("bookmarks_items_per_page", 12)
    check(rowHeight() ~= drawn, "and so does the number the file browser has now")
    -- Saved before Fern took the note: the two can't be told apart, and the number counts as before.
    set:delSetting("fern_bookmarks_items_start")
    set:delSetting("bookmarks_items_font_size")
    set:saveSetting("bookmarks_items_per_page", 20)
    check(rowHeight() < drawn, "an older 20 without a note is taken as chosen")
    for _i, key in ipairs({ "items_per_page", "bookmarks_items_per_page" }) do set:delSetting(key) end

    -- A thousand long marks, with the start value and with every number of lines.
    G_reader_settings:saveSetting("bookmarks_items_per_page", 14)
    local many = {}
    for i = 1, 1000 do
        many[i] = { page = i, drawer = "lighten", color = "yellow", text = i .. " " .. long, note = long .. i, pos0 = "a" .. i, pos1 = "b" .. i, datetime = "2026-12-01 10:00:00" }
    end
    ui.annotation.annotations = many
    local asked = layouts()
    for _i, lines in ipairs({ false, 1, 3, 6 }) do
        G_reader_settings:saveSetting("bookmarks_items_max_lines", lines or nil)
        asked()
        local l = Marks.open(ui)
        local n, bytes = asked()
        check(n < 150, ("%s lines: %d texts for the first page of 1,000 marks"):format(lines or "no", n))
        check(bytes < 60000, ("%s lines: %d bytes laid out"):format(lines or "no", bytes))
        l:remove({ l:all()[1] })
        n = asked()
        check(n < 150, ("%s lines: %d texts after a removal"):format(lines or "no", n))
        k.ui.reset()
    end
    G_reader_settings:delSetting("bookmarks_items_max_lines")
    -- Marks whose length has to be measured keep what was measured.
    for i, item in ipairs(many) do item.text, item.note = ("The keeper counted every boat again, "):rep(2) .. i, nil end
    local l = Marks.open(ui)
    asked()
    l:remove({ l:all()[1] })
    check(asked() < 100, "a removal measures no other mark again")
    many[5].text = "a lamp"
    l:refresh(true)
    check(l.view:control(l:all()[5].id).h < l.view:control(l:all()[4].id).h, "a changed text is measured again")
    k.ui.reset()
    -- One long mark by itself.
    l = Marks.open(ui)
    many[5].text = long:rep(20)
    asked()
    l:details(l:all()[5])
    local _n, bytes = asked()
    check(bytes < 30000, "its window lays out only what it shows: " .. bytes)
end

-- ── A note as it was written ────────────────────────────────────────────
do
    scene()
    local ui, list = book()
    local copied
    require("device").hasClipboard = function() return true end
    require("device").input.setClipboardText = function(text) copied = text end
    for _i, note in ipairs({ "* lamp\n* rope\n\n* rope\n* rope", "# Tide\nlow", "[1] see page 8", "<b>not a tag</b>" }) do
        list[1].note, copied = note, nil
        ui.highlight:showHighlightNoteOrDialog(1)
        local seen = {}
        for _j, item in ipairs(top().items) do seen[#seen + 1] = item.widget and item.widget.text end
        local shown = "\0" .. table.concat(seen, "\0") .. "\0"
        for line in note:gmatch("[^\n]+") do check(shown:find("\0" .. line .. "\0", 1, true), "shows the line " .. line) end
        tap(top(), "copy")
        eq(copied, note, "Copy keeps its breaks and signs")
        k.ui.reset()
    end
    -- The empty line stays, and so does a line that comes twice.
    local rows = Marks.readAll{ note = "rope\nrope\n\nrope" }
    local placed, last = 0, nil
    for _i, item in ipairs(rows.items) do
        if item.widget and item.widget.text == "rope" then
            if last then placed = math.max(placed, item.y - last) end
            last = item.y
        end
    end
    check(placed > 100, "an empty line shows as a gap: " .. placed)
    local n = 0
    for _i, item in ipairs(rows.items) do if item.widget and item.widget.text == "rope" then n = n + 1 end end
    eq(n, 3, "the same line three times")
    k.ui.reset()
    -- Formatting another program declared is still read as text.
    package.loaded.kobo_reader_sheets = { notePreview = function() return "plain" end }
    list[1].note, list[1].note_format = "<p>tide</p>", "html"
    ui.highlight:showHighlightNoteOrDialog(1)
    tap(top(), "copy")
    eq(copied, "plain", "a note another program saved as HTML")
    package.loaded.kobo_reader_sheets = nil
    k.ui.reset()
end

-- ── Stock behind it ─────────────────────────────────────────────────────
do
    scene()
    local ui = book()
    ui.highlight:showHighlightNoteOrDialog(3)
    eq(ui.highlight.stock, "note", "a highlight without a note keeps stock's sheet")
    ui.highlight.stock = nil
    ui.highlight:showHighlightNoteOrDialog(1)
    check(ui.highlight.stock == nil and top().controls, "a note opens in full")
    k.ui.reset()
    local kept = package.loaded.kobo_undo
    package.loaded.kobo_undo = nil
    ui.bookmark:onShowBookmark()
    eq(ui.bookmark.stock, "list", "without the Undo: stock's list, with its questions")
    package.loaded.kobo_undo = kept
    G_reader_settings:saveSetting("kobo_reader_sheets_off", true)
    ui.bookmark:setBookmarkNote(1)
    eq(ui.bookmark.stock, "note", "off: stock's note editor")
end

-- ── Browse annotations ──────────────────────────────────────────────────
do
    scene()
    -- Each book's settings file, as another program may have changed it meanwhile.
    local files, fails = {}, {}
    local function copy(item) local c = {} for key, value in pairs(item) do c[key] = value end return c end
    local function readBack(file)
        local list = {}
        for i, item in ipairs(files[file]) do list[i] = copy(item) end
        return list
    end
    T.module("docsettings", { open = function(_, file)
        local data = readBack(file)
        return { readSetting = function() return data end, saveSetting = function(_, _key, value) data = value end,
            flush = function()
                if fails[file] then return nil end
                files[file] = data
                return "/sdr"
            end }
    end })
    local marked = {}
    T.module("ui/widget/booklist", { setBookInfoCacheProperty = function(file, _key, value) marked[file] = value end })
    local function mark(page, note) return { pageno = page, page = "x" .. page, pos0 = "a" .. page, pos1 = "b" .. page, drawer = "lighten", color = "yellow",
        text = "text " .. page, note = note, datetime = ("2026-12-01 10:%02d:00"):format(page) } end
    files["/books/a.epub"] = { mark(1, "one"), mark(2) }
    files["/books/b.epub"] = { mark(1, "two") } -- the same page, time and passage as in the first book
    local ui = { doc_props = {}, highlight = { highlight_colors = { { "Yellow", "yellow" } } } }
    local opened
    function ui:openFile(file, _a, _b, _c, after)
        opened = file
        if after then after({ link = { addCurrentLocationToStack = function() end }, bookmark = { gotoBookmark = function(_, page) opened = opened .. "@" .. page end } }) end
    end
    local function browse()
        local browser = { source_key = "history", getBookList = function()
            return { { file = "/books/a.epub", enabled = true, doc_props = { display_title = "The Quiet Sea" }, annotations = readBack("/books/a.epub") },
                { file = "/books/b.epub", enabled = true, doc_props = { display_title = "The Paper Garden" }, annotations = readBack("/books/b.epub") } }
        end }
        return Marks.browse(browser, {}, ui)
    end
    local l = browse()
    eq(#l:hits(), 3, "the marks of both books")
    -- Count actual book reads while building headings, independently of timing.
    local function headings(kind, expected)
        local hits, reads = l:hits(kind), 0
        local sample = {}
        for i, m in ipairs(hits) do
            sample[i] = setmetatable({}, { __index = function(_, field)
                if field == "book" then reads = reads + 1 end
                return m[field]
            end })
        end
        local view = { section = function(_, _, _, _, o) return o.value end }
        eq(l.src.head(l, view, hits[1], sample), expected, "count the visible marks in the first book")
        eq(l.src.head(l, view, hits[#hits], sample), "1", "the second book has one mark")
        check(reads <= #hits, "headings share one pass over the filtered marks")
    end
    headings("all", "2")
    headings("note", "1")
    -- A mark added to that book since the list opened stays.
    table.insert(files["/books/a.epub"], mark(9))
    l:remove({ l:all()[1] })
    eq(#files["/books/a.epub"], 2, "removed from its own book")
    eq(files["/books/a.epub"][2].pageno, 9, "a mark written meanwhile stays")
    eq(#files["/books/b.epub"], 1, "the twin in the other book stays")
    offers[#offers].undo()
    eq(files["/books/a.epub"][1].note, "one", "Undo: back in its place, with its note")
    eq(#files["/books/a.epub"], 3, "and only once")
    offers[#offers].undo()
    eq(#files["/books/a.epub"], 3, "a second Undo adds nothing")
    -- Only its note, and a note written there since is newer than what Undo has.
    l:remove({ l:all()[1] }, true)
    check(#files["/books/a.epub"] == 3 and files["/books/a.epub"][1].note == nil, "only the note goes")
    files["/books/a.epub"][1].note = "newer"
    offers[#offers].undo()
    eq(files["/books/a.epub"][1].note, "newer", "Undo leaves a newer note alone")
    files["/books/a.epub"][1].note = "one"
    l:refresh(true)
    -- Every mark of a book: Home learns that it has none, and again that it has.
    l:remove({ l:all()[#l:all()] })
    eq(marked["/books/b.epub"], false, "the book has no marks now")
    offers[#offers].undo()
    eq(marked["/books/b.epub"], true, "Undo: it has them again")
    -- One of two books cannot be written: nothing is lost, and the reader is told.
    fails["/books/b.epub"] = true
    local before = #offers
    l:remove(l:hits())
    eq(#offers, before, "no Undo for what did not happen")
    eq(#files["/books/a.epub"], 3, "the first book has its marks back")
    eq(#files["/books/b.epub"], 1, "the second one never lost them")
    eq(#k.ui.windows(), 2, "a notice says so")
    k.ui.reset()
    fails = {}
    -- The start value keeps two lines and two lines here as well.
    files["/books/b.epub"][1].text = ("a single lamp on the pier "):rep(20)
    local function height()
        local list_ = browse()
        local h = list_.view:control(list_:all()[4].id).h
        k.ui.reset()
        return h
    end
    local drawn = height()
    G_reader_settings:saveSetting("bookmarks_items_per_page", 14)
    eq(height(), drawn, "Browse annotations with the saved start value")
    G_reader_settings:delSetting("bookmarks_items_per_page")
    files["/books/b.epub"][1].text = "text 1"
    -- A highlight written into a closed PDF stays in that file: the question says so, and only then.
    local function asks(settings, item, o)
        o = o or {}
        local pdf = { file = o.file or "/books/map.pdf", is_deleted = o.gone, enabled = true, doc_props = { display_title = "The Map" }, annotations = { item, o.second },
            doc_settings = { readSetting = function(_, key) return settings[key] end } }
        ui.document = o.open and { file = pdf.file } or nil
        local list_ = Marks.browse({ source_key = "history", getBookList = function() return { pdf } end }, {}, ui)
        local said = {}
        local Box = require("ui/widget/textboxwidget")
        local new = Box.new
        list_:askRemove(list_:all())
        Box.new = function(c, spec) said[#said + 1] = spec.text; return new(c, spec) end
        top():refresh()
        Box.new = new
        k.ui.reset()
        ui.document = nil
        return table.concat(said, "\n"):find("visible", 1, true) ~= nil
    end
    local on = { highlight_write_into_pdf = true }
    check(asks(on, mark(1)), "written into the PDF: it stays visible there")
    check(asks(on, mark(1, "a note"), { second = mark(2) }), "two of them")
    check(not asks({}, mark(1)), "never written into the PDF")
    check(not asks({ highlight_write_into_pdf = false }, mark(1)), "writing is off")
    check(not asks(on, { pageno = 3, page = "x3", datetime = "2026-12-01 10:00:00" }), "a bookmark is never written into it")
    check(not asks(on, mark(1), { gone = true }), "the PDF is gone")
    check(not asks(on, mark(1), { open = true }), "the open PDF is changed with the mark")
    -- View in book opens the right one at the mark.
    l = browse()
    l:details(l:all()[4])
    tap(top(), "go")
    eq(opened, "/books/b.epub@x1", "View in book")
    k.ui.reset()
    -- Books left out of the list, and the filter kept for the next time.
    l = browse()
    tap(l.view, "filter")
    tap(top(), "books")
    tap(top(), "book:1")
    eq(#l:hits(), 1, "one book left out")
    tap(top(), "show")
    l:reset()
    tap(l.view, "segment:note")
    l.view:onBack()
    eq(browse().kind, "note", "the tab is kept, as stock keeps its filter")
end
T.finish()
