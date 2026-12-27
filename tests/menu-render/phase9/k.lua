io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
step("device"); require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local UIManager = require("ui/uimanager")
local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name, bb)
    local path = "/tmp/" .. name .. ".png"
    (bb or screen.bb):writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end
local Theme = dofile("/patches/KoboTheme.lua")
-- The render image has no monospace font. Noto Sans stands in for it.
local Font = require("ui/font")
for _i, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do Font.fontmap[key] = Font.fontmap.cfont end
local Nav = assert(dofile("/patches/FernNavigation.lua"))
UIManager.setDirty = function() end
local function clear()
    while #UIManager._window_stack > 0 do UIManager:close(UIManager._window_stack[#UIManager._window_stack].widget) end
    package.loaded.kobo_undo = nil
end
local prefix
local function shoot(name)
    for _i = 1, 3 do UIManager:_checkTasks() end
    screen.bb:fill(BB.COLOR_WHITE)
    for _i, window in ipairs(UIManager._window_stack) do
        local d = window.widget.dimen
        assert(not d or d.x + d.w <= W and d.y + d.h <= H, name .. " exceeds screen")
        window.widget:paintTo(screen.bb, window.x, window.y)
    end
    screen.bb:setInverse(0)
    emit(prefix .. name)
    screen.bb:setInverse(screen.night_mode and 1 or 0)
    clear()
end
local function each(scenes)
    for _, land in ipairs({ false, true }) do
        W, H = land and 1680 or 1264, land and 1264 or 1680
        screen.bb:free()
        screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
        for _, night in ipairs({ false, true }) do
            screen.night_mode = night
            screen.bb:setInverse(night and 1 or 0)
            Theme.set("palette", "oak")
            Theme.invalidate()
            prefix = (land and "land-" or "up-") .. (night and "night-" or "light-")
            scenes()
        end
    end
end

-- Stock's own classes stand under Fern's; the book and its marks are invented.
for _i, name in ipairs({ "readerbookmark", "readerhighlight" }) do require("apps/reader/modules/" .. name) end
local Undo = assert(dofile("/patches/KoboUndo.lua"))
dofile("/patches/2-fern-reading-highlight-pickers.lua")
local Annotations = assert(dofile("/patches/2-fern-reading-annotations.lua"))
local Marks = assert(Annotations.marks, "FernMarks did not load")
local ReaderBookmark, ReaderHighlight = require("apps/reader/modules/readerbookmark"), require("apps/reader/modules/readerhighlight")
local LONG = "The keeper of the ninth marker counted every boat that never came back from the northern shore, and wrote each name in a book that nobody was allowed to open before the first snow. "
local function marks(o)
    if o.none then return {} end
    local list = {
        { page = 1, chapter = "The Pier", drawer = "lighten", color = "yellow", text = "harbor woke slowly. A single lamp", note = "Return to the pier at low tide." },
        { page = 3, chapter = "The Pier", text = "in The Pier" },
        { page = 8, chapter = "A Folded Chart", drawer = "lighten", color = "green", text = "She opened the box at last. Inside lay a brass key, a folded chart, and a list of names." },
        { page = 10, chapter = "The Ninth Marker", drawer = "underscore", color = "blue", text = "The stones clicked softly, like someone setting a table in the dark.", note = "Compare with the last chapter." },
        { page = 15, chapter = "Rain at Noon", text = "in Rain at Noon" },
        { page = 19, chapter = "The Ferryman’s Rope", drawer = "lighten", color = "yellow", text = "A thing does not come back faster for being watched." },
        { page = 22, chapter = "Names in Brass", drawer = "strikeout", color = "orange", text = "No two drawings agreed about the shape of the northern shore.", text_edited = true },
    }
    if o.one then list = { list[1] } end
    if o.long then
        list[1].text, list[1].note, list[1].chapter = LONG:rep(5), LONG:rep(4), LONG
        list[3].note = LONG
        for i = 1, 60 do list[#list + 1] = { page = 22 + i * 4, chapter = "The Shore", drawer = i % 3 > 0 and "lighten" or nil, color = "blue", text = LONG } end
    end
    for i, item in ipairs(list) do
        item.datetime = ("2026-12-%02d 10:00:00"):format(math.min(28, 13 + i))
        if item.drawer then item.pos0, item.pos1 = "a" .. i, "b" .. i end
    end
    return list
end
local function book(o)
    o = o or {}
    local ui = { doc_props = { display_title = "The Quiet Sea" }, dialog = {}, events = {} }
    ui.handleEvent = function() end
    ui.document = { file = "/books/quiet-sea.epub", is_pdf = false, configurable = {} }
    ui.dictionary = { onShowDictionaryLookup = function() end }
    ui.annotation = { annotations = marks(o) }
    ui.annotation.onExportAnnotations = function() end
    ui.bookmark = setmetatable({ ui = ui, getCurrentPageNumber = function() return 1 end, getBookmarkPageNumber = function(_, a) return a.page end,
        getBookmarkPageString = function(_, page) return tostring(page) end, getLatestBookmark = function() return ui.annotation.annotations[7] end,
        removeItem = function(_, _item, i) table.remove(ui.annotation.annotations, i) end }, { __index = ReaderBookmark })
    ui.highlight = setmetatable({ ui = ui, writePdfAnnotation = function() end }, { __index = ReaderHighlight })
    ui.link = { addCurrentLocationToStack = function() end }
    return ui
end
local function top() return UIManager:getTopmostVisibleWidget() end
local function open(o) return Marks.open(book(o)) end
local function browser(o)
    o = o or {}
    local books = {
        { file = "/books/quiet-sea.epub", doc_settings = { readSetting = function(_, key) return key == "highlight_write_into_pdf" end }, authors = "Mara Ellis", doc_props = { display_title = o.long and LONG or "The Quiet Sea", authors = "Mara Ellis", language = "en" }, enabled = true, annotations = marks(o) },
        { file = "/books/paper-garden.epub", authors = "Ilse Marrow", doc_props = { display_title = "The Paper Garden", authors = "Ilse Marrow", language = "en" }, enabled = true, annotations = {
            { pageno = 41, drawer = "lighten", color = "green", text = "Every letter was folded into the shape of a leaf.", datetime = "2026-12-02 09:00:00" },
            { pageno = 77, text = "in The Greenhouse", datetime = "2026-12-03 09:00:00" } } },
    }
    if o.none then books = {} end
    return { source_key = "history", getBookList = function() return books end, showSourceDialog = function(self)
        local rows = {}
        for i = 1, 8 do rows[i] = { { text = tostring(i), enabled = i ~= 3, callback = function() end, hold_callback = function() end } } end
        Marks.sources(self, { buttons = rows })
    end }
end
local shelf_ui = { doc_props = {}, highlight = setmetatable({}, { __index = ReaderHighlight }), document = nil }
local function browse(o) return Marks.browse(browser(o), {}, shelf_ui) end

each(function()
    package.loaded.kobo_undo = Undo
    local function shot(name) shoot(name); package.loaded.kobo_undo = Undo end
    for _i, state in ipairs({ "one", "none", "long" }) do open{ [state] = true }; shot("marks-" .. state) end
    open(); shot("marks")
    -- With the value stock saves as soon as a book opens.
    G_reader_settings:saveSetting("bookmarks_items_per_page", 14)
    G_reader_settings:saveSetting("bookmarks_items_font_size", 19)
    open{ long = true }; shot("marks-start")
    G_reader_settings:delSetting("bookmarks_items_per_page")
    G_reader_settings:delSetting("bookmarks_items_font_size")
    local l = open(); l.view:activate("segment:note"); shot("marks-notes")
    l = open(); l.query = "zzz"; l:refresh(); shot("marks-nothing")
    l = open(); l:details(l:all()[1]); shot("details-note")
    l = open(); l:details(l:all()[2]); shot("details-bookmark")
    l = open(); l:details(l:all()[7]); shot("details-highlight")
    l = open{ long = true }; l:details(l:all()[1]); shot("details-long")
    l = open(); l:more(l:all()[1], function() end); shot("more")
    l = open(); l.view:activate("menu"); shot("menu")
    l = open{ none = true }; l.view:activate("menu"); shot("menu-none")
    l = open(); l.view:activate("filter"); shot("filter")
    l = open(); l.view:activate("filter"); top():activate("chip:color:yellow"); shot("filter-on")
    l = open(); l.view:activate("search"); shot("search")
    l = open(); l.view:activate("select"); l.sel[l:all()[1].id], l.sel[l:all()[4].id] = true, true; l:refresh(); shot("select")
    l:show(); l.view:activate("select"); l.sel[l:all()[1].id], l.sel[l:all()[4].id] = true, true; l:refresh(); l.view:activate("remove"); shot("remove")
    l = open(); l:askRemove({ l:all()[1] }); shot("remove-one")
    l = browse(); l:askRemove({ l:all()[1] }); shot("remove-pdf")
    l = open(); l:remove({ l:all()[1] }); shot("undo")
    l = open(); l:remove({ l:all()[1] }, true); shot("undo-note")
    -- Writing a note.
    local ui = book()
    local function edit(o, item) return Marks.note(ui, item or ui.annotation.annotations[1], o or {}) end
    edit(nil, ui.annotation.annotations[3]); shot("note-new")
    edit(); shot("note")
    edit{ handed = "El puerto despertó despacio." }; shot("note-added")
    edit{ state = { text = LONG:rep(4) } }; shot("note-long")
    Marks.text(ui, ui.annotation.annotations[7], {}); shot("text")
    -- Translation, with and without a connection.
    local Network, Translator = require("ui/network/manager"), require("ui/translator")
    Network.isOnline = function() return false end
    Translator.getTargetLanguage, Translator.getSourceLanguage = function() return "es" end, function() return "en" end
    Marks.translate("harbor woke slowly. A single lamp", function() end, function() end); shot("translate-fail")
    Network.isOnline = function() return true end
    local Trapper = require("ui/trapper")
    Trapper.wrap = function(_, f) f() end
    Trapper.dismissableRunInSubprocess = function() return true, { { { "El puerto despertó despacio. Una sola lámpara" } }, nil, "en" } end
    Marks.translate("harbor woke slowly. A single lamp", function() end, function() end); shot("translate")
    -- From the Saved note sheet, with the clipboard a Kobo has: Back and Copy.
    local device, sheets = require("device"), package.loaded.kobo_reader_sheets
    local clipboard = device.hasClipboard
    device.hasClipboard = function() return true end
    package.loaded.kobo_reader_sheets = sheets or {}
    ui = book{ long = true }; Marks.fullNote(ui, 1); shot("full-note-long")
    ui = book(); Marks.fullNote(ui, 1); shot("full-note")
    ui = book(); ui.annotation.annotations[1].note = "* Low tide at six\n* Bring the brass key\n\n# Ask Ilse\nWhy the ninth marker?\n[see page 41]"
    Marks.fullNote(ui, 1); shot("full-note-signs")
    device.hasClipboard, package.loaded.kobo_reader_sheets = clipboard, sheets
    -- Stock's highlight windows.
    assert(Nav.fromQuestion{ text = "You are currently in SELECT mode.\nTo finish highlighting, long press where the highlight should end and press the HIGHLIGHT button.\nYou can also exit select mode by tapping on the start of the highlight.", ok_callback = function() end }); shot("extend")
    assert(Nav.fromQuestion{ text = "Are you sure you want to update all highlights?", ok_callback = function() end }); shot("change-all")
    local function spin(title, o)
        o.title_text, o.callback = title, function() end
        assert(Nav.fromSpin(o)); shot("spin-" .. title:gsub("%W+", "-"):lower())
    end
    spin("Gray highlight opacity", { value = 0.2, value_min = 0, value_max = 1, value_step = 0.1, precision = "%.2f", default_value = 0.2 })
    spin("Highlight line height", { value = 90, value_min = 0, value_max = 100, value_step = 1, default_value = 100 })
    local values = {}
    for i, color in ipairs(ReaderHighlight.highlight_colors) do values[i] = color end
    Marks.fromSelector{ values = values, current_value = "yellow", callback = function() end }; shot("color")
    Marks.fromSelector{ values = { { "None", "none" }, { "Side line", "sideline" }, { "Side mark", "sidemark" } }, current_value = "sideline", callback = function() end }; shot("note-marker")
    -- All books.
    browse(); shot("browse")
    browse{ long = true }; shot("browse-long")
    browse{ none = true }; shot("browse-none")
    l = browse(); l.view:activate("filter"); shot("browse-filter")
    l = browse(); l.view:activate("filter"); top():activate("books"); shot("browse-books")
    l = browse(); l.view:activate("filter"); top():activate("type"); shot("browse-type")
    l = browse(); l.view:activate("filter"); top():activate("color"); shot("browse-color")
    l = browse(); l.view:activate("filter"); top():activate("source"); shot("browse-source")
    l = browse(); l.view:activate("search"); shot("browse-search")
    l = browse(); l.src.bookWindow(l, l:all()[1].book); shot("browse-book")
    l = browse(); l.src.bookList(l); shot("browse-list")
    l = browse(); l:details(l:all()[1]); shot("browse-details")
    l = browse(); l:askRemove(l:all()); shot("browse-remove")
end)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
