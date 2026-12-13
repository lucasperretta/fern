-- run-host: {patches}/2-fern-reading-annotations.lua {patches}/kobo-menu-screens.lua
-- Host test for patches/2-fern-reading-annotations.lua (no KOReader frontend).
-- Delete highlight, Delete note and Remove bookmark act at once and offer the
-- shared Undo with the row's own verb; Undo puts the same annotation back the
-- way stock adds one. Remove bookmark skips stock's confirmation. The note
-- editor gets one draft_key per annotation.
local patch = assert(arg[1], "pass the reading annotations patch path")
local failures, checks = 0, 0
local function check(cond, msg)
    checks = checks + 1
    if not cond then failures = failures + 1; print("FAIL " .. msg) end
end
local function eq(a, b, msg) check(a == b, ("%s: expected %s, got %s"):format(msg, tostring(b), tostring(a))) end

local shown, dirty, offers = {}, {}, {}
local UIManager = {
    show = function(_, w) shown[#shown + 1] = w end,
    setDirty = function(_, ...) dirty[#dirty + 1] = { ... } end,
    isWidgetShown = function(_, widget) return widget.open end,
}
package.loaded["ui/uimanager"] = UIManager
package.loaded["ui/event"] = { new = function(_, name, args) return { name = name, args = args } end }
package.loaded.logger = { warn = function() end }
package.loaded.gettext = setmetatable({}, { __call = function(_, t) return t end })
local settings = {}
G_reader_settings = { isTrue = function(_, k) return settings[k] == true end }
package.loaded.kobo_undo = { show = function(o) offers[#offers + 1] = o end }

-- Minimal classes with an inherited new, as KOReader widgets have.
local function class()
    local c = {}
    c.__index = c
    return setmetatable(c, { __index = { new = function(cls, o) return setmetatable(o or {}, cls) end } })
end
local TextViewer, InputDialog = class(), class()
package.loaded["ui/widget/textviewer"] = TextViewer
package.loaded["ui/widget/inputdialog"] = InputDialog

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
function ReaderBookmark:setBookmarkNote(index)
    made.input = InputDialog:new{ title = "Edit note", input = self.ui.annotation.annotations[index].note }
end
function ReaderBookmark.getBookmarkType(item)
    if item.drawer then return item.note and "note" or "highlight" end
    return "bookmark"
end
package.loaded["apps/reader/modules/readerbookmark"] = ReaderBookmark

-- The bookmark list's ☰ in select mode, as stock builds it
-- (readerbookmark.lua:809-1068): a ButtonDialog whose Remove asks "Remove
-- selected bookmarks?" and whose OK removes every selected (dim) row.
local ButtonDialog = class()
package.loaded["ui/widget/buttondialog"] = ButtonDialog
function ReaderBookmark:onShowBookmark()
    local bookmark = self
    local item_table = {}
    for i, a in ipairs(self.ui.annotation.annotations) do item_table[i] = { text = a.text or "bm", annotation = a } end
    local bm_menu = { item_table = item_table }
    function bm_menu:onLeftButtonTap()
        local buttons = { { { text = "Exit select mode", callback = function() end },
            { text = "Remove", callback = function()
                UIManager:show({ text = "Remove selected bookmarks?", ok_callback = function()
                    for i = #item_table, 1, -1 do
                        if item_table[i].dim then
                            local index
                            for j, a in ipairs(bookmark.ui.annotation.annotations) do
                                if a == item_table[i].annotation then index = j end
                            end
                            table.remove(bookmark.ui.annotation.annotations, index)
                            table.remove(item_table, i)
                        end
                    end
                    self.select_count = nil
                    bookmark:updateBookmarkList(item_table, -1)
                end })
            end } } }
        made.bm_dialog = ButtonDialog:new{ buttons = buttons }
    end
    self.bookmark_menu = { bm_menu }
    return "shown"
end
function ReaderBookmark:updateBookmarkList(item_table)
    made.list_updates = (made.list_updates or 0) + 1
    made.list = item_table
end

local M = dofile(patch)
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
local ui, hl, a1, a2 = newReader()
M.deleteHighlight(hl, 2)
eq(#ui.annotation.annotations, 2, "highlight deleted at once")
eq(#offers, 1, "Undo offered")
eq(offers[1].text, "Highlight deleted", "the row's own verb")
events = {}
offers[1].undo()
eq(ui.annotation.annotations[2], a2, "same annotation back in place")
eq(hl.pdf[#hl.pdf], "save", "PDF save path, as stock adds")
eq(events[1] and events[1].name, "AnnotationsModified", "annotations modified")
eq(events[1].args.nb_highlights_added, 1, "counted as a highlight again")
offers[1].undo()
eq(#ui.annotation.annotations, 3, "a second undo adds nothing")

-- Delete note
offers, events = {}, {}
ui, hl, a1 = newReader()
M.deleteNote(hl, 1)
check(a1.note == nil, "note deleted at once")
eq(offers[1].text, "Note deleted", "note Undo text")
eq(events[1].args.nb_notes_added, -1, "stock's note event")
offers[1].undo()
eq(a1.note, "a note", "note text back")
eq(events[#events].args.nb_notes_added, 1, "counted as a note again")
eq(hl.pdf[#hl.pdf], "content", "PDF content written back")

-- Deleting an empty note offers nothing.
offers = {}
M.deleteNote(hl, 2)
eq(#offers, 0, "no Undo when there was no note")

-- Remove bookmark: no confirmation, Undo instead.
offers, shown, made = {}, {}, {}
local a3
ui, hl, a1, a2, a3 = newReader()
ui.bookmark:showBookmarkDetails(3)
made.viewer.buttons_table[1][1].callback()
eq(#shown, 0, "no confirmation shown")
eq(made.removed, a3, "stock's own remove ran")
eq(#ui.annotation.annotations, 2, "bookmark removed at once")
eq(offers[1] and offers[1].text, "Bookmark removed", "bookmark Undo text")
offers[1].undo()
eq(ui.annotation.annotations[3], a3, "bookmark back")
eq(made.dogear, 62, "dog-ear shown again")
check(rawget(TextViewer, "new") == nil, "TextViewer.new restored")

-- The Book tab uses the native toggle and restores the exact noted bookmark.
local widget = { extend = function(self, spec) return setmetatable(spec, { __index = self }) end }
package.loaded["ui/widget/container/inputcontainer"] = widget
package.loaded["ui/widget/textboxwidget"] = class()
package.loaded["ffi/util"] = { template = function(text) return text end }
package.loaded["libs/libkoreader-lfs"] = {}
local screens = dofile(assert(arg[2]))({
    kit = {}, Row = widget,
    tab = function(_, _, _, _, rows) return rows end,
    noteRow = function() end,
    groupRow = function(text) return { text = text } end,
})
offers, shown = {}, {}
ui, hl, a1, a2, a3 = newReader()
a3.note = "keep this note"
function ui.bookmark:getDogearBookmarkIndex(page)
    for index, item in ipairs(ui.annotation.annotations) do
        if item.page == page and not item.drawer then return index end
    end
end
function ui.bookmark:isPageBookmarked()
    return self:getDogearBookmarkIndex(self:getCurrentPageNumber()) ~= nil
end
local dogear_region = { x = 10, y = 20, w = 30, h = 40 }
ui.view.dialog = hl.dialog
ui.view.dogear = { getRefreshRegion = function() return dogear_region end }
local native_taps = 0
function ui.bookmark:onToggleBookmark()
    native_taps = native_taps + 1
    local index = self:getDogearBookmarkIndex(self:getCurrentPageNumber())
    if index then table.remove(ui.annotation.annotations, index)
    else ui.annotation:addItem({ page = self:getCurrentPageNumber() }) end
    self:setDogearVisibility(self:getCurrentPageNumber())
end
local tabs = screens.reader(ui)(function() end, function() end, "kopt", function() return {} end)
local row = tabs[1][4]
local panel = { show_parent = { open = true }, repaints = 0, updateItems = function(m) m.repaints = m.repaints + 1 end }
eq(row.checked_func(), true, "Book tab shows the bookmark")
row.callback(panel)
eq(native_taps, 1, "Book tab calls the native toggle")
eq(row.checked_func(), false, "Book tab clears the check immediately")
eq(offers[1] and offers[1].text, "Bookmark removed", "Book tab removal offers Undo")
local before_undo = #dirty
if offers[1] then offers[1].undo() end
eq(#dirty, before_undo + 1, "bookmark Undo requests one reader refresh")
local refresh = dirty[#dirty]
local mode, region
if type(refresh[2]) == "function" then mode, region = refresh[2]() end
eq(refresh[1], ui.view.dialog, "bookmark Undo targets the reader")
eq(mode, "ui", "bookmark Undo uses the native dog-ear refresh mode")
eq(region, dogear_region, "bookmark Undo refreshes only the dog-ear region")
eq(row.checked_func(), true, "Undo restores the row check")
eq(ui.annotation.annotations[3], a3, "Undo restores the same Book tab bookmark")
eq(ui.annotation.annotations[3] and ui.annotation.annotations[3].note, "keep this note", "Undo restores the note")
eq(panel.repaints, 1, "Undo refreshes the open panel")
row.callback(panel)
row.callback(panel)
eq(native_taps, 3, "adding a bookmark still runs the native toggle")
eq(#offers, 2, "only deletions offer Undo")

-- Without the Undo, stock's confirmation stays.
local undo = package.loaded.kobo_undo
package.loaded.kobo_undo = nil
local dofile_ = dofile
dofile = function() error("no KoboUndo") end -- luacheck: ignore
shown, made = {}, {}
ui = newReader()
ui.bookmark:showBookmarkDetails(3)
made.viewer.buttons_table[1][1].callback()
eq(#shown, 1, "no Undo: stock confirmation")
dofile = dofile_ -- luacheck: ignore
package.loaded.kobo_undo = undo

-- Note drafts: one key per annotation.
ui, hl = newReader()
ui.bookmark:setBookmarkNote(1)
local k1 = made.input.draft_key
ui.bookmark:setBookmarkNote(2)
local k2 = made.input.draft_key
check(type(k1) == "string" and k1:find("/books/sea.epub", 1, true), "draft key names the book")
check(k1 ~= k2, "two highlights, two drafts")
ui.bookmark:setBookmarkNote(1)
eq(made.input.draft_key, k1, "same highlight, same draft")
check(rawget(InputDialog, "new") == nil, "InputDialog.new restored")
-- The translator's "Save to note" hands in text: the same draft key, so the
-- shared drafts join a kept draft and the translation (feasibility R3-7;
-- the join itself: tests/fern-reading-translation-note.lua).
ui.bookmark:setBookmarkNote(1, false, "la orilla")
eq(made.input.draft_key, k1, "text handed in: the same draft key")
ui.bookmark:setBookmarkNote(1, false, nil)
eq(made.input.draft_key, k1, "no text handed in: the draft key")

-- Off: stock behavior.
-- Settled QR15: select mode › Remove acts at once (no "Remove selected
-- bookmarks?"), and one Undo puts every removed bookmark and row back.
offers, shown = {}, {}
ui, hl, a1, a2 = newReader()
local a3
a3 = ui.annotation.annotations[3]
eq(ui.bookmark:onShowBookmark(), "shown", "bookmark list: stock's return value")
local bm_menu = ui.bookmark.bookmark_menu[1]
bm_menu.item_table[1].dim = true
bm_menu.item_table[3].dim = true
bm_menu.select_count = 2
bm_menu:onLeftButtonTap()
local remove = made.bm_dialog.buttons[1][2]
remove.callback()
eq(#shown, 0, "bulk remove: no confirmation")
eq(#ui.annotation.annotations, 1, "bulk remove: both removed at once (1 tap)")
eq(ui.annotation.annotations[1], a2, "bulk remove: the unselected one stays")
eq(#bm_menu.item_table, 1, "bulk remove: rows gone from the list")
eq(#offers, 1, "bulk remove: one Undo")
eq(offers[1] and offers[1].text, "Bookmarks removed", "bulk remove: Undo names them")
offers[1].undo()
eq(#ui.annotation.annotations, 3, "bulk Undo: every bookmark back")
check(ui.annotation.annotations[1] == a1 and ui.annotation.annotations[3] == a3, "bulk Undo: the same annotations")
eq(#bm_menu.item_table, 3, "bulk Undo: the rows back in the open list")
check(not bm_menu.item_table[1].dim and not bm_menu.item_table[3].dim, "bulk Undo: rows no longer selected")
eq(made.list, bm_menu.item_table, "bulk Undo: the list redrawn")
-- One selected: the single verb.
offers = {}
bm_menu.item_table[2].dim = true
bm_menu.select_count = 1
bm_menu:onLeftButtonTap()
made.bm_dialog.buttons[1][2].callback()
eq(offers[1] and offers[1].text, "Bookmark removed", "one selected: Bookmark removed")
-- Not in select mode: stock's dialog untouched.
bm_menu.select_count = nil
bm_menu:onLeftButtonTap()
check(not made.bm_dialog.buttons[1][2]._fern_undo, "not in select mode: stock's buttons")

settings.kobo_reader_sheets_off = true
offers = {}
ui, hl = newReader()
M.deleteHighlight(hl, 1)
eq(#offers, 0, "off: no Undo")
ui.bookmark:setBookmarkNote(1)
check(made.input.draft_key == nil, "off: no draft key")

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
