-- run-host:
-- covers: patches/2-kobo-reader-sheets.lua patches/2-fern-reading-annotations.lua patches/2-fern-reading-lists.lua
-- covers: patches/2-fern-dialogs-quiet.lua patches/FernMarks.lua patches/FernNavigation.lua patches/FernWindow.lua
-- covers: patches/FernNumber.lua patches/KoboActionSheet.lua patches/KoboUndo.lua patches/KoboPopup.lua
-- covers: patches/FernHardcoverCover.lua patches/FernHardcover.lua
-- covers: patches/koreader-v2026.07.1-extend-highlight.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- Save a note during Extend selection, then stop or complete the range.
local T = dofile("tests/support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
local write = dofile("tests/phase9/support/written-text.lua")(T)
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local function noop() end
T.module("apps/filemanager/filemanagerutil", {})
T.module("device/gesturedetector", {})
T.module("ui/translator", {})
T.module("ui/widget/bookmarkbrowser", {})
T.module("ui/widget/textviewer", {})
local path = "frontend/apps/reader/modules/"
local built = T.use("build")("koreader", { path .. "readerhighlight.lua", path .. "readerannotation.lua", path .. "readerbookmark.lua" })
local function patched(name)
    return T.module("apps/reader/modules/" .. name, dofile(built .. "/" .. path .. name .. ".lua"))
end
local Highlight = patched("readerhighlight")
local Bookmark = patched("readerbookmark")
local Annotation = patched("readerannotation")
local DocSettings = require("docsettings")
local lfs = require("libs/libkoreader-lfs")
local ffiutil = require("ffi/util")
local directory = T.folder()
local file = directory .. "/metadata.epub.lua"
-- The directory already exists. The Mac stand-ins for native sync do not
-- replace serialization or the actual write and read of the metadata file.
lfs.attributes = function(path, field)
    if path == directory and field == "mode" then return "directory" end
    if path == file and field == "modification" then return os.time() end
    if path == file then
        local f = io.open(path, "rb")
        if f then
            local size = f:seek("end")
            f:close()
            return field == "size" and size or "file"
        end
    end
end
ffiutil.fsyncOpenedFile, ffiutil.fsyncDirectory = noop, noop
function DocSettings:getSidecarDir(_, location)
    if location ~= "dir" then return directory end
    return directory .. "/unused"
end
local doc = { info = { has_pages = false }, file = directory .. "/invented.epub", configurable = {},
    getPageFromXPointer = function() return 3 end, hasHiddenFlows = function() return false end,
    getXPointer = function() return "/body/p[1].0" end, clearSelection = noop }
local ui = {
    rolling = {}, document = doc, doc_props = { display_title = "Invented" }, dialog = {},
    toc = { getTocTitleByPage = function() return "Chapter" end },
    doc_settings = DocSettings:open(doc.file),
}
function ui:registerPostInitCallback() end
function ui:registerPostReaderReadyCallback(callback) callback() end
function ui:handleEvent(e)
    for _, module in ipairs{ self.annotation, self.highlight, self.statistics } do
        local handler = module[e.handler]
        if handler then handler(module, unpack(e.args)) end
    end
end
local function member(class, fields)
    fields.ui, fields.document = ui, doc
    return setmetatable(fields, { __index = class })
end
local view = { highlight = { saved_drawer = "lighten", saved_color = "yellow" }, footer = { maybeUpdateFooter = noop } }
view.flipping = { getRefreshRegion = noop }
ui.annotation = member(Annotation, { annotations = {} })
ui.bookmark = member(Bookmark, { view = view })
ui.highlight = member(Highlight, { view = view })
doc.compareXPointers = function(_, a, b) return a == b and 0 or a < b and 1 or -1 end
doc.getPageXPointer = function() return "/body/p[3].0" end
doc.getScreenBoxesFromPositions = function() return {} end
doc.getTextFromXPointers = function() return "extended passage" end
doc.extendXPointersToSentenceSegment = noop
function view:screenToPageTransform(pos) return pos end
view.highlight.visible_boxes = { { index = 1, rect = { x = 0, y = 0, w = 20, h = 20 } } }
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
local sheets = T.patch("2-kobo-reader-sheets")
local hl = ui.highlight
local note = "saved from the editor"
local function action(page, id)
    for _, row in ipairs(page.rows) do
        if row.id == id then return row end
    end
    error("missing action " .. id)
end
local function begin()
    hl.hold_pos = { x = 10, y = 10 }
    hl.selected_text = { text = "an invented passage", pos0 = "/body/p[1].1", pos1 = "/body/p[1].2" }
    local more = action(sheets.selectionModel(hl).page, "more")
    local extend = action(more.page, "01_select")
    assert(extend.text == "Extend selection")
    extend.callback()
    local item = ui.annotation.annotations[hl.highlight_idx]
    assert(hl.select_mode and item.is_tmp, "fresh selection starts with a temporary mark")
    return item
end
local function start(route)
    hl:onClose()
    ui.annotation.annotations = {}
    local item = begin()
    if not route then return item end
    item.color, item.drawer, item.datetime = "blue", "underscore", "2026-12-01 10:00:00"
    if route == "direct" then
        hl:editNote(1)
    else
        package.loaded.fern_panel_pages.marks.open({ ui = ui })
        tap(top(), marks.list(marks.book(ui)):all()[1].id)
        assert(top():control("note").enabled ~= false, "Add note stays available")
        tap(top(), "note")
    end
    write(top(), "note", note)
    tap(top(), "save")
    T.eq(item.note, note, "Save writes the note")
    T.check(not item.is_tmp and hl.select_mode, "Save makes the start permanent without ending selection")
    while #k.ui.windows() > 0 do k.ui.manager:close(top()) end
    return item
end
local Event = require("ui/event")
local function disk()
    ui:handleEvent(Event:new("SaveSettings"))
    assert(ui.doc_settings:flush(nil, true), "write metadata")
    return DocSettings:open(doc.file):readSetting("annotations")
end
local function reopen()
    hl:onClose()
    hl.select_mode, hl._fern_selection, hl.highlight_idx = false, nil, nil
    ui:handleEvent(Event:new("CloseDocument"))
    disk()
    ui.annotation = member(Annotation, {})
    ui.doc_settings = DocSettings:open(doc.file)
    ui.annotation:onReadSettings(ui.doc_settings)
    return ui.annotation.annotations
end
local function question()
    assert(hl:onTapSelectModeIcon())
    return top()
end
local function hit(x)
    return hl:onTap(nil, { pos = { x = x, y = 10 } })
end
-- A direct flush, automatic annotation export, and the two consumers of the
-- live list must agree about a start, just as they do on the base.
start().is_tmp = nil
reopen()
T.module("ui/widget/bookstatuswidget", {})
T.module("apps/filemanager/filemanager", { showDeleteFileDialog = noop })
local status = member(require("apps/reader/modules/readerstatus"), {})
begin()
ui.bookmark:toggleBookmark(3)
status:deleteFile()
local function savedBookmarks()
    local count = 0
    for _, item in ipairs(DocSettings:open(doc.file):readSetting("annotations")) do
        if not item.drawer then count = count + 1 end
    end
    return count
end
T.eq(savedBookmarks(), 1, "direct save includes a bookmark added during selection")
disk()
ui.bookmark:toggleBookmark(3)
status:deleteFile()
T.eq(savedBookmarks(), 0, "direct save does not restore a removed bookmark")
tap(question(), "stop")

T.module("lua-ljsqlite3/init", {})
T.module("dispatcher", {})
T.module("readerprogress", {})
T.module("readhistory", {})
T.module("document/documentregistry", {})
T.module("ui/widget/booklist", { getBookInfo = function() return { pages = 3 } end })
local Statistics = dofile(T.stock() .. "/plugins/statistics.koplugin/main.lua")
local Clipping = dofile(T.stock() .. "/plugins/exporter.koplugin/clip.lua")
local statistics = setmetatable({ settings = { is_enabled = true }, data = { highlights = 0, notes = 0 } },
    { __index = Statistics })
ui.statistics = statistics
ui.doc_props.title = "Invented"
local unfinished = start()
G_reader_settings:saveSetting("annotations_export_on_closing", true)
local metadata = disk()
G_reader_settings:delSetting("annotations_export_on_closing")
local exported = require("luasettings"):open(ui.annotation:getExportAnnotationsFilepath()):readSetting("annotations")
T.check(exported and #exported == 1 and exported[1].text == unfinished.text,
    "automatic export includes the only start")
local clipped = Clipping:new{ ui = ui, settings = {} }:parseCurrentDoc().Invented
T.check(#clipped == 1 and clipped[1][1].text == unfinished.text, "Export highlights includes the start")
T.eq(statistics.data.highlights, 1, "Reading statistics counts the start")
T.eq(#metadata, statistics.data.highlights, "the metadata and Reading statistics agree")
tap(question(), "stop")
T.eq(statistics.data.highlights, 0, "Stop selecting removes the unfinished highlight from the count")
ui.statistics = nil
os.remove(ui.annotation:getExportAnnotationsFilepath())

for _, how in ipairs{ "stop", "tap", "complete" } do
    local item = start(how == "tap" and "direct" or "list")
    ui:handleEvent(Event:new("SaveSettings"))
    assert(ui.doc_settings:flush(nil, true))
    T.eq(DocSettings:open(doc.file):readSetting("annotations")[1].note, note, "a flush during selection saves the note")
    if how == "tap" then
        question():dismiss()
        T.check(not item.is_tmp and hl.select_mode, "dismissing the question changes nothing")
        assert(hit(10))
    else
        local q = question()
        T.check(not item.is_tmp and hl.select_mode, "opening the question changes nothing")
        if how == "stop" then
            tap(q, "stop")
        else
            tap(q, "primary") -- Go on
            T.check(hl.select_mode and not item.is_tmp, "Go on keeps the saved start")
            T.check(not hit(30) and hl.select_mode and not item.is_tmp, "a tap elsewhere changes nothing")
            hl.hold_pos = { x = 30, y = 10 }
            hl.selected_text = { text = "end", pos0 = "/body/p[1].3", pos1 = "/body/p[1].4" }
            hl:onHoldRelease()
            assert(hl.highlight_dialog == top() and top().name == "kobo_selection_sheet")
            T.eq(hl.selected_text.note, note, "the completed selection carries the note")
            local highlight = action(top():page(), "02_highlight")
            assert(highlight.enabled ~= false)
            highlight.callback()
        end
    end
    T.check(not hl.select_mode, how .. " ends selection")
    local saved = ui.annotation.annotations[1]
    T.check(saved and not saved.is_tmp and saved.note == note, how .. " keeps the saved note")
    local list = reopen()
    T.eq(#list, 1, how .. " leaves one mark")
    T.eq(list[1] and list[1].note, note, how .. " keeps the note after reopening")
    T.eq(list[1] and list[1].pos1, how == "complete" and "/body/p[1].4" or "/body/p[1].2", how .. " saves the right range")
end
for _, how in ipairs{ "stop", "tap" } do
    start()
    if how == "tap" then hit(10) else tap(question(), "stop") end
    T.check(not hl.select_mode and #reopen() == 0, how .. " still drops an empty start")
end

local Geom = require("ui/geometry")
local function tapSheet(sheet, id)
    for _, target in ipairs(sheet.targets) do
        if target.id == id then
            return sheet:handleEvent(Event:new("Gesture", { ges = "tap", pos = target.screen:center() }))
        end
    end
    error("missing target " .. id)
end
local function selectEnd(pos1)
    hl.hold_pos = { x = 30, y = 30 }
    hl.selected_text = { text = "end", pos0 = "/body/p[1].3", pos1 = pos1 }
    hl:onHoldRelease()
    return top()
end
for _, how in ipairs{ "beside", "Back", "Cancel" } do
    local item = start("direct")
    local date, color, drawer = item.datetime, item.color, item.drawer
    local sheet = selectEnd("/body/p[1].4")
    if how == "beside" then
        sheet:handleEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = 0, y = 0 } }))
    elseif how == "Back" then
        tapSheet(sheet, "more")
        k.ui.manager:sendEvent(Event:new("Back"))
    else
        tapSheet(sheet, "close")
    end
    T.check(not hl.highlight_dialog and not hl.hold_pos, how .. " clears the end and closes the sheet")
    T.check(hl.select_mode and ui.annotation.annotations[1] == item, how .. " keeps the same start active")
    if hl.select_mode then
        if how == "Back" then
            tapSheet(selectEnd("/body/p[1].5"), "02_highlight")
            T.check(not hl.select_mode, "choosing Highlight ends selection")
        else
            tap(question(), "stop")
            T.check(not hl.select_mode, "Stop selecting ends selection after dismissal")
        end
    end
    local list = reopen()
    T.eq(#list, 1, how .. " leaves one saved mark")
    local saved = list[1] or {}
    T.eq(saved.pos1, how == "Back" and "/body/p[1].5" or "/body/p[1].2", how .. " saves the right range")
    T.eq(saved.note, note, how .. " preserves the note")
    T.eq(saved.datetime, date, how .. " preserves the date")
    T.eq(saved.color, color, how .. " preserves the color")
    T.eq(saved.drawer, drawer, how .. " preserves the style")
end
start()
tapSheet(selectEnd("/body/p[1].4"), "close")
T.check(hl.select_mode and hit(10) and #reopen() == 0, "tapping the start after dismissal drops an empty start")

-- A native action that leaves the sheet open still counts as choosing.
local chosen
hl:addToHighlightDialog("13_test_action", function()
    return { text = "Test action", callback = function() chosen = true end }
end)
start("direct")
local choices = selectEnd("/body/p[1].4")
tapSheet(choices, "more")
tapSheet(choices, "text_tools")
tapSheet(choices, "13_test_action")
tapSheet(choices, "close")
T.check(chosen and not hl.select_mode and #reopen() == 1, "a choice ends selection and leaves the saved mark")

local function original(list, why)
    local item = list[1] or {}
    T.check(#list == 1 and not item.is_tmp and item.pos0 == "/body/p[1].1" and item.pos1 == "/body/p[1].2"
        and item.text == "an invented passage" and item.note == note and item.datetime == "2026-12-01 10:00:00"
        and item.color == "blue" and item.drawer == "underscore", why)
end
start()
local saved_start = disk()
T.check(#saved_start == 1 and saved_start[1].is_tmp, "sleep before an end writes the temporary start")
local reopened_start = reopen()
T.check(#reopened_start == 1 and not reopened_start[1].is_tmp, "reopening makes an unfinished start ordinary")
begin()
tap(question(), "stop")
T.check(#reopen() == 1, "a later selection leaves the reopened start alone")
ui.search = { searchText = function(_, text) T.eq(text, "extended passage", "Find in book gets the range") end }
begin()
local search = selectEnd("/body/p[1].4")
tapSheet(search, "more")
tapSheet(search, "12_search")
T.check(#reopen() == 1, "Find in book leaves the reopened start alone")
start()
tapSheet(selectEnd("/body/p[1].4"), "close")
local retried = reopen()
T.check(#retried == 1 and not retried[1].is_tmp, "closing after a retry preserves the start")
start("direct")
original(reopen(), "closing before an end leaves an ordinary saved note")
hl.hold_pos = { x = 30, y = 10 }
hl.selected_text = { text = "unsaved", pos0 = "/body/p[1].3", pos1 = "/body/p[1].4" }
hl:startSelection()
hl:onClose()
assert(ui.doc_settings:flush(nil, true))
local flushed = DocSettings:open(doc.file):readSetting("annotations")
T.check(#flushed == 2 and flushed[1].note == note and flushed[2].is_tmp,
    "a direct flush saves both the ordinary mark and the unfinished start")
tap(question(), "stop")
start("direct")
selectEnd("/body/p[1].4")
original(disk(), "the flush before sleep keeps the start with the choices still open")
original(reopen(), "raw close before switching books, reloading or Exit keeps the original")
ui.dictionary = { onLookupWord = function(_, text) T.eq(text, "extended passage", "Dictionary gets the range") end }
for _, id in ipairs{ "12_search", "06_dictionary", "04_add_note", "02_highlight", "save" } do
    for _, retry in ipairs{ false, true } do
        local item = start("direct")
        if retry then
            tapSheet(selectEnd("/body/p[1].4"), "close")
            original(disk(), "restart after dismissal keeps the ordinary start")
        end
        if hl.select_mode then
            doc.extendXPointersToSentenceSegment = function()
                return { text = "whole sentence", pos0 = "/body/p[1].0", pos1 = "/body/p[1].9" }
            end
            local sheet = selectEnd("/body/p[1].5")
            if id == "12_search" then tapSheet(sheet, "more") end
            tapSheet(sheet, id == "save" and "04_add_note" or id)
            if id == "04_add_note" or id == "save" then
                original(disk(), "the note editor has not committed the range")
                write(top(), "note", "new note")
                tap(top(), id == "save" and "save" or "cancel")
            end
            if id == "02_highlight" or id == "save" then
                local expected = id == "save" and "new note" or note
                local list = reopen()
                local saved = list[1] or {}
                T.check(#list == 1 and not saved.is_tmp and saved.note == expected and saved.drawer == item.drawer
                    and saved.color == item.color and saved.datetime == item.datetime and saved.datetime_updated
                    and saved.pos0 == "/body/p[1].0" and saved.pos1 == "/body/p[1].9" and saved.text == "whole sentence",
                    id .. " keeps metadata after sentence expansion, retry=" .. tostring(retry))
                if #list == 1 then
                    package.loaded.fern_reading_annotations.deleteHighlight(hl, 1)
                    package.loaded.kobo_undo.current():runUndo()
                    local restored = reopen()
                    T.check(#restored == 1 and restored[1].note == expected and restored[1].pos1 == "/body/p[1].9",
                        "Undo restores one finished mark")
                end
            else
                original(reopen(), id .. " preserves the original, retry=" .. tostring(retry))
            end
            doc.extendXPointersToSentenceSegment = noop
        end
    end
end

start("direct")
local again = selectEnd("/body/p[1].4")
tapSheet(again, "more")
tapSheet(again, "01_select")
original(disk(), "choosing Extend selection again does not commit a range")
if hl.select_mode then hit(10) end
original(reopen(), "tapping the start after a retry preserves the saved note")
start("direct")
tapSheet(selectEnd("/body/p[1].4"), "04_add_note")
local editor = top()
local previous = ui.annotation.annotations
ui.document, ui.annotation.annotations = {}, {}
tap(editor, "save")
T.eq(#ui.annotation.annotations, 0, "a late Save cannot write to another book")
ui.document, ui.annotation.annotations = doc, previous
original(reopen(), "a late Save leaves the original in the previous book")
start()
tapSheet(selectEnd("/body/p[1].4"), "04_add_note")
T.eq(#disk(), 0, "an unsaved range in the editor stays out of the file")
tap(top(), "cancel")
T.eq(#reopen(), 0, "Cancel leaves no new mark")

-- A previous version could write a temporary flag even on a saved start.
for _, with_note in ipairs{ true, false } do
    local item = start("direct")
    if not with_note then item.note = nil end
    item.is_tmp = true
    ui.doc_settings:saveSetting("annotations", { item })
    assert(ui.doc_settings:flush(nil, true))
    hl.select_mode, hl._fern_selection = false, nil
    ui.doc_settings = DocSettings:open(doc.file)
    ui.annotation:onReadSettings(ui.doc_settings)
    local old = ui.annotation.annotations[1]
    T.check(old and not old.is_tmp, "even an ambiguous legacy mark becomes permanent")
    hl:startSelection(1)
    hl.hold_pos = { x = 30, y = 30 }
    hl.selected_text = { text = "end", pos0 = "/body/p[1].3", pos1 = "/body/p[1].5" }
    hl:onHoldRelease()
    if hl.highlight_dialog then
        tapSheet(top(), "more")
        tapSheet(top(), "12_search")
    end
    local list = reopen()
    T.check(#list == 1 and list[1].pos1 == "/body/p[1].5" and list[1].note == item.note and not list[1].is_tmp,
        "Extend after reopening treats the old mark as saved")
end

-- A different mark with an overlapping range must never become the replacement target.
start("direct")
local pending = selectEnd("/body/p[1].5")
local other = { page = "/body/p[1].0", pos0 = "/body/p[1].0", pos1 = "/body/p[1].3", pageno = 3,
    text = "other", note = "untouched", drawer = "lighten", datetime = "2026-12-01 10:00:00" }
table.insert(ui.annotation.annotations, 1, other)
tapSheet(pending, "02_highlight")
local both = reopen()
T.check(#both == 2 and both[1].note == "untouched" and both[2].pos1 == "/body/p[1].5" and both[2].note == note,
    "replacement follows identity past an overlapping mark")

-- A second delivery of the same callback cannot stop a later selection.
start()
local old = question():control("stop").run
old()
local next_start = start()
old()
T.check(hl.select_mode and ui.annotation.annotations[1] == next_start, "ignore a late stop")
tap(question(), "stop")

-- Browse annotations can remove the starting mark or shift another into its slot.
start()
table.remove(ui.annotation.annotations, 1)
tap(question(), "stop")
T.check(not hl.select_mode, "stop after removal")
start()
local other = { is_tmp = true, note = "another mark" }
ui.annotation.annotations[1] = other
hit(10)
T.check(not hl.select_mode and ui.annotation.annotations[1] == other and other.is_tmp, "a replacement is untouched")
-- PDF rendering and storage are native. Exercise the reader's actual
-- single-page and multi-page writes with a log at the document boundary.
ui.paging, ui.rolling = {}, nil
doc.is_pdf, doc.info.has_pages, hl.highlight_write_into_pdf = true, true, true
doc.file, file = directory .. "/invented.pdf", directory .. "/metadata.pdf.lua"
ui.doc_settings = DocSettings:open(doc.file)
function doc:comparePositions(a, b)
    if a.page ~= b.page then return b.page - a.page end
    return a.x == b.x and 0 or a.x < b.x and 1 or -1
end
function doc:getTextBoxes() return { { { x0 = 0, y0 = 0, x1 = 90, y1 = 10 } } } end
function doc:getPageBoxesFromPositions(_, a, b) return { { x = a.x, y = 0, w = b.x - a.x, h = 10 } } end
function doc:getTextFromPositions(a, b) return { text = "passage", pboxes = self:getPageBoxesFromPositions(a.page, a, b) } end
function view:pageToScreenTransform(_, pos) return pos end
local writes = {}
for _, method in ipairs{ "saveHighlight", "deleteHighlight", "updateHighlightContents" } do
    doc[method] = function(_, page, item, contents)
        writes[#writes + 1] = method .. page .. ":" .. (contents or item.pboxes[1].w)
    end
end
local function fragment(page, x)
    hl.hold_pos = { page = page, x = x, y = 0 }
    local last = { page = page, x = x + 10, y = 0 }
    hl.selected_text = doc:getTextFromPositions(hl.hold_pos, last)
    hl.selected_text.pos0, hl.selected_text.pos1 = hl.hold_pos, last
end
local function pdfEnd()
    fragment(2, 20)
    hl:onHoldRelease()
    return top()
end
ui.annotation.annotations = {}
fragment(1, 10)
hl:startSelection()
hl:onClose()
local pdf_start = disk()
T.check(table.concat(writes, ",") == "saveHighlight1:10" and #pdf_start == 1 and pdf_start[1].is_tmp,
    "a fresh start uses the same PDF and metadata writes as a highlight")
hl:editNote(1)
write(top(), "note", note)
tap(top(), "save")
T.eq(table.concat(writes, ","), "saveHighlight1:10,updateHighlightContents1:" .. note, "a saved note embeds the start once")
writes = {}
tapSheet(pdfEnd(), "close")
local first = disk()[1]
T.check(#writes == 0 and first and first.pos1.x == 20 and first.note == note, "PDF dismissal leaves the original alone")
if hl.select_mode then
    tapSheet(pdfEnd(), "04_add_note")
    tap(top(), "cancel")
    local list = reopen()
    T.check(#writes == 0 and #list == 1 and list[1].pos1.page == 1 and list[1].note == note,
        "Cancel leaves the original PDF mark and metadata alone")
end
if ui.annotation.annotations[1] then
    hl:startSelection(1)
    fragment(2, 20)
    hl:onHoldRelease()
    local list = reopen()
    T.eq(table.concat(writes, ","), "deleteHighlight1:10,saveHighlight1:80,saveHighlight2:30,updateHighlightContents1:"
        .. note .. ",updateHighlightContents2:" .. note, "replace the embedded PDF mark and write its note on both pages")
    T.check(#list == 1 and list[1].pos1.page == 2 and list[1].note == note, "one multi-page note in the reopened PDF metadata")
end
T.finish()
