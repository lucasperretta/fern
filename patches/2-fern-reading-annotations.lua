--[[
Fern reading tools: deleting is undoable, and a note draft belongs to its note.

1. Undo (R18 rule U1, OW1). Delete highlight, Delete note and Remove bookmark
   act at once and then offer the shared Undo (KoboUndo.lua) for about 7 s:
   "Highlight deleted", "Note deleted", "Bookmark removed" (the row's own verb).
   Undo puts the same annotation table back, note text included, the way stock
   adds one (ReaderAnnotation:addItem, AnnotationsModified, the PDF save).
   Remove bookmark in the bookmark details drops stock's "Remove this
   bookmark?" confirmation: stock's own OK callback runs at once instead.
   Removing the selected bookmarks in the list's select mode drops "Remove
   selected bookmarks?" the same way, and one Undo puts them all back
   ("Bookmarks removed", settled QR15).
   Without KoboUndo the deletions run as stock's do.

2. Note drafts (OW3, U3). The note editor passes draft_key, one per
   annotation (book, start and end of the passage), to the shared InputDialog
   drafts (2-fern-dialogs-quiet.lua), so a note typed and closed on one
   highlight never reappears on another. Highlighting the same passage again
   finds the draft: stock's Cancel on a new note removes the new highlight.
   A translation saved to the note joins the kept draft instead of
   replacing it.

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

-- ── Remove bookmark in the bookmark details ─────────────────────────────
local ok_rb, ReaderBookmark = pcall(require, "apps/reader/modules/readerbookmark")
local ok_tv, TextViewer = pcall(require, "ui/widget/textviewer")
local ok_id, InputDialog = pcall(require, "ui/widget/inputdialog")

-- Stock's "Remove bookmark" button runs a ConfirmBox whose OK removes the
-- item. Run that OK at once, then offer the Undo.
function M.wrapRemove(bookmark, item_or_index, buttons_table)
    local label, question = _("Remove bookmark"), _("Remove this bookmark?")
    local bm_menu = bookmark.bookmark_menu and bookmark.bookmark_menu[1]
    for _r, row in ipairs(buttons_table) do
        for _b, button in ipairs(row) do
            if button.text == label and button.callback and not button._fern_undo then
                local run = button.callback
                button._fern_undo = true
                button.callback = function(...)
                    local box
                    local show = UIManager.show
                    UIManager.show = function(um, widget, ...)
                        if box == nil and type(widget) == "table" and widget.ok_callback and widget.text == question then
                            box = widget
                            return
                        end
                        return show(um, widget, ...)
                    end
                    local ok, err = pcall(run, ...)
                    UIManager.show = show
                    if not ok then error(err) end
                    if not box then return end -- stock showed its own dialog
                    local annotations = bookmark.ui.annotation.annotations
                    local before = {}
                    for i, a in ipairs(annotations) do before[i] = a end
                    box.ok_callback()
                    local removed
                    for _i, a in ipairs(before) do
                        if not indexOf(annotations, a) then removed = a; break end
                    end
                    if not removed then return end
                    -- The bookmark list row to put back, when the list is open.
                    local list_item = bm_menu and item_or_index or nil
                    local list_index = list_item and list_item.idx
                    M.offer(_("Bookmark removed"), function()
                        M.restore(bookmark.ui, removed)
                        local menu = bookmark.bookmark_menu and bookmark.bookmark_menu[1]
                        if menu and menu == bm_menu and list_item and list_index and menu.item_table
                                and not indexOf(menu.item_table, list_item) then
                            table.insert(menu.item_table, math.min(list_index, #menu.item_table + 1), list_item)
                            bookmark:updateBookmarkList(menu.item_table, -1)
                        end
                    end)
                end
            end
        end
    end
end

-- Run fn while TextViewer:new / InputDialog:new adjust their spec first.
local function withNew(class, adjust, fn, ...)
    local own = rawget(class, "new")
    local parent = class.new
    class.new = function(cls, o, ...)
        if cls == class and type(o) == "table" then pcall(adjust, o) end
        return parent(cls, o, ...)
    end
    local result = { pcall(fn, ...) }
    class.new = own
    if not result[1] then error(result[2], 0) end
    -- showBookmarkDetails and setBookmarkNote return nothing the callers use.
    return result[2]
end
M.withNew = withNew

-- Select mode › Remove: stock asks "Remove selected bookmarks?" and its OK
-- removes every selected row. Run that OK at once, then offer one Undo that
-- puts every removed annotation back, and its rows, while the list is open.
function M.removeSelected(bookmark, menu, run, ...)
    local question = _("Remove selected bookmarks?")
    local box
    local show = UIManager.show
    UIManager.show = function(um, widget, ...)
        if box == nil and type(widget) == "table" and widget.ok_callback and widget.text == question then
            box = widget
            return
        end
        return show(um, widget, ...)
    end
    local ok, err = pcall(run, ...)
    UIManager.show = show
    if not ok then error(err) end
    if not box then return end -- stock showed its own dialog
    local annotations = bookmark.ui.annotation.annotations
    local before, rows = {}, {}
    for i, a in ipairs(annotations) do before[i] = a end
    for i, r in ipairs(menu.item_table or {}) do rows[i] = r end
    box.ok_callback()
    local removed, removed_rows = {}, {}
    for _i, a in ipairs(before) do
        if not indexOf(annotations, a) then removed[#removed + 1] = a end
    end
    if #removed == 0 then return end
    for i, r in ipairs(rows) do
        if not indexOf(menu.item_table, r) then removed_rows[#removed_rows + 1] = { i, r } end
    end
    M.offer(#removed == 1 and _("Bookmark removed") or _("Bookmarks removed"), function()
        for _i, a in ipairs(removed) do M.restore(bookmark.ui, a) end
        local open = bookmark.bookmark_menu and bookmark.bookmark_menu[1]
        if open == menu and menu.item_table then
            for _i, pair in ipairs(removed_rows) do
                local r = pair[2]
                r.dim = nil -- no longer a selection
                if not indexOf(menu.item_table, r) then
                    table.insert(menu.item_table, math.min(pair[1], #menu.item_table + 1), r)
                end
            end
            bookmark:updateBookmarkList(menu.item_table, -1)
        end
    end)
end

local ok_bd, ButtonDialog = pcall(require, "ui/widget/buttondialog")
-- The list's ☰ (select mode) dialog: its Remove runs M.removeSelected.
function M.wrapBulkRemove(bookmark)
    local menu = bookmark.bookmark_menu and bookmark.bookmark_menu[1]
    if not (ok_bd and menu) or menu._fern_bulk or type(menu.onLeftButtonTap) ~= "function" then return end
    menu._fern_bulk = true
    local tap = menu.onLeftButtonTap
    menu.onLeftButtonTap = function(m, ...)
        if disabled() or not M.undo() or not m.select_count then return tap(m, ...) end
        return M.withNew(ButtonDialog, function(o)
            for _r, row in ipairs(o.buttons or {}) do
                for _b, button in ipairs(row) do
                    if button.text == _("Remove") and button.callback and not button._fern_undo then
                        local run = button.callback
                        button._fern_undo = true
                        button.callback = function(...) return M.removeSelected(bookmark, m, run, ...) end
                    end
                end
            end
        end, tap, m, ...)
    end
end

if ok_rb and ReaderBookmark.onShowBookmark then
    local stock_show = ReaderBookmark.onShowBookmark
    ReaderBookmark.onShowBookmark = function(self, ...)
        local result = stock_show(self, ...)
        if not disabled() then
            local okw, err = pcall(M.wrapBulkRemove, self)
            if not okw then logger.warn("Fern bookmark Undo:", err) end
        end
        return result
    end
end

if ok_rb and ok_tv and ReaderBookmark.showBookmarkDetails then
    local stock_details = ReaderBookmark.showBookmarkDetails
    ReaderBookmark.showBookmarkDetails = function(self, item_or_index, ...)
        if disabled() or not M.undo() then return stock_details(self, item_or_index, ...) end
        return withNew(TextViewer, function(o)
            if o.buttons_table then M.wrapRemove(self, item_or_index, o.buttons_table) end
        end, stock_details, self, item_or_index, ...)
    end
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

-- The handed-in text, given the kept draft for `key`: a blank line before it
-- when a draft exists and the annotation has no saved note (stock adds that
-- line itself after a saved note). Anything else is returned as given.
function M.joinHandedIn(key, annotation, new_note)
    if type(new_note) ~= "string" or new_note == "" then return new_note end
    if annotation and annotation.note then return new_note end
    local quiet = package.loaded.fern_dialogs_quiet
    local draft = quiet and quiet.drafts and quiet.drafts[key]
    if type(draft) == "table" and type(draft.text) == "string" and draft.text ~= ""
            and (draft.from or "") == "" then
        return "\n\n" .. new_note
    end
    return new_note
end

if ok_rb and ok_id and ReaderBookmark.setBookmarkNote then
    local stock_note = ReaderBookmark.setBookmarkNote
    ReaderBookmark.setBookmarkNote = function(self, item_or_index, ...)
        if disabled() then return stock_note(self, item_or_index, ...) end
        local args = { n = select("#", ...), ... }
        local ok, key, annotation = pcall(function()
            local index = self.bookmark_menu and self:getBookmarkItemIndex(item_or_index) or item_or_index
            local a = self.ui.annotation.annotations[index]
            return M.noteKey(self.ui, a), a
        end)
        if not (ok and key) then return stock_note(self, item_or_index, ...) end
        -- Text handed in (the translator's "Save to note") keeps the draft key
        -- too: the shared drafts (2-fern-dialogs-quiet.lua, M.restore) then
        -- give back the kept draft with the translation after it, so neither
        -- is lost (feasibility R3-7). Stock joins a translation to a saved
        -- note with a blank line; a draft on a note not saved yet gets the
        -- same blank line.
        args[2] = M.joinHandedIn(key, annotation, args[2])
        return withNew(InputDialog, function(o)
            if o.draft_key == nil then o.draft_key = key end
        end, stock_note, self, item_or_index, unpack(args, 1, math.max(args.n, 2)))
    end
end

package.loaded.fern_reading_annotations = M
return M
