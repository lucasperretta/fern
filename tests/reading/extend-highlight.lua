-- run-host:
-- covers: patches/*.lua patches/*.patch
-- covers: patches/koreader-v2026.07.1-extend-highlight.patch
-- covers: patches/2-kobo-reader-sheets.lua patches/2-fern-reading-annotations.lua
-- covers: patches/2-fern-reading-lists.lua patches/2-fern-dialogs-quiet.lua patches/KoboUndo.lua
-- covers: patches/FernMarks.lua patches/KoboActionSheet.lua patches/KoboTheme.lua
-- Verify that extending a saved EPUB highlight keeps its metadata.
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
T.patch("2-fern-reading-annotations")
T.patch("2-fern-reading-lists")
local function top() local w = k.ui.windows(); return assert(w[#w]) end
T.patch("KoboActionSheet")
T.patch("2-kobo-reader-sheets")
doc.getScreenBoxesFromPositions = function() return {} end
doc.getTextFromXPointers = function() return "extended passage" end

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

T.finish()
