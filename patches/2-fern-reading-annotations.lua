--[[
Fern reading tools: marks, their Undo, and a note draft that belongs to its note.

1. Undo (R18 rule U1, OW1). Delete highlight, Delete note and Remove bookmark
   act at once and then offer the shared Undo (KoboUndo.lua) for about 7 s:
   "Highlight deleted", "Note deleted", "Bookmark removed".
   Undo puts the same annotation table back, note text included, the way stock
   adds one (ReaderAnnotation:addItem, AnnotationsModified, the PDF save).
   Without KoboUndo the deletions run as stock's do, with stock's questions.

2. The pages. Bookmarks & highlights, one mark's details, the note editor,
   Read full note and Browse annotations are Fern's own (FernMarks.lua), in
   the place of stock's methods, so the panel, the sheets and gestures reach
   them as before.

3. Note drafts (OW3, U3). M.noteKey gives one key per annotation (book, start
   and end of the passage), so a note typed and closed on one highlight never
   reappears on another. Highlighting the same passage again finds the draft:
   Cancel on a new note removes the new highlight, as in stock.

Set the reader setting kobo_reader_sheets_off to true for stock behavior.
]]
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")

local M = {}

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

-- ── Undo ────────────────────────────────────────────────────────────────
function M.undo()
    local Undo = package.loaded.kobo_undo
    if Undo then return Undo end
    local ok, result = pcall(function()
        return dofile(require("datastorage"):getDataDir() .. "/patches/KoboUndo.lua")
    end)
    if ok and type(result) == "table" and result.show then return result end
end

-- Show the Undo for an action that already happened. Returns true when shown.
function M.offer(text, undo)
    if disabled() then return false end
    local Undo = M.undo()
    if not Undo then return false end
    local ok, err = pcall(Undo.show, { text = text, undo = undo })
    if not ok then logger.warn("Fern reading Undo:", err) end
    return ok
end

local function indexOf(list, item)
    for i, value in ipairs(list or {}) do
        if value == item then return i end
    end
end

-- Put a removed annotation back, as stock adds one.
function M.restore(ui, item)
    local annotations = ui.annotation.annotations
    if indexOf(annotations, item) then return end
    local index = ui.annotation:addItem(item)
    local hl = ui.highlight
    if item.drawer and hl and hl.writePdfAnnotation then
        hl:writePdfAnnotation("save", item)
        if item.note then hl:writePdfAnnotation("content", item, item.note) end
    end
    local kind = ui.bookmark and ui.bookmark.getBookmarkType and ui.bookmark.getBookmarkType(item)
    local args = { item, index_modified = index }
    if kind == "highlight" then args.nb_highlights_added = 1
    elseif kind == "note" then args.nb_notes_added = 1 end
    ui:handleEvent(Event:new("AnnotationsModified", args))
    if kind == "bookmark" and ui.bookmark.setDogearVisibility then
        ui.bookmark:setDogearVisibility(ui.bookmark:getCurrentPageNumber())
        local view = ui.view
        local dogear = view and view.dogear
        if dogear and dogear.getRefreshRegion then
            UIManager:setDirty(view.dialog, function()
                local region = dogear:getRefreshRegion()
                return region and "ui", region
            end)
        end
    else
        UIManager:setDirty(hl and hl.dialog or ui, "ui")
    end
    if ui.view and ui.view.footer and ui.view.footer.maybeUpdateFooter then ui.view.footer:maybeUpdateFooter() end
    return index
end

-- Book tab: use the native dog-ear action, and keep the removed annotation
-- (including any note) so Undo can restore it without moving the reader.
function M.togglePageBookmark(bookmark, menu)
    local ui = bookmark.ui
    if disabled() or not (ui and ui.annotation and bookmark.getDogearBookmarkIndex
            and bookmark.getCurrentPageNumber and M.undo()) then
        return bookmark:onToggleBookmark()
    end
    local document, annotations = ui.document, ui.annotation.annotations
    local page = bookmark:getCurrentPageNumber()
    local index = bookmark:getDogearBookmarkIndex(page)
    local item = index and annotations[index]
    local result = bookmark:onToggleBookmark()
    if item and not indexOf(annotations, item) then
        M.offer(_("Bookmark removed"), function()
            if ui.document ~= document or ui.annotation.annotations ~= annotations
                    or bookmark:getDogearBookmarkIndex(page) then return end
            M.restore(ui, item)
            if menu and UIManager:isWidgetShown(menu.show_parent or menu) then menu:updateItems() end
        end)
    end
    return result
end

-- Delete highlight (Saved highlight › More actions, Saved note).
function M.deleteHighlight(hl, index)
    local item = hl.ui.annotation.annotations[index]
    hl:deleteHighlight(index)
    if item then
        M.offer(_("Highlight deleted"), function() M.restore(hl.ui, item) end)
    end
end

-- Delete note (Saved note): the highlight stays, its note goes.
function M.deleteNote(hl, index)
    local annotation = hl.ui.annotation.annotations[index]
    local note = annotation.note
    annotation.note = nil
    hl.ui:handleEvent(Event:new("AnnotationsModified",
        { annotation, nb_highlights_added = 1, nb_notes_added = -1 }))
    hl:writePdfAnnotation("content", annotation, "")
    if hl.view.highlight.note_mark then UIManager:setDirty(hl.dialog, "ui") end
    if not note then return end
    M.offer(_("Note deleted"), function()
        if not indexOf(hl.ui.annotation.annotations, annotation) or annotation.note then return end
        annotation.note = note
        hl:writePdfAnnotation("content", annotation, note)
        hl.ui:handleEvent(Event:new("AnnotationsModified",
            { annotation, nb_highlights_added = -1, nb_notes_added = 1 }))
        if hl.view.highlight.note_mark then UIManager:setDirty(hl.dialog, "ui") end
    end)
end

-- ── Note drafts ─────────────────────────────────────────────────────────
local function where(pos)
    if type(pos) == "table" then
        return ("%s:%s:%s"):format(tostring(pos.page), tostring(pos.x), tostring(pos.y))
    end
    return tostring(pos)
end

-- One key per annotation: the book, then where its passage starts and ends.
function M.noteKey(ui, annotation)
    if not annotation then return end
    local doc = ui.document
    local file = doc and (doc.file or doc.file_path) or ""
    return table.concat({ "note", file, where(annotation.pos0 or annotation.page), where(annotation.pos1) }, "\0")
end

-- ── The marks pages ─────────────────────────────────────────────────────
-- FernMarks.lua draws them. Stock's list, details and editors stay for
-- kobo_reader_sheets_off, or when that file or the shared Undo is missing.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok_m, Marks = pcall(function() return package.loaded.fern_marks or dofile(directory .. "FernMarks.lua") end)
if not ok_m or type(Marks) ~= "table" then
    logger.warn("Fern marks: stock lists kept:", Marks)
    Marks = nil
end
M.marks = Marks

-- Run Fern's window in the place of class[name]. A fault before it shows
-- leaves stock's.
local function replace(class, name, run, wanted)
    local stock = class[name]
    if type(stock) ~= "function" then return end
    M["stock_" .. name] = stock
    class[name] = function(self, ...)
        if not Marks or disabled() or not M.undo() or wanted and not wanted(self, ...) then return stock(self, ...) end
        local ok, result = pcall(run, self, ...)
        if ok then return result == nil and true or result end
        logger.warn("Fern marks: stock kept for", name, result)
        return stock(self, ...)
    end
end

local ok_rb, ReaderBookmark = pcall(require, "apps/reader/modules/readerbookmark")
if ok_rb then
    if Marks then
        Marks.noteStart(ReaderBookmark)
        package.loaded.fern_panel_pages = package.loaded.fern_panel_pages or {}
        package.loaded.fern_panel_pages.marks = { open = function(panel, onReturn)
            if disabled() or not M.undo() or not panel.ui.bookmark then return false end
            Marks.open(panel.ui, function(_, reason)
                if panel.closed then return end
                if reason == "jump" then panel:closeMenu() elseif onReturn then onReturn() end
            end)
        end }
    end
    -- Only the five display options between the font and sorting
    -- controls belong to the old list. Check the pinned group first.
    local add = ReaderBookmark.addToMainMenu
    if add then
        function ReaderBookmark:addToMainMenu(items, ...)
            local result = add(self, items, ...)
            local group = items.bookmarks_settings
            local rows = group and group.sub_item_table
            if Marks and not disabled() and M.undo() and rows and rows[8]
                    and rows[4].text == _("Shrink bookmark font size to fit more text")
                    and rows[5].text_func and rows[6].text == _("Show separator between items")
                    and rows[7].text == _("Show highlight colors")
                    and rows[8].text == _("Also show default highlight color") then
                for i = 8, 4, -1 do table.remove(rows, i) end
            end
            return result
        end
    end
    local function annotationAt(self, index) return self.ui.annotation.annotations[index] end
    replace(ReaderBookmark, "onShowBookmark", function(self) Marks.open(self.ui) end)
    replace(ReaderBookmark, "onSearchBookmark", function(self) Marks.searchBook(self.ui) end)
    replace(ReaderBookmark, "showBookmarkDetails", function(self, index) Marks.detailsOf(self.ui, index) end, annotationAt)
    replace(ReaderBookmark, "editHighlightedText", function(self, index, done)
        Marks.text(self.ui, annotationAt(self, index), { done = done })
    end, annotationAt)
    local function noteItem(self, index, is_new, handed, done, commit)
        return commit and index or annotationAt(self, index)
    end
    replace(ReaderBookmark, "setBookmarkNote", function(self, index, is_new, handed, done, commit)
        local item = noteItem(self, index, is_new, handed, done, commit)
        Marks.note(self.ui, item, { is_new = is_new, handed = handed, done = done, commit = commit, cancelled = is_new and function()
            -- "Add note" on a new passage, given up: its highlight goes too.
            -- The draft stays for the same passage.
            local now = indexOf(self.ui.annotation.annotations, item)
            if now then self:removeItemByIndex(now) end
            UIManager:setDirty(self.ui.dialog, "ui")
        end or nil })
    end, noteItem)
end

local ok_rh, ReaderHighlight = pcall(require, "apps/reader/modules/readerhighlight")
if ok_rh then
    local start, tap = ReaderHighlight.startSelection, ReaderHighlight.onTap
    if Marks and Marks.select_message and type(start) == "function" and type(tap) == "function"
            and type(ReaderHighlight.onTapSelectModeIcon) == "function"
            and type(ReaderHighlight.getHighlightVisibleBoxes) == "function" then
        function ReaderHighlight:startSelection(index)
            start(self, index)
            self._fern_selection = { item = self.ui.annotation.annotations[self.highlight_idx] }
        end

        local function stop(self, selection)
            if not self.select_mode or self._fern_selection ~= selection or not self.ui.document then return end
            self.select_mode, self._fern_selection = false, nil
            local item = selection.item
            local list, index = self.ui.annotation.annotations, self.highlight_idx
            if list[index] ~= item then index = indexOf(list, item) end
            if index and item and item.is_tmp then
                if not item.note then return self:deleteHighlight(index) end
                item.is_tmp = nil
            end
            UIManager:setDirty(self.dialog, "ui", self.view.flipping:getRefreshRegion())
        end

        replace(ReaderHighlight, "onTapSelectModeIcon", function(self)
            local selection = self._fern_selection
            UIManager:show(require("ui/widget/confirmbox"):new{
                text = _(Marks.select_message), icon = "texture-box",
                ok_text = _("Exit select mode"), cancel_text = _("Close"),
                ok_callback = function() stop(self, selection) end,
            })
        end, function(self) return self.select_mode and self._fern_selection end)

        function ReaderHighlight:onTap(arg, ges)
            local selection = self._fern_selection
            if not (self.select_mode and selection and ges) or self.hold_pos or disabled() then
                return tap(self, arg, ges)
            end
            -- Use the same inclusive edges as ReaderHighlight:onTap.
            local boxes = self:getHighlightVisibleBoxes(self.highlight_idx)
            local pos = boxes and self.view:screenToPageTransform(ges.pos)
            if not pos then return end
            for _, box in ipairs(boxes) do
                if box.x <= pos.x and pos.x <= box.x + box.w and box.y <= pos.y and pos.y <= box.y + box.h then
                    stop(self, selection)
                    return true
                end
            end
        end
    end

    -- Read full note on the Saved note sheet (2-kobo-reader-sheets.lua).
    replace(ReaderHighlight, "showHighlightNoteOrDialog", function(self, index) Marks.fullNote(self.ui, index) end, function(self, index)
        local item = self.ui.annotation.annotations[index]
        return item and item.note
    end)
end

local ok_bb, BookmarkBrowser = pcall(require, "ui/widget/bookmarkbrowser")
if ok_bb then
    replace(BookmarkBrowser, "show", function(self, files, ui) Marks.browse(self, files, ui) end)
    -- Stock builds the source buttons inside one function: Fern takes the
    -- dialog it is about to show, and its callbacks.
    local stock = BookmarkBrowser.showSourceDialog
    if Marks and type(stock) == "function" then
        M.stock_showSourceDialog = stock
        BookmarkBrowser.showSourceDialog = function(self, ...)
            if disabled() then return stock(self, ...) end
            local show = UIManager.show
            UIManager.show = function(um, widget, ...)
                if type(widget) == "table" and widget.title == _("Book source") and widget.buttons then
                    UIManager.show = show
                    local ok, view = pcall(Marks.sources, self, widget)
                    if ok and view then return end
                end
                return show(um, widget, ...)
            end
            local ok, result = pcall(stock, self, ...)
            UIManager.show = show
            if not ok then error(result, 0) end
            return result
        end
    end
end

package.loaded.fern_reading_annotations = M
return M
