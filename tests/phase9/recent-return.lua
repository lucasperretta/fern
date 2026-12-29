-- run-host:
-- covers: patches/*.lua patches/storyteller-home/*.lua patches/fern-shelf-icons/*.svg
-- covers: patches/kobo-menu-icons/*/*.svg assets/home-backgrounds/* tests/support/*.lua
-- covers: tests/home/s*/*.lua tests/phase9/support/*.lua icons/lucide-fine/*.svg
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local lists = T.use("lists")

-- The host has no CREngine. Load the native reader lifecycle and the book
-- modules' save handlers verbatim around the fixture's document boundary.
local function native(path, first, last, bindings)
    path = T.stock() .. "/frontend/apps/reader/" .. path .. ".lua"
    local file = assert(io.open(path))
    local source = file:read("*a")
    file:close()
    local start = assert(source:find(first, 1, true))
    local stop = assert(source:find(last, start + #first, true))
    local _, preceding_lines = source:sub(1, start - 1):gsub("\n", "")
    local chunk = assert(loadstring(string.rep("\n", preceding_lines) .. source:sub(start, stop - 1), "@" .. path))
    setfenv(chunk, setmetatable(bindings, { __index = _G }))()
end

for _, case in ipairs{ "last", "undo", "other" } do
    local L = lists{ books = 2 }
    local path, other = L.path .. "/book01.epub", L.path .. "/book02.epub"
    local ui = L.k.ui.manager
    local read_history = require("readhistory")
    local DocSettings = require("docsettings")
    local WidgetContainer = require("ui/widget/container/widgetcontainer")
    local Event = require("ui/event")
    local ReaderUI = require("apps/reader/readerui")
    local PluginLoader = require("pluginloader")
    local BookList = require("ui/widget/booklist")
    local closed, opened, close_event = false, false, false
    if case == "other" then read_history:addItem(other) end
    L.k.clock = L.k.clock + 1000000
    read_history:addItem(path)
    local old_time = read_history.hist[2] and read_history.hist[2].time
    -- Model an alias resolving to the first book at open. After removal it
    -- points to the remaining book, even when Undo puts the first one back.
    local ffiUtil = require("ffi/util")
    local resolve = ffiUtil.realpath
    local alias, destination = L.path .. "/alias.epub", path
    ffiUtil.realpath = function(file)
        if file == alias then return destination end
        return resolve(file)
    end
    local opened_path = case == "last" and path or alias
    L.read_book(opened_path)
    local reader = L.manager()
    reader.dialog = reader
    reader.handleEvent = WidgetContainer.handleEvent
    reader.propagateEvent = WidgetContainer.propagateEvent
    reader.document.isEdited = function() return false end
    reader.document.close = function() closed = true end
    reader.highlight = {}
    local bindings = {
        ReaderUI = reader, Event = Event, DocSettings = DocSettings, UIManager = ui, Device = L.k.device,
        PluginLoader = PluginLoader, BookList = BookList, logger = require("logger"),
        DocCache = { serialize = function() end },
    }
    L.k.device.notifyBookState = function() end
    native("readerui", "function ReaderUI:saveSettings()", "function ReaderUI:onCloseWidget()", bindings)
    bindings.ReaderUI = ReaderUI
    native("readerui", "function ReaderUI:onCloseWidget()", "function ReaderUI:dealWithLoadDocumentFailure()", bindings)
    reader.onCloseWidget = ReaderUI.onCloseWidget
    local Rolling, Font = WidgetContainer:extend{}, WidgetContainer:extend{}
    native("modules/readerrolling", "function ReaderRolling:onSaveSettings()", "function ReaderRolling:onReaderReady()", { ReaderRolling = Rolling })
    native("modules/readerfont", "function ReaderFont:onSaveSettings()", "function ReaderFont:onSetFont(", { ReaderFont = Font })
    local rolling = Rolling:new{ ui = reader, view = { footer = { percent_finished = 0.1 } }, xpointer = "/body/p[1].0" }
    local font = Font:new{ ui = reader, font_face = "Old face" }
    local annotation = require("apps/reader/modules/readerannotation"):new{ ui = reader, document = reader.document,
        annotations = { { page = "/body/p[1].0", pos0 = "/body/p[1].0", pos1 = "/body/p[1].4", text = "Saved", drawer = "lighten" } } }
    reader[1], reader[2], reader[3] = rolling, font, annotation
    reader[4] = WidgetContainer:new{ onCloseDocument = function() close_event = true end }
    reader:onFlushSettings()
    T.eq(DocSettings:open(opened_path):readSetting("last_xpointer"), "/body/p[1].0", "an earlier flush wrote real book settings")

    rolling.xpointer, rolling.view.footer.percent_finished, font.font_face = "/body/p[2].0", 0.7, "New face"
    annotation.annotations[2] = { page = "/body/p[2].0", pos0 = "/body/p[2].0", pos1 = "/body/p[2].4",
        text = "New highlight", note = "New note", drawer = "lighten" }
    reader.history:onShowHist()
    L.paint()
    L.hold("book01")
    L.sheets.tap("More actions")
    L.sheets.tap("Select books")
    L.tap("actions")
    L.row("Remove from Recently opened")
    if case == "undo" then L.undo.undo() end
    if L.win() then L.tap("back") end
    local history_file = require("datastorage"):getDataDir() .. "/history.lua"
    T.eq(#dofile(history_file), case == "last" and 0 or 1, "the history operation reaches disk")

    local FileManager = require("apps/filemanager/filemanager")
    FileManager.showFiles = function() opened = true end -- screen boundary after a successful reader close
    L.k.clock = L.k.clock + 1000000
    destination = other
    ui:show(reader)
    package.loaded.kobo_reader_chrome.goHome(reader, false)
    -- A sentinel ends a successful loop. An error before it exits run instead.
    ui:nextTick(function() ui._exit_code = 0 end)
    local ok, err = pcall(ui.run, ui)
    local saved = DocSettings:open(opened_path)
    local marks = saved:readSetting("annotations") or {}
    T.check(ok, case .. " Home must not unwind the input loop: " .. tostring(err))
    T.check(opened and closed and close_event, case .. " Home must close the reader and show Home")
    T.eq(saved:readSetting("last_xpointer"), rolling.xpointer, case .. " reading position survives reopening book settings")
    T.eq(saved:readSetting("percent_finished"), 0.7, case .. " reading progress was saved")
    T.eq(saved:readSetting("font_face"), "New face", case .. " book settings were saved")
    T.eq(marks[2] and marks[2].text, "New highlight", case .. " new highlight was saved")
    T.eq(marks[2] and marks[2].note, "New note", case .. " new note was saved")
    local history = dofile(history_file)
    T.eq(#history, case == "last" and 0 or 1, "close preserves the chosen list")
    if case == "undo" then
        T.eq(history[1].file, path, "Undo restores the open book")
        T.eq(history[1].time, os.time(), "close still timestamps the restored book")
    elseif case == "other" then
        T.eq(history[1].file, other, "only the other book remains")
        T.eq(history[1].time, old_time, "closing a different book preserves the first entry's time")
    end
    L.k.clock = L.k.clock + 1000000
    if ok then read_history:updateLastBookTime(true) end
    if history[1] then T.eq(read_history.hist[1].time, history[1].time, "late call after close changes nothing") end
end

local L = lists{ books = 1 }
local history = require("readhistory")
local unresolved = L.path .. "/missing.epub"
local ffiUtil = require("ffi/util")
local resolve = ffiUtil.realpath
ffiUtil.realpath = function(path)
    if path ~= unresolved then return resolve(path) end
end
L.read_book(unresolved)
history.hist = { { time = 10 } }
history:updateLastBookTime(true)
T.eq(history.hist[1].time, 10, "a missing file never matches an unresolved path")
T.finish()
