-- run-host:
-- covers: patches/2-fern-home-progress.lua patches/2-kobo-home-sheets.lua
-- covers: patches/storyteller-home/StorytellerBookActions.lua patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- tier: everyday
-- A Reading status the reader chose, on the Reading progress ribbon at 0%. KOReader's own book list and status
-- actions, Fern's own reset and bulk status, and the patch (2-fern-home-progress.lua). The sidecars are kept in
-- memory; the widgets are stand-ins. ribbon.lua has the ribbon itself.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local patches, stock = T.repo .. "/patches/", T.stock()
local mods = package.loaded

local check, eq = T.check, T.eq
local function section(fn)
    local ok, err = pcall(fn)
    if not ok then check(false, "section stopped: " .. tostring(err)) end
end
local function copy(value)
    if type(value) ~= "table" then return value end
    local result = {}
    for key, inner in pairs(value) do result[key] = copy(inner) end
    return result
end

-- ── Stand-ins ───────────────────────────────────────────────────────────
local store = {}
G_reader_settings = { -- luacheck: ignore
    readSetting = function(_, key, default) if store[key] == nil then return default end; return store[key] end,
    saveSetting = function(_, key, value) store[key] = value end,
    isTrue = function(_, key) return store[key] == true end,
    nilOrTrue = function(_, key) return store[key] ~= false end,
}
-- Any widget or module this test has no use for.
local stand_in = {}
setmetatable(stand_in, { __index = function() return stand_in end, __call = function() return stand_in end })
local real = {
    ["ui/widget/booklist"] = stock .. "/frontend/ui/widget/booklist.lua",
    ["apps/filemanager/filemanagerutil"] = stock .. "/frontend/apps/filemanager/filemanagerutil.lua",
}
table.insert(package.loaders, 2, function(name)
    if real[name] then return assert(loadfile(real[name])) end
    return function() return stand_in end
end)
mods.gettext = setmetatable({ pgettext = function(_, text) return text end }, { __call = function(_, text) return text end })
mods["ui/widget/menu"] = { extend = function(_, class) return class end }
mods["libs/libkoreader-lfs"] = { attributes = function() return "file" end }
-- UIManager: tasks run by hand, refreshes counted.
local UI = setmetatable({ tasks = {}, dirty = 0 }, { __index = stand_in })
function UI:nextTick(fn) self.tasks[#self.tasks + 1] = fn end
function UI:setDirty() self.dirty = self.dirty + 1 end
function UI:run()
    while self.tasks[1] do table.remove(self.tasks, 1)() end
end
mods["ui/uimanager"] = UI
mods.kobo_reader_chrome = { homePath = function() return "/books" end }
local registered = {}
mods.userpatch = { registerPatchPluginFunc = function(_, fn) registered[#registered + 1] = fn end }

-- Sidecars: what is on the storage is a copy, so only a flush changes it.
local disk, flushes, opens = {}, 0, 0
local storage_full = false -- true: no sidecar can be written
local DocSettings = {}
mods.docsettings = DocSettings
function DocSettings.hasSidecarFile(_, path) return disk[path] ~= nil end
function DocSettings.open(_, path)
    opens = opens + 1
    local doc = { data = copy(disk[path]) or {}, source_candidate = disk[path] and "sidecar" or nil }
    doc.data.doc_path = path
    function doc:readSetting(key, default)
        if self.data[key] == nil then self.data[key] = default end
        return self.data[key]
    end
    function doc:isTrue(key) return self.data[key] == true end
    function doc:saveSetting(key, value) self.data[key] = value; return self end
    function doc:delSetting(key) self.data[key] = nil; return self end
    function doc:flush()
        if storage_full then return end
        flushes = flushes + 1
        disk[path] = copy(self.data)
        return "folder"
    end
    function doc:purge() disk[path] = nil end
    return doc
end

local M = dofile(patches .. "2-fern-home-progress.lua")
local BookList = require("ui/widget/booklist")
local util = require("apps/filemanager/filemanagerutil")
mods.mosaicmenu = {}
registered[1]()
local Actions = assert(loadfile(patches .. "storyteller-home/StorytellerBookActions.lua"))(patches)
local resetReadingProgress = assert(M._upvalue(Actions.open, "resetReadingProgress", 1))

local BOOK = "/books/Lanterns.epub"
local chooser = { _storyteller_home = {} }
local function sheet(open) chooser._storyteller_home.book_popup = open and {} or nil end
local function fresh(sidecar)
    for key in pairs(store) do store[key] = nil end
    for key in pairs(disk) do disk[key] = nil end
    for key in pairs(BookList.book_info_cache) do BookList.book_info_cache[key] = nil end
    disk[BOOK], flushes, storage_full = copy(sidecar), 0, false
    mods["apps/filemanager/filemanager"] = { instance = { file_chooser = chooser } }
    mods["apps/reader/readerui"] = nil
    sheet(true)
end
local function shown(path)
    local progress = M.progressOf(path or BOOK)
    return progress and (progress.done and "seal" or M.label(progress))
end
local function restart() for key in pairs(BookList.book_info_cache) do BookList.book_info_cache[key] = nil end end
-- The rows of the Reading status page, made as the Home book sheet makes them.
local function rows(done)
    local opened = DocSettings:hasSidecarFile(BOOK)
    return util.genStatusButtonsRow(opened and BookList.getDocSettings(BOOK) or BOOK, done or function() end)
end
local INDEX = { reading = 1, abandoned = 2, complete = 3 }
local function choose(status)
    local row = rows()[INDEX[status]]
    check(row.enabled, status .. " can be tapped")
    row.callback()
end
local function without(sidecar)
    sidecar = copy(sidecar)
    sidecar.summary, sidecar.doc_path = nil, nil
    return sidecar
end
local function same(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for key, value in pairs(a) do if not same(value, b[key]) then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true
end
-- What KOReader leaves for a book opened and closed on its first page: the page
-- over the page count, which is above zero.
local OPENED = { summary = { status = "reading", modified = "2026-12-20" }, percent_finished = 1 / 90,
    last_xpointer = "/body/p[1].0", annotations = { { text = "a calm bay", note = "Ask Rowan" } }, doc_pages = 90 }
-- The same book after Reset reading progress.
local RESET = copy(OPENED)
RESET.percent_finished, RESET.last_xpointer = 0, nil

-- ── A book that was never opened ────────────────────────────────────────
for status, want in pairs{ reading = "0%", abandoned = "0%", complete = "seal" } do
    section(function()
        fresh()
        eq(shown(), "TO\nREAD", "never opened")
        choose(status)
        eq(shown(), want, status .. ": at once")
        eq(flushes, 1, status .. ": one write, KOReader's own")
        restart()
        eq(shown(), want, status .. ": after a restart")
        eq(disk[BOOK].percent_finished, nil, status .. ": no Reading position is made up")
        eq(disk[BOOK].last_xpointer, nil, status .. ": nor a place")
    end)
end

-- ── A book that was opened ──────────────────────────────────────────────
section(function()
    fresh(OPENED)
    eq(shown(), "1%", "opened and closed on its first page: a percentage, no To read")
    check(not rows()[1].enabled, "its Reading row is KOReader's")
    choose("abandoned")
    eq(shown(), "1%", "On hold never replaces a percentage")
    choose("reading")
    eq(shown(), "1%", "nor does Reading")
end)

-- ── A book that was reset ───────────────────────────────────────────────
section(function()
    fresh(OPENED)
    check(resetReadingProgress(BOOK), "reset")
    RESET.summary.modified = disk[BOOK].summary.modified
    check(same(without(disk[BOOK]), without(RESET)) and same(disk[BOOK].summary, RESET.summary),
        "what the reset leaves")

    fresh(RESET)
    eq(shown(), "TO\nREAD", "reset: the reset's own Reading is no choice")
    eq(rows()[1].text, "Reading  ✓", "Reading keeps its check")
    choose("reading") -- checks that the row can be tapped
    eq(shown(), "0%", "Reading chosen")
    check(not rows()[1].enabled, "then it is the current status, as in KOReader")
    restart()
    eq(shown(), "0%", "Reading, after a restart")
    check(same(without(disk[BOOK]), without(RESET)), "highlights and notes stay, and no place is made up")
    choose("complete")
    eq(shown(), "seal", "Finished keeps its seal")
    choose("reading")
    eq(shown(), "0%", "back from Finished")
    choose("abandoned")
    eq(shown(), "0%", "On hold")
    restart()
    eq(shown(), "0%", "On hold, after a restart")
    eq(disk[BOOK].summary[M.CHOSEN], nil, "On hold needs no mark")

    fresh(RESET)
    store[M.SETTING] = false
    check(not rows()[1].enabled, "ribbon off: the page is KOReader's")
    choose("abandoned")
    eq(M.paint({}, { x = 0, y = 0, w = 200, h = 300 }, M.progressOf(BOOK)), nil, "and still no ribbon")
    fresh(RESET)
    sheet(false)
    check(not rows()[1].enabled, "KOReader's own dialogs stay as they are")
end)

-- A sidecar with a link and no status, as a Storyteller download has.
section(function()
    fresh({ storyteller_book_uuid = "invented" })
    eq(shown(), "TO\nREAD", "a new download")
    choose("reading")
    eq(shown(), "0%", "a new download marked Reading")
    eq(disk[BOOK].storyteller_book_uuid, "invented", "keeps its link")
end)

-- ── What is not a choice ────────────────────────────────────────────────
section(function()
    -- The review dialog of Book information saves the same summary.
    fresh(RESET)
    local doc = BookList.getDocSettings(BOOK)
    local summary = doc:readSetting("summary")
    summary.rating, summary.note = 4, "Calm"
    util.saveSummary(doc, summary)
    BookList.setBookInfoCacheProperty(BOOK, "rating", 4)
    eq(shown(), "TO\nREAD", "a rating leaves To read")
    restart()
    eq(shown(), "TO\nREAD", "a rating, after a restart")
    choose("reading")
    doc = BookList.getDocSettings(BOOK)
    summary = doc:readSetting("summary")
    summary.rating = 5
    util.saveSummary(doc, summary)
    restart()
    eq(shown(), "0%", "a rating after the choice keeps it")
    fresh()
    util.saveSummary(BOOK, { rating = 3 })
    BookList.setBookInfoCacheProperty(BOOK, "been_opened", true)
    eq(shown(), "TO\nREAD", "a rating of a book never opened")
end)

-- ── Opening the book ────────────────────────────────────────────────────
section(function()
    local function open()
        sheet(false)
        mods["apps/filemanager/filemanager"].instance = nil
        local doc = DocSettings:open(BOOK)
        local summary = doc:readSetting("summary", {})
        if not summary.status then summary.status = "reading" end -- as ReaderUI does
        BookList.setBookInfoCache(BOOK, doc) -- before ReaderUI.instance is set
        mods["apps/reader/readerui"] = { instance = { document = { file = BOOK }, doc_settings = doc } }
        return doc
    end
    fresh()
    choose("reading")
    open():flush()
    eq(shown(), "0%", "a chosen status survives the first opening")
    fresh()
    local doc = open()
    doc:flush()
    eq(disk[BOOK].summary.status, "reading", "KOReader sets Reading as a book opens")
    eq(disk[BOOK].summary[M.CHOSEN], nil, "opening alone chooses nothing")
    -- Chosen in the book itself, on KOReader's Book status page.
    doc = open()
    BookList.setBookInfoCacheProperty(BOOK, "status", "reading")
    doc:readSetting("summary").status = "reading"
    doc:flush()
    eq(shown(), "0%", "Reading chosen in the book")
    restart()
    eq(shown(), "0%", "Reading chosen in the book, after a restart")
    -- Chosen after a reset: opening at the start is not a second reset.
    fresh({ summary = { status = "reading", [M.CHOSEN] = true }, percent_finished = 0 })
    BookList.getBookInfo(BOOK)
    flushes = 0
    open()
    eq(flushes, 0, "opening a book at its start writes nothing")
    eq(shown(), "0%", "and keeps the choice")
end)

-- ── Reset reading progress ──────────────────────────────────────────────
section(function()
    fresh(OPENED)
    disk[BOOK].percent_finished = 0.4
    choose("abandoned")
    choose("reading")
    eq(shown(), "40%", "chosen at 40%")
    check(resetReadingProgress(BOOK), "reset")
    eq(shown(), "TO\nREAD", "a reset book starts over with To read")
    restart()
    eq(shown(), "TO\nREAD", "after a restart too")
    check(same(disk[BOOK].annotations, OPENED.annotations), "the reset keeps highlights and notes")
    choose("reading")
    eq(shown(), "0%", "and Reading can be chosen again")
    sheet(true)
    restart()
    BookList.getDocSettings(BOOK)
    eq(shown(), "0%", "the sheet's own reading of the sidecar is no reset")

    -- The reset is saved, but the write that removes the mark fails.
    fresh(OPENED)
    choose("abandoned")
    choose("reading")
    local setInfo = BookList.setBookInfoCache
    BookList.setBookInfoCache = function(...)
        storage_full = true
        return setInfo(...)
    end
    local ok, saved = pcall(resetReadingProgress, BOOK)
    BookList.setBookInfoCache = setInfo
    check(ok and saved, "the reset itself was saved")
    eq(disk[BOOK].percent_finished, 0, "the book starts over")
    local before = shown()
    restart()
    eq(before, shown(), "the ribbon is the same after a restart")
end)

-- ── Several books: Select books and its Undo ────────────────────────────
mods.kobo_theme = stand_in
local bulkStatus
for _, fn in pairs(dofile(patches .. "2-kobo-home-sheets.lua")) do
    bulkStatus = bulkStatus or type(fn) == "function" and M._upvalue(fn, "bulkStatus", 4)
end
assert(bulkStatus, "Fern's bulk status")
local undo
mods.kobo_undo = { show = function(spec) undo = spec.undo end }
local NEW = "/books/Harbor.epub"
local function set(status)
    bulkStatus({ refresh = function() end, visible = true }, { selected_files = { [BOOK] = true, [NEW] = true } },
        status, BookList, function() end)
end
section(function()
    fresh(RESET)
    sheet(false)
    set("abandoned")
    eq(shown() .. " " .. shown(NEW), "0% 0%", "On hold for both")
    undo()
    eq(shown() .. " " .. shown(NEW), "TO\nREAD TO\nREAD", "Undo brings To read back")
    check(same(disk[BOOK].summary, RESET.summary) and disk[NEW] == nil, "and leaves no mark behind")
    set("reading")
    eq(shown(NEW), "0%", "Reading for a book never opened")
    undo()
    eq(shown(NEW), "TO\nREAD", "undone")
end)

-- ── A tile that stays ───────────────────────────────────────────────────
section(function()
    fresh()
    local tile = {}
    BookList.getBookInfo(BOOK)
    eq(M.label(M.tileProgress(tile, BOOK)), "TO\nREAD", "a tile of the Home folder view")
    choose("reading")
    eq(M.label(M.tileProgress(tile, BOOK)), "0%", "shows the new status in its next paint")
    choose("complete")
    eq(M.tileProgress(tile, BOOK).done, true, "Finished too")
    restart()
    opens = 0
    eq(M.tileProgress(tile, BOOK).done, true, "and keeps it while the cache is empty")
    eq(opens, 0, "without reading a file in the paint")
    UI:run()
end)

-- The Home folder view keeps its tiles while it is open, also through Undo,
-- which empties the cache for the books it changes back.
section(function()
    fresh(RESET)
    sheet(false)
    local painted = {}
    local paint = M.paint
    M.paint = function(_, bounds, progress)
        painted[bounds.path] = progress and (progress.done and "seal" or M.label(progress))
    end
    local grid = { page = 1, panel = { visible = true }, manager = {}, items = {} }
    for i, path in ipairs{ BOOK, NEW } do
        grid.items[i] = { is_file = true, path = path, _fern_bounds = { path = path } }
    end
    function grid:pageItems() return 1, #self.items end -- luacheck: ignore
    local function view()
        opens, painted = 0, {}
        M.paintFolder(grid, {})
        eq(opens, 0, "a paint of the folder reads no file")
        return tostring(painted[BOOK]) .. " " .. tostring(painted[NEW])
    end
    view()
    UI:run()
    eq(view(), "TO\nREAD TO\nREAD", "the folder as it opened")
    set("abandoned")
    eq(view(), "0% 0%", "On hold for both")
    eq(#UI.tasks, 0, "the cache had the answer")
    undo()
    view()
    UI.dirty = 0
    UI:run()
    check(UI.dirty > 0, "after Undo the tiles are painted again")
    eq(view(), "TO\nREAD TO\nREAD", "Undo shows without opening the folder again")
    eq(#UI.tasks, 0, "and nothing more is read")
    M.paint = paint
end)

T.finish()
