-- run-host:
-- covers: patches/2-fern-reading-annotations.lua
-- covers: patches/*.lua
-- covers: patches/kobo-menu-screens.lua patches/kobo-theme-menu.lua patches/KoboTheme.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- tier: everyday
-- Bookmarks, highlights and notes (2-fern-reading-annotations.lua).
-- Delete highlight, Delete note and the Book page's bookmark act at once and offer the shared Undo with
-- their own verb; Undo puts the same annotation back the way stock adds one. Without the Undo, or with
-- kobo_reader_sheets_off, stock's windows and questions stay. The marks pages themselves (the list, details,
-- the note editor, its drafts and Browse annotations) are tested in tests/phase9/k.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq

do
    local k = T.koreader()
    local ui, UIManager, settings = k.ui, k.ui.manager, k.settings
    local widgets = T.use("widgets")
    local offers = {}
    T.module("kobo_undo", { show = function(o) offers[#offers + 1] = o end })

    -- Minimal classes with an inherited new, as KOReader widgets have.
    local function class()
        local c = {}
        c.__index = c
        return setmetatable(c, { __index = { new = function(cls, o) return setmetatable(o or {}, cls) end } })
    end
    local TextViewer = class()
    T.module("ui/widget/textviewer", TextViewer)

    local ReaderBookmark = {}
    local made = {}
    function ReaderBookmark:showBookmarkDetails(item_or_index)
        local index = item_or_index
        local item = self.ui.annotation.annotations[index]
        made.viewer = TextViewer:new{ buttons_table = { {
            { text = "Remove bookmark", callback = function()
                UIManager:show({ text = "Remove this bookmark?", ok_callback = function()
                    table.remove(self.ui.annotation.annotations, index)
                    made.removed = item
                end })
            end },
            { text = "Edit note", callback = function() end },
        } } }
    end
    function ReaderBookmark:setBookmarkNote(index) made.input = index end
    function ReaderBookmark.getBookmarkType(item)
        if item.drawer then return item.note and "note" or "highlight" end
        return "bookmark"
    end
    T.module("apps/reader/modules/readerbookmark", ReaderBookmark)

    local M = T.patch("2-fern-reading-annotations")
    check(package.loaded.fern_reading_annotations == M, "module published")

    local events = {}
    local function newReader()
        local a1 = { drawer = "lighten", text = "shore", note = "a note", page = "/body/p[3]", pos0 = "/p[3].1", pos1 = "/p[3].6" }
        local a2 = { drawer = "underscore", text = "tide", page = "/body/p[4]", pos0 = "/p[4].1", pos1 = "/p[4].5" }
        local a3 = { page = 62 }
        local ui
        ui = {
            document = { file = "/books/sea.epub" },
            annotation = { annotations = { a1, a2, a3 } },
            handleEvent = function(_, ev) events[#events + 1] = ev end,
            view = { highlight = { note_mark = true }, footer = { maybeUpdateFooter = function() end } },
        }
        function ui.annotation:addItem(item)
            -- stock: insertion by position; the test re-inserts in page order
            local at = #self.annotations + 1
            for i, a in ipairs(self.annotations) do
                if tostring(a.page) > tostring(item.page) then at = i; break end
            end
            table.insert(self.annotations, at, item)
            return at
        end
        local bookmark = setmetatable({ ui = ui }, { __index = ReaderBookmark })
        bookmark.setDogearVisibility = function(self, page) made.dogear = page end
        bookmark.getCurrentPageNumber = function() return 62 end
        ui.bookmark = bookmark
        local hl = { ui = ui, dialog = { name = "reader" }, view = ui.view, pdf = {} }
        function hl:writePdfAnnotation(what) self.pdf[#self.pdf + 1] = what end
        function hl:deleteHighlight(index)
            self:writePdfAnnotation("delete")
            table.remove(ui.annotation.annotations, index)
        end
        ui.highlight = hl
        return ui, hl, a1, a2, a3
    end

    -- Delete highlight
    local reader, hl, a1, a2 = newReader()
    M.deleteHighlight(hl, 2)
    eq(#reader.annotation.annotations, 2, "highlight deleted at once")
    eq(#offers, 1, "Undo offered")
    eq(offers[1].text, "Highlight deleted", "the row's own verb")
    events = {}
    offers[1].undo()
    eq(reader.annotation.annotations[2], a2, "same annotation back in place")
    eq(hl.pdf[#hl.pdf], "save", "PDF save path, as stock adds")
    eq(events[1] and events[1].handler, "onAnnotationsModified", "annotations modified")
    eq(events[1].args[1].nb_highlights_added, 1, "counted as a highlight again")
    offers[1].undo()
    eq(#reader.annotation.annotations, 3, "a second undo adds nothing")

    -- Delete note
    offers, events = {}, {}
    reader, hl, a1 = newReader()
    M.deleteNote(hl, 1)
    check(a1.note == nil, "note deleted at once")
    eq(offers[1].text, "Note deleted", "note Undo text")
    eq(events[1].args[1].nb_notes_added, -1, "stock's note event")
    offers[1].undo()
    eq(a1.note, "a note", "note text back")
    eq(events[#events].args[1].nb_notes_added, 1, "counted as a note again")
    eq(hl.pdf[#hl.pdf], "content", "PDF content written back")

    -- A note written since the deletion is the reader's newest text: Undo leaves it alone.
    offers = {}
    M.deleteNote(hl, 1)
    a1.note = "a newer note"
    offers[1].undo()
    eq(a1.note, "a newer note", "Undo of Delete note keeps a note written since")

    -- Deleting an empty note offers nothing.
    offers = {}
    M.deleteNote(hl, 2)
    eq(#offers, 0, "no Undo when there was no note")

    ui.reset()
    local a3
    -- The panel's Book page uses the native toggle and restores the exact noted bookmark.
    local screens = T.patch("kobo-menu-screens")({
        kit = {}, Row = widgets.class(),
        tab = function(_, _, _, _, rows) return rows end,
        noteRow = function() end,
        groupRow = function(text) return { text = text } end,
    })
    ui.reset()
    offers = {}
    reader, hl, a1, a2, a3 = newReader()
    a3.note = "keep this note"
    function reader.bookmark:getDogearBookmarkIndex(page)
        for index, item in ipairs(reader.annotation.annotations) do
            if item.page == page and not item.drawer then return index end
        end
    end
    function reader.bookmark:isPageBookmarked()
        return self:getDogearBookmarkIndex(self:getCurrentPageNumber()) ~= nil
    end
    local dogear_region = { x = 10, y = 20, w = 30, h = 40 }
    reader.view.dialog = hl.dialog
    reader.view.dogear = { getRefreshRegion = function() return dogear_region end }
    local native_taps = 0
    function reader.bookmark:onToggleBookmark()
        native_taps = native_taps + 1
        local index = self:getDogearBookmarkIndex(self:getCurrentPageNumber())
        if index then table.remove(reader.annotation.annotations, index)
        else reader.annotation:addItem({ page = self:getCurrentPageNumber() }) end
        self:setDogearVisibility(self:getCurrentPageNumber())
    end
    local tabs = screens.reader(reader)(function() end, function() end, "kopt", function() return {} end)
    local row
    for _, entry in pairs(tabs[1]) do
        if entry.text == "Bookmark this page" then row = entry break end
    end
    assert(row, "Book has Bookmark this page")
    local panel = { show_parent = { name = "panel" }, repaints = 0, updateItems = function(m) m.repaints = m.repaints + 1 end }
    UIManager:show(panel.show_parent)
    eq(row.checked_func(), true, "Book page shows the bookmark")
    row.callback(panel)
    eq(native_taps, 1, "Book page calls the native toggle")
    eq(row.checked_func(), false, "Book page clears the check immediately")
    eq(offers[1] and offers[1].text, "Bookmark removed", "Book page removal offers Undo")
    local before_undo = #ui.refreshes
    if offers[1] then offers[1].undo() end
    eq(#ui.refreshes, before_undo + 1, "bookmark Undo requests one reader refresh")
    local refresh = ui.refreshes[#ui.refreshes]
    local mode, region
    if type(refresh.mode) == "function" then mode, region = refresh.mode() end
    eq(refresh.widget, reader.view.dialog, "bookmark Undo targets the reader")
    eq(mode, "ui", "bookmark Undo uses the native dog-ear refresh mode")
    eq(region, dogear_region, "bookmark Undo refreshes only the dog-ear region")
    eq(row.checked_func(), true, "Undo restores the row check")
    eq(reader.annotation.annotations[3], a3, "Undo restores the same Book page bookmark")
    eq(reader.annotation.annotations[3] and reader.annotation.annotations[3].note, "keep this note", "Undo restores the note")
    eq(panel.repaints, 1, "Undo refreshes the open panel")
    row.callback(panel)
    row.callback(panel)
    eq(native_taps, 3, "adding a bookmark still runs the native toggle")
    eq(#offers, 2, "only deletions offer Undo")

    -- Without the Undo, stock's confirmation stays.
    local undo = package.loaded.kobo_undo
    package.loaded.kobo_undo = nil -- and no KoboUndo.lua in the scene's data folder
    ui.reset()
    made = {}
    reader = newReader()
    reader.bookmark:showBookmarkDetails(3)
    made.viewer.buttons_table[1][1].callback()
    eq(#ui.windows(), 1, "no Undo: stock confirmation")
    package.loaded.kobo_undo = undo

    -- Note drafts: one key per annotation.
    reader = newReader()
    local list = reader.annotation.annotations
    local k1 = M.noteKey(reader, list[1])
    check(type(k1) == "string" and k1:find("/books/sea.epub", 1, true), "draft key names the book")
    check(k1 ~= M.noteKey(reader, list[2]), "two highlights, two drafts")
    eq(M.noteKey(reader, list[1]), k1, "same highlight, same draft")
    list[2].pos0 = list[1].pos0
    check(M.noteKey(reader, list[2]) ~= k1, "two highlights that start at the same word, two drafts")

    -- Off: stock behavior.
    settings.kobo_reader_sheets_off = true
    offers = {}
    reader, hl = newReader()
    M.deleteHighlight(hl, 1)
    eq(#offers, 0, "off: no Undo")
    reader.bookmark:setBookmarkNote(1)
    eq(made.input, 1, "off: stock's note editor")
end
T.finish()
