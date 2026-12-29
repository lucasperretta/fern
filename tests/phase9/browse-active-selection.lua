-- run-host:
-- covers: patches/2-kobo-reader-sheets.lua patches/2-fern-reading-annotations.lua patches/2-fern-reading-lists.lua
-- covers: patches/2-fern-dialogs-quiet.lua patches/FernMarks.lua patches/FernNavigation.lua patches/FernWindow.lua
-- covers: patches/FernNumber.lua patches/KoboActionSheet.lua patches/KoboUndo.lua patches/KoboPopup.lua
-- covers: patches/FernHardcoverCover.lua patches/FernHardcover.lua
-- covers: patches/koreader-v2026.07.1-extend-highlight.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- Remove marks and extend saved highlights.
local T = dofile("tests/support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
require("ffi/utf8proc").lowercase = string.lower
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local function noop() end
T.module("apps/filemanager/filemanagerutil", {})
T.module("device/gesturedetector", {})
T.module("ui/translator", {})
T.module("ui/widget/booklist", {})
T.module("document/documentregistry", {})
T.module("ui/widget/pathchooser", {})
T.module("ui/widget/textviewer", {})
local highlightPath = "frontend/apps/reader/modules/readerhighlight.lua"
local built = T.use("build")("koreader", { highlightPath })
local Highlight = T.module("apps/reader/modules/readerhighlight", dofile(built .. "/" .. highlightPath))
local Bookmark = require("apps/reader/modules/readerbookmark")
local Annotation = require("apps/reader/modules/readerannotation")
local DocSettings = require("docsettings")
local lfs = require("libs/libkoreader-lfs")
lfs.currentdir = function() return T.repo end
local directory = T.folder()
local doc = { info = { has_pages = false }, file = directory .. "/invented.epub", configurable = {},
    getPageFromXPointer = function() return 3 end, hasHiddenFlows = function() return false end,
    getXPointer = function() return "/body/p[1].0" end, clearSelection = noop }
doc.compareXPointers = function(_, a, b) return a == b and 0 or a < b and 1 or -1 end
local ui = {
    rolling = {}, document = doc, doc_props = { display_title = "Invented" }, dialog = {},
    toc = { getTocTitleByPage = function() return "Chapter" end },
    doc_settings = DocSettings:extend{ data = {}, doc_sidecar_dir = directory, sidecar_filename = "metadata.epub.lua" },
}
function ui:registerPostInitCallback() end
function ui:registerPostReaderReadyCallback(callback) callback() end
function ui:handleEvent(e)
    for _, module in ipairs{ self.annotation, self.highlight } do
        local handler = module[e.handler]
        if handler then handler(module, unpack(e.args)) end
    end
end
local function member(class, fields)
    fields.ui, fields.document = ui, doc
    return setmetatable(fields, { __index = class })
end
local view = { highlight = { saved_drawer = "lighten", saved_color = "yellow" }, footer = { maybeUpdateFooter = noop } }
view.flipping = { getRefreshRegion = function() end }
view.dogear = { onSetDogearVisibility = noop }
ui.annotation = member(Annotation, { annotations = {} })
ui.bookmark = member(Bookmark, { view = view })
ui.highlight = member(Highlight, { view = view })
ui.highlight.selected_text = { text = "an invented passage", pos0 = "/body/p[1].1", pos1 = "/body/p[1].20" }
-- A touch selection already delivered by the document engine.
k.device.isTouchDevice = function() return true end
ui.highlight:init()
T.patch("2-fern-dialogs-quiet")
T.patch("KoboUndo")
local marks = assert(T.patch("2-fern-reading-annotations").marks)
T.patch("2-fern-reading-lists")
local function top() local w = k.ui.windows(); return assert(w[#w]) end
local function tap(v, id)
    assert(v:control(id), "missing control " .. id)
    v:activate(id)
end

T.patch("KoboActionSheet")
T.patch("2-kobo-reader-sheets")
local Browser = require("ui/widget/bookmarkbrowser")
local history_files = { [doc.file] = true }
doc.getScreenBoxesFromPositions = function() return {} end
doc.getTextFromXPointers = function() return "extended passage" end
doc.extendXPointersToSentenceSegment = noop
local function seed(saved, earlier)
    ui.highlight.selected_text = { text = "start", pos0 = "/body/p[1].1", pos1 = "/body/p[1].20" }
    local list = ui.annotation.annotations
    for i = #list, 1, -1 do table.remove(list, i) end
    if earlier then
        list[1] = { page = "/body/p[1].0", pageno = 3, datetime = "2026-12-01 10:00:00", chapter = "Chapter" }
    end
    local start = saved and ui.highlight:saveHighlight() or nil
    ui.highlight._highlight_buttons["01_select"](ui.highlight, start).callback()
    return list
end
local function finish()
    ui.highlight.selected_text = { text = "end", pos0 = "/body/p[1].3", pos1 = "/body/p[1].4" }
    local ok, err = pcall(ui.highlight.onHoldRelease, ui.highlight)
    T.check(ok and not ui.highlight.select_mode, "finish Extend selection: " .. tostring(err))
    if ok then
        local list = ui.annotation.annotations
        local item = list[#list] or ui.highlight.selected_text
        T.eq(item.pos0, "/body/p[1].1", "original starting point")
        T.eq(item.pos1, "/body/p[1].4", "new endpoint")
    end
end
local function exercise(saved, earlier, batch, complete)
    local list = seed(saved, earlier)
    local starting = list[ui.highlight.highlight_idx]
    local browser = setmetatable({ source_key = "history", ui = ui }, { __index = Browser })
    local display = marks.browse(browser, history_files, ui)
    assert(browser.books[1].annotations == list, "the stock browser uses live annotations")
    local first = display:all()[1]
    assert(first.item == (earlier and list[1] or starting), "the intended mark is first")
    if batch then tap(top(), "select"); tap(top(), first.id); tap(top(), "remove")
    else tap(top(), first.id); tap(top(), "remove") end
    if top():control("marks") then tap(top(), "marks") end
    local slot = list[ui.highlight.highlight_idx]
    T.eq(slot, starting, earlier and "removing an earlier bookmark keeps the index valid" or "starting mark is kept while selecting")
    local KoboUndo = package.loaded.kobo_undo
    KoboUndo.dismiss()
    while #k.ui.windows() > 0 do k.ui.manager:close(top()) end
    if complete then
        finish()
        while #k.ui.windows() > 0 do k.ui.manager:close(top()) end
        return
    end
    assert(ui.highlight:onTapSelectModeIcon(), "selection remains active")
    local ok, err = pcall(tap, top(), "stop")
    T.check(ok, "Stop selecting must complete: " .. tostring(err))
    while #k.ui.windows() > 0 do k.ui.manager:close(top()) end
end
exercise(true, false, false)
exercise(false, false, true)
exercise(true, true, false)
exercise(true, true, true, true)
exercise(false, false, false, true)

-- Reopen a real sidecar, choose Extend from the saved note, and let the
-- document engine return a different range containing only text and positions.
do
    local old = { text = "start", page = "/body/p[1].02", pos0 = "/body/p[1].02", pos1 = "/body/p[1].04",
        drawer = "underscore", color = "blue", note = "a note from storage", datetime = "2026-12-01 10:00:00" }
    local function reopen()
        ui.annotation:onSaveSettings()
        local path = directory .. "/metadata.epub.lua"
        local file = assert(io.open(path, "w"))
        assert(file:write("return ", require("dump")(ui.doc_settings.data)))
        assert(file:close())
        local config = DocSettings.openSettingsFile(path)
        ui.annotation:onReadSettings(config)
        return assert(ui.annotation.annotations[1])
    end
    ui.annotation.annotations = { old }
    T.check(reopen() ~= old, "the starting highlight is loaded from disk")
    view.highlight.visible_boxes = {}
    ui.highlight:showHighlightNoteOrDialog(1)
    for _, id in ipairs{ "highlight", "more", "extend" } do
        local sheet = top()
        local hit
        for _, target in ipairs(sheet.targets) do
            if target.id == id then hit = target.screen; break end
        end
        assert(hit, "missing sheet action " .. id)
        sheet:onTapSheet(nil, { pos = { x = hit.x + math.floor(hit.w / 2), y = hit.y + math.floor(hit.h / 2), w = 0, h = 0 } })
        k.ui.tick()
    end
    T.check(ui.highlight.select_mode, "Extend starts selection from Saved note")
    ui.highlight.selected_text = { text = "end", pos0 = "/body/p[1].07", pos1 = "/body/p[1].08" }
    doc.extendXPointersToSentenceSegment = function(_, first, last)
        T.eq(first, old.pos0, "sentence expansion sees the original start")
        T.eq(last, "/body/p[1].08", "sentence expansion sees the held endpoint")
        return { text = "the whole sentence", pos0 = "/body/p[1].00", pos1 = "/body/p[1].12" }
    end
    ui.highlight:onHoldRelease()
    local saved = reopen()
    T.eq(#ui.annotation.annotations, 1, "one replacement is saved")
    for _, field in ipairs{ "drawer", "color", "note", "datetime" } do
        T.eq(saved[field], old[field], field .. " survives sentence expansion and reopening")
    end
    T.check(saved.datetime_updated ~= nil, "the replacement records an edit")
    T.eq(saved.pos0, "/body/p[1].00", "sentence start survives reopening")
    T.eq(saved.pos1, "/body/p[1].12", "sentence end survives reopening")
    T.eq(saved.text, "the whole sentence", "sentence text survives reopening")
    doc.extendXPointersToSentenceSegment = noop
end

-- A page bookmark sorts ahead of the starting highlight. The saved note
-- must move with the extended highlight and the page bookmark must stay.
local with_bookmark = seed(true)
local start = with_bookmark[1]
start.note = "a saved note"
ui.bookmark:toggleBookmark()
local page_bookmark = with_bookmark[1]
assert(page_bookmark ~= start and not page_bookmark.drawer)
finish()
T.eq(#with_bookmark, 2, "the bookmark and highlight both stay")
T.eq(with_bookmark[1], page_bookmark, "the page bookmark stays on its page")
T.eq(with_bookmark[2].note, "a saved note", "the extended highlight keeps its note")
T.eq(with_bookmark[2].text, "extended passage", "the highlight is extended")

-- Removing an earlier page bookmark shifts the same starting mark back.
local without_bookmark = seed(true, true)
ui.bookmark:toggleBookmark()
finish()
T.eq(#without_bookmark, 1, "only the page bookmark is removed")
T.eq(without_bookmark[1].text, "extended passage", "the highlight still extends")

-- The live removal used by Browse annotations still leaves a valid reader
-- state if the starting mark is removed. The confirmation is covered above.
local removed_start = seed(true)
removed_start[1].note = "a note to undo"
local undo = marks.removeHere(ui, { { item = removed_start[1] } })
T.eq(ui.highlight.select_mode, false, "removing the starting mark ends Extend selection")
T.eq(#removed_start, 0, "only the requested mark was removed")
undo()
T.eq(#removed_start, 1, "Undo restores the single removed mark")
T.eq(removed_start[1].note, "a note to undo", "Undo restores the note")

-- A closed book can still lose a mark without shifting the live selection.
local live = seed(true)
local other = { file = "other.epub", enabled = true, doc_props = { display_title = "Other" },
    annotations = { { page = 2, pageno = 2, datetime = "2026-12-01 10:00:00" } } }
marks.withBook = function(book, change) return change(book.annotations) end
local display = marks.browse({ source_key = "history", getBookList = function() return { other } end }, {}, ui)
tap(top(), display:all()[1].id)
tap(top(), "remove")
tap(top(), "marks")
T.eq(#other.annotations, 0, "closed book removal still works")
package.loaded.kobo_undo.dismiss()
while #k.ui.windows() > 0 do k.ui.manager:close(top()) end
finish()
T.eq(live[1].text, "extended passage", "the saved highlight extends after a closed book removal")
T.finish()
