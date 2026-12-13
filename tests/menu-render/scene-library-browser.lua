-- Render scene: Fern's library and folder screens (2-fern-library-browser.lua,
-- 2-fern-library-folder.lua, the Home sheets and footer above Home, and the
-- Fern panel opened in a folder, 2-kobo-menu-panel.lua), drawn with
-- the same fixtures, fonts and stand-ins as scene-stock-screens.lua, whose
-- header follows. One PNG per screen, named library-<rank>-<id>.
--
-- (scene-stock-screens.lua header:) the original and partly-Fern KOReader screens a Fern user can
-- still reach (the step 1.1 screens inventory), drawn as they look today: the
-- real stock widgets and modules of the pinned v2026.07.1 tree, with the Fern
-- user patches that change them loaded on top (theme, Fern name, opening
-- notice, library icons), at device size (1264 x 1680, color).
-- One PNG per screen, named <rank>-<id> after the inventory row; a "shared-"
-- prefix marks a shared dialog type drawn on its own.
-- Where a stock module can run on stand-ins (ReaderToc, ReaderBookmark,
-- ReaderSearch, ReaderHighlight, FileManager, Translator, Screensaver ...)
-- its own code builds the screen; plugin dialogs that are not in the image
-- (audiobook main.lua, batterystat, statistics) are built from the same
-- widget with the plugin's own parameters, copied with their source line.
-- Fixtures only: books, titles, authors, networks and devices are made up,
-- and nothing reads a real book or touches a radio.
-- The page behind reader screens is a stand-in (serif text, no real footer
-- unless the screen is the footer). The image packs only fonts/noto: when
-- <patches>/fern-render-fonts/ holds DroidSansMono.ttf and symbols.ttf (the
-- stock monospace and symbol fonts, copied there by the 3.1 pipeline) they
-- are used, otherwise Noto Sans stands in and a KOBO_STEP line says so.
-- Run with KOBO_RENDER_SCRIPT=scene-stock-screens.lua, a staged KOBO_PATCHES
-- (stage-patches.sh: patches/ plus the audiobook player files) and a private
-- KOBO_RENDER_OUT. A screen that fails prints "KOBO_STEP failed <id>" and is
-- skipped; the scene still exits cleanly.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
G_reader_settings:saveSetting("home_dir", "/mnt/onboard/Books")
G_reader_settings:saveSetting("highlight_dialog_position", "center")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local fakeDevice = { display_dpi = 300, model = "Kobo_monza", home_dir = "/mnt/onboard/Books",
    screen_saver_mode = false, screen_saver_lock = false, screen_dpi = false }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
-- A color panel (Libra Colour) even with color rendering off, as the stock
-- settings menu asks when it builds in grayscale.
screen.isColorScreen = function() return true end
screen.getWidth = function() return W end
screen.getHeight = function() return H end
fakeDevice.screen = screen
-- Power fixture: 72 %, not charging; frontlight on at 40 %, warmth 60 %.
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end,
    fl_min = 0, fl_max = 100, fl_intensity = 40, fl_warmth_min = 0, fl_warmth_max = 100,
    fl_warmth = 60, auto_warmth = false }
function power:isFrontlightOn() return true end
function power:isFrontlightOff() return false end
function power:frontlightIntensity() return self.fl_intensity end
function power:frontlightWarmth() return 60 end
function power:toNativeWarmth(w) return w end
function power:fromNativeWarmth(w) return w end
function power:getDismissBatteryStatus() return false end
function power:setDismissBatteryStatus() end
function power:isAuxBatteryConnected() return false end
setmetatable(power, { __index = function() return function() return false end end })
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    hasNaturalLight = true, hasNaturalLightMixer = true, canUseWAL = true, isKobo = true, hasGSensor = true,
    hasClipboard = true, canToggleMassStorage = true, canRestart = true, hasBattery = true,
    hasWifiToggle = true, hasWifiManager = true, canPowerOff = true, canSuspend = true, canReboot = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {}, setClipboardText = function() end,
        getClipboardText = function() return "" end, hasClipboardText = function() return false end,
        inhibitInputUntil = function() end } end
    if k == "getPowerDevice" then return function() return power end end
    if k == "powerd" then return power end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local lfs = require("libs/libkoreader-lfs")
local Font = require("ui/font")
step("env")

-- Fonts: the stock monospace (keyboard keys, list page numbers) and symbol
-- fonts, when staged; otherwise Noto Sans stands in.
do
    local dir = "/patches/fern-render-fonts/"
    if lfs.attributes(dir .. "DroidSansMono.ttf", "mode") == "file" then
        local rel = "../patches/fern-render-fonts/"
        for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
            Font.fontmap[key] = rel .. "DroidSansMono.ttf"
        end
        for i, name in pairs(Font.fallbacks) do
            if name == "nerdfonts/symbols.ttf" and lfs.attributes(dir .. "symbols.ttf", "mode") == "file" then
                Font.fallbacks[i] = rel .. "symbols.ttf"
            elseif name:match("^freefont/") and lfs.attributes(dir .. name:sub(10), "mode") == "file" then
                Font.fallbacks[i] = rel .. name:sub(10)
            end
        end
        step("fonts: stock monospace and symbol fonts staged")
    else
        for _, key in ipairs({ "scfont", "hpkfont", "infont", "smallinfont" }) do
            Font.fontmap[key] = "NotoSans-Regular.ttf"
        end
        step("fonts: DroidSansMono not staged, Noto Sans stands in for monospace text")
    end
end

local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
UIManager.scheduleIn = function() end
UIManager.nextTick = function() end
UIManager.tickAfterNext = function() end
UIManager.unschedule = function() end
UIManager.forceRePaint = function() end
UIManager.broadcastEvent = function() end
UIManager.preventStandby = function() end
UIManager.allowStandby = function() end
UIManager.event_handlers = UIManager.event_handlers or {}
local _ = require("gettext")
local T = require("ffi/util").template

-- Network fixture: Wi-Fi off, so prompts ask to turn it on.
local NetworkMgr = require("ui/network/manager")
NetworkMgr.isWifiOn = function() return false end
NetworkMgr.isConnected = function() return false end
NetworkMgr.isOnline = function() return false end
NetworkMgr.getCurrentNetwork = function() return nil end

-- Library fixture: made-up books in /tmp/library (Home) and a subfolder.
local LIB, SUB = "/mnt/onboard/Books", "/mnt/onboard/Books/Sea stories"
lfs.mkdir("/mnt/onboard"); lfs.mkdir(LIB); lfs.mkdir(SUB); lfs.mkdir(LIB .. "/Essays"); lfs.mkdir(SUB .. "/Short pieces")
local BOOKS = {
    { file = SUB .. "/Fixture book 01 - Author.epub", title = "Fixture book 01", authors = "Author" },
    { file = SUB .. "/Fixture book 02 - Author.epub", title = "Fixture book 02", authors = "Author" },
    { file = SUB .. "/Fixture book 03 - Author.epub", title = "Fixture book 03", authors = "Author" },
    { file = SUB .. "/Fixture book 04 - Author.epub", title = "Fixture book 04", authors = "Author" },
    { file = SUB .. "/Fixture book 05 - Author.epub", title = "Fixture book 05", authors = "Author" },
    { file = LIB .. "/Fixture book 06 - Author.epub", title = "Fixture book 06", authors = "Author" },
}
local filler = string.rep("fixture ", 150000) -- about 1.2 MB, so sizes read like books
for _, b in ipairs(BOOKS) do local f = io.open(b.file, "w"); f:write(filler); f:close() end
local BOOK = BOOKS[1]

-- Fern user patches that change what these screens look like today.
dofile("/patches/KoboThemeLoad.lua")
local fern = {}
-- The Fern patches these screens use, in the device's load order (by name).
for _, name in ipairs({ "2-fern-consistency-chrome", "2-fern-library-browser", "2-fern-library-folder", "2-fern-name", "2-kobo-home-sheets",
        "2-kobo-theme", "2-material-library-icons" }) do
    local loaded, result = pcall(dofile, "/patches/" .. name .. ".lua")
    fern[name] = loaded and (result or true) or nil
    step((loaded and "patch loaded " or "patch failed ") .. name .. (loaded and "" or (": " .. tostring(result))))
end

-- PNG output, as the other scenes do it.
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
local function emit(name)
    local path = "/tmp/" .. name .. ".png"
    screen.bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end

-- Stand-in reading page: a status line and serif text.
local PAGE = "The tide had gone out further than anyone in the village could remember. Boats lay on "
    .. "their sides in the grey mud, and the gulls walked between them as if they owned the harbour now. "
    .. "Mara stood at the end of the pier with her hands in her pockets and counted the posts that had "
    .. "never been dry in her lifetime. Seventeen. Eighteen. The last one was green to the top, furred "
    .. "with weed that hung limp in the still air.¹"
local function readerPage()
    screen.bb:fill(BB.COLOR_WHITE)
    screen.bb:paintRect(0, 116, W, 2, BB.COLOR_DARK_GRAY)
    TextWidget:new{ text = "72%     BT     9:41", face = Font:getFace("cfont", 18) }:paintTo(screen.bb, 40, 40)
    local text = TextBoxWidget:new{ text = PAGE .. "\n\n" .. PAGE .. "\n\n" .. PAGE,
        face = Font:getFace("NotoSerif-Regular.ttf", 21), width = W - 200, alignment = "justify" }
    text:paintTo(screen.bb, 100, 170)
    text:free()
end
local function white() screen.bb:fill(BB.COLOR_WHITE) end

-- Logging stand-ins: a missing field is printed once and reads as nil.
local missed = {}
local function stub(name, t)
    return setmetatable(t or {}, { __index = function(_, k)
        local key = name .. "." .. tostring(k)
        if not missed[key] then missed[key] = true; step("stub miss " .. key) end
        return nil
    end })
end
local function noop() end
local function ret(v) return function() return v end end

-- Reader stand-ins: a 318-page EPUB at page 62 with a two-level contents.
local TOC = {
    { title = "Part One: The Low Tide", depth = 1, page = 1, xpointer = "/body/DocFragment[2]" },
    { title = "1. The Pier", depth = 2, page = 3, xpointer = "/body/DocFragment[3]" },
    { title = "2. Mara's Count", depth = 2, page = 27, xpointer = "/body/DocFragment[4]" },
    { title = "3. Weed and Rope", depth = 2, page = 51, xpointer = "/body/DocFragment[5]" },
    { title = "4. The Supply Boat", depth = 2, page = 74, xpointer = "/body/DocFragment[6]" },
    { title = "Part Two: Slack Water", depth = 1, page = 101, xpointer = "/body/DocFragment[7]" },
    { title = "5. The Lighthouse Log", depth = 2, page = 103, xpointer = "/body/DocFragment[8]" },
    { title = "6. Eleven Winters", depth = 2, page = 129, xpointer = "/body/DocFragment[9]" },
    { title = "7. What the Gulls Knew", depth = 2, page = 156, xpointer = "/body/DocFragment[10]" },
    { title = "Part Three: The Turn", depth = 1, page = 188, xpointer = "/body/DocFragment[11]" },
    { title = "8. Chapter Eight", depth = 2, page = 190, xpointer = "/body/DocFragment[12]" },
    { title = "9. High Water", depth = 2, page = 233, xpointer = "/body/DocFragment[13]" },
    { title = "10. The Last Post", depth = 2, page = 270, xpointer = "/body/DocFragment[14]" },
    { title = "Acknowledgements", depth = 1, page = 312, xpointer = "/body/DocFragment[15]" },
}
local function copyToc()
    local t = {}
    for i, v in ipairs(TOC) do t[i] = { title = v.title, depth = v.depth, page = v.page, xpointer = v.xpointer } end
    return t
end
-- Page numbers of the made-up annotations and search hits, by xpointer.
local PAGE_OF = {
    ["/body/DocFragment[5]/body/p[1]/text().0"] = 52, ["/body/DocFragment[5]/body/p[2]/text().0"] = 58,
    ["/body/DocFragment[6]/body/p[4]/text().0"] = 76, ["/body/DocFragment[7]/body/p[1]/text().0"] = 101,
    ["/body/DocFragment[9]/body/p[1]/text().0"] = 131, ["/body/DocFragment[3]/body/p[2]/text().10"] = 4,
    ["/body/DocFragment[5]/body/p[1]/text().3"] = 53, ["/body/DocFragment[9]/body/p[6]/text().40"] = 140,
}
local PROPS = { title = BOOK.title, authors = BOOK.authors, language = "en", series = "Coast Trilogy",
    series_index = 1, keywords = "Fiction\nSea", description = "<p>A made-up novel used as a render fixture. "
    .. "A village wakes to the lowest tide in memory, and a lighthouse keeper's log becomes the only record "
    .. "of the week the supply boat did not come.</p><p>Nothing in this description refers to a real book.</p>",
    pages = 318, display_title = "Fixture book 01" }
local doc = stub("document", {
    file = BOOK.file, is_pdf = false, info = { has_pages = false, number_of_pages = 318 },
    provider = "crengine", is_reflowable = true,
    getPageCount = ret(318), getToc = copyToc, canHaveAlternativeToc = ret(false),
    isTocAlternativeToc = ret(false), hasHiddenFlows = ret(false), getCurrentPage = ret(62),
    getProps = function() return PROPS end, getXPointer = ret("/body/DocFragment[5]/body/p[3]/text().0"),
    getPageFromXPointer = function(_self, xp) return PAGE_OF[xp] or 62 end, getPosFromXPointer = ret(0), getCurrentPos = ret(0),
    getFontFace = ret("Noto Serif"), getFontSize = ret(22), getDocumentFileContent = ret(nil),
    getCoverPageImage = ret(nil), isXPointerInDocument = ret(true), getPageFlow = ret(0),
    getTextFromXPointers = ret("the gulls walked between them"), compareXPointers = ret(1),
    getNextPage = function(_, p) return p + 1 end, getPrevPage = function(_, p) return p - 1 end,
    getScreenBoxesFromPositions = ret({}), getPageXPointer = ret("/body/DocFragment[5]"),
    getVisiblePageCount = ret(1), getChapterPageCount = ret(23), flows = {},
    findText = function() return { { start = "/body/DocFragment[5]/body/p[1]/text().4",
        ["end"] = "/body/DocFragment[5]/body/p[1]/text().11" } }, 1 end,
})
-- A made-up cover: a block of color with a title. Widgets free it, so each
-- use gets its own.
local function fixtureCover()
    local cover = BB.new(600, 900, BB.TYPE_BBRGB32)
    cover:fill(BB.ColorRGB32(0x3C, 0x5A, 0x6E, 0xFF))
    cover:paintRect(40, 560, 520, 4, BB.COLOR_WHITE)
    for i, word in ipairs({ "FIXTURE", "BOOK" }) do
        TextWidget:new{ text = word, face = Font:getFace("NotoSerif-Bold.ttf", 34), fgcolor = BB.COLOR_WHITE }
            :paintTo(cover, 60, 540 + i * 60)
    end
    TextWidget:new{ text = "AUTHOR", face = Font:getFace("NotoSans-Regular.ttf", 20), fgcolor = BB.COLOR_WHITE }
        :paintTo(cover, 60, 760)
    return cover
end
local doc_settings = require("luasettings"):open("/tmp/book.sdr.lua")
doc_settings:saveSetting("summary", { status = "reading", rating = 4, note = "A slow start, then it all turns." })
doc_settings:saveSetting("doc_props", PROPS)
doc_settings:saveSetting("percent_finished", 62 / 318)
doc_settings:saveSetting("stats", { pages = 318, highlights = 6, notes = 2 })
local ANNOTATIONS = {
    { text = "The tide had gone out further than anyone in the village could remember.", drawer = "lighten",
      color = "yellow", pos0 = "/body/DocFragment[5]/body/p[1]/text().0", pos1 = "/body/DocFragment[5]/body/p[1]/text().72",
      page = "/body/DocFragment[5]/body/p[1]/text().0", pageno = 52, chapter = "3. Weed and Rope",
      datetime = "2026-11-02 21:14:09" },
    { text = "the gulls walked between them as if they owned the harbour now", drawer = "lighten",
      color = "blue", note = "Return to this passage.", pos0 = "/body/DocFragment[5]/body/p[2]/text().0",
      pos1 = "/body/DocFragment[5]/body/p[2]/text().60", page = "/body/DocFragment[5]/body/p[2]/text().0",
      pageno = 58, chapter = "3. Weed and Rope", datetime = "2026-11-03 07:40:51" },
    { text = "Seventeen. Eighteen.", drawer = "underscore", color = "red",
      pos0 = "/body/DocFragment[6]/body/p[4]/text().0", pos1 = "/body/DocFragment[6]/body/p[4]/text().20",
      page = "/body/DocFragment[6]/body/p[4]/text().0", pageno = 76, chapter = "4. The Supply Boat",
      datetime = "2026-11-05 22:01:30" },
    { page = "/body/DocFragment[7]/body/p[1]/text().0", pageno = 101, chapter = "Part Two: Slack Water",
      datetime = "2026-11-06 06:55:12" },
    { text = "She had kept the log for eleven winters.", drawer = "invert", color = "green",
      pos0 = "/body/DocFragment[9]/body/p[1]/text().0", pos1 = "/body/DocFragment[9]/body/p[1]/text().40",
      page = "/body/DocFragment[9]/body/p[1]/text().0", pageno = 131, chapter = "6. Eleven Winters",
      note = "The habit as company.", datetime = "2026-11-08 20:12:44" },
}
local view = stub("view", {
    footer_visible = true, shouldInvertBiDiLayoutMirroring = ret(false), view_mode = "page",
    dogear_visible = false,
    highlight = { saved_drawer = "lighten", saved_color = "yellow", visible_boxes = {}, note_mark = nil },
    dialog = nil, state = { page = 62 }, flipping = { getRefreshRegion = ret(nil) },
    footer = { getHeight = ret(0), onUpdateFooter = noop },
    getViewContext = ret({}), getCurrentPageLinks = ret(nil),
})
local ui = stub("ui", {
    document = doc, doc_settings = doc_settings, view = view, rolling = {}, paging = nil,
    menu = { registerToMainMenu = noop }, handmade = { isHandmadeTocEnabled = ret(false), custom_toc_symbol = "" },
    link = { addCurrentLocationToStack = noop, onGotoLink = noop, popFromLocationStack = noop,
        onClearLocationStack = noop }, pagemap = nil,
    annotation = { annotations = ANNOTATIONS, getNumberOfAnnotations = ret(5),
        getNumberOfHighlightsAndNotes = function() return 4, 2 end, getInsertionIndex = ret(3), getPageRef = ret(nil) },
    handleEvent = noop, getCurrentPage = ret(62), registerPostInitCallback = noop,
    userhyph = { isAvailable = ret(true) }, dialog = nil, tearing_down = false,
    bookinfo = { getProps = function() return PROPS end, getCoverImage = function() return fixtureCover() end,
        expandString = ret(nil) }, onClose = noop,
    statistics = nil, gotopage = { onGoToBeginning = noop }, doc_props = PROPS,
    registerTouchZones = noop, unregisterTouchZones = noop, checkOverlap = noop,
})
view.ui = ui
doc.ui = ui

-- Paint the stand-in page (or nothing), then every window on the stack in
-- order, as UIManager's repaint does; then close everything.
local function paintStack(under)
    if under == "reader" then readerPage() else white() end
    for _, win in ipairs(UIManager._window_stack) do
        local w = win.widget
        if not w.invisible then w:paintTo(screen.bb, win.x or 0, win.y or 0) end
    end
end
local function clearStack()
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i] and stack[i].widget
        if w then pcall(UIManager.close, UIManager, w) end
    end
    UIManager._window_stack = {}
end
local results = {}
local function shot(id, under, fn)
    clearStack()
    local good, why = xpcall(function()
        fn()
        assert(#UIManager._window_stack > 0, "nothing was shown")
        paintStack(under)
        emit(id)
    end, function(e) return tostring(e) .. " | " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 600) end)
    if good then results[#results + 1] = id
    else step("failed " .. id .. ": " .. tostring(why)) end
    clearStack()
end
local function show(w) UIManager:show(w); return w end
step("fixtures")
-- Library fixtures for these screens: a longer folder for the floating
-- folder's pager and generated covers with no real book art.
local LONG = LIB .. "/Long shelf"
lfs.mkdir(LONG)
for i = 1, 15 do
    local f = io.open(LONG .. string.format("/Fixture volume %02d.epub", i), "w")
    f:write("fixture"); f:close()
end
local RenderImage = require("ui/renderimage")
local palette = { { 0x3C, 0x5A, 0x6E }, { 0x8A, 0x4B, 0x3A }, { 0x4F, 0x6B, 0x45 }, { 0x6B, 0x5B, 0x8A } }
local function coverFor(path)
    if path:match("Fixture book 02") then return nil end -- one book without a cover: the placeholder tile
    local n = (tonumber(path:match("(%d%d)")) or #path) % #palette + 1
    local c = palette[n]
    local cover = BB.new(600, 900, BB.TYPE_BBRGB32)
    cover:fill(BB.ColorRGB32(c[1], c[2], c[3], 0xFF))
    cover:paintRect(40, 600, 520, 4, BB.COLOR_WHITE)
    local name = (path:match("([^/]+)$") or ""):gsub(" %- .*$", ""):upper()
    TextWidget:new{ text = name:gsub("%.EPUB$", ""):sub(1, 17), face = Font:getFace("NotoSerif-Bold.ttf", 30), fgcolor = BB.COLOR_WHITE }
        :paintTo(cover, 50, 650)
    return cover
end
package.loaded.bookinfomanager = {
    getBookInfo = function(_, path, with_cover)
        local cover = with_cover and coverFor(path) or nil
        return { has_cover = cover ~= nil, cover_bb = cover, title = path:match("([^/]+)$") }
    end,
    getSetting = function() end,
}

local fm
local function fileManager(path)
    local FileManager = require("apps/filemanager/filemanager")
    if FileManager.instance then pcall(function() FileManager.instance:onClose() end) end
    FileManager.instance = nil
    FileManager:showFiles(path or SUB)
    fm = FileManager.instance
    assert(fm, "file manager started")
    return fm
end
local function item(chooser, path)
    for _, it in ipairs(chooser.item_table) do if it.path == path then return it end end
    error("no item " .. path)
end

-- 36b The folder view above Home: Fern rows, Home's footer with Up and the page count.
shot("library-36-folder-view", "none", function() fileManager(SUB) end)
shot("library-36-folder-view-selecting", "none", function()
    fileManager(SUB)
    fm:onToggleSelectMode()
    fm.selected_files[BOOKS[2].file] = true
    fm.file_chooser:refreshPath()
end)
-- 36b on the device's display mode: the Cover browser's mosaic draws the whole
-- FileChooser class; above Home the list must still be drawn (feasibility 3).
-- The class drawing is replaced by one that fails if it is used here.
shot("library-36-folder-view-mosaic-mode", "none", function()
    local FileChooser = require("ui/widget/filechooser")
    local own_update, own_mode = FileChooser.updateItems, FileChooser.display_mode_type
    FileChooser.display_mode_type = "mosaic"
    FileChooser.updateItems = function() error("the mosaic drew a folder above Home") end
    local good, why = pcall(fileManager, SUB)
    FileChooser.updateItems, FileChooser.display_mode_type = own_update, own_mode
    assert(good, why)
    assert(fm.file_chooser._fern_list, "the list drew above Home")
end)
-- 48 Hold a book above Home: the stock dialog's buttons as a Fern sheet, every
-- first-screen action at hold + 1 tap. Hold a folder: the folder sheet.
shot("library-48-book-hold", "none", function()
    fileManager(SUB)
    fm.file_chooser:onFileHold(item(fm.file_chooser, BOOK.file))
end)
shot("library-48-book-hold-more", "none", function()
    fileManager(SUB)
    fm.file_chooser:onFileHold(item(fm.file_chooser, BOOK.file))
    local sheet = UIManager._window_stack[#UIManager._window_stack].widget
    local open
    local label = _("More actions")
    for _r, row in ipairs(sheet.layout) do
        for _c, control in ipairs(row) do
            if control.id == label then open = control end
        end
    end
    assert(open and open.callback, "More actions row")
    open.callback()
end)
shot("library-48-folder-hold", "none", function()
    fileManager(SUB)
    fm.file_chooser:onFileHold(item(fm.file_chooser, SUB .. "/Short pieces"))
end)
-- 54 + above Home: Folder actions, as at Home.
shot("library-54-folder-actions", "none", function()
    fileManager(SUB)
    fm:onShowPlusMenu()
end)
-- 81 Selection Actions above Home (the same sheet as at Home).
shot("library-81-selection-actions", "none", function()
    fileManager(SUB)
    fm:onToggleSelectMode()
    fm.selected_files[BOOKS[2].file] = true
    fm.selected_files[BOOKS[3].file] = true
    fm:onShowPlusMenu()
end)
-- Home selection uses the native file manager buttons and real fixture metadata.
local function homeSelection()
    fileManager(LIB)
    fm:onToggleSelectMode()
    fm:onShowPlusMenu()
    return fm.plus_dialog
end
local function tapRow(sheet, label)
    for _, row in ipairs(sheet.layout) do
        for _, control in ipairs(row) do
            if control.id == label and control.callback then return control.callback() end
        end
    end
    error("no active row: " .. label)
end
shot("library-home-selection-status", "none", function()
    local sheet = homeSelection()
    fm.selected_files[BOOKS[6].file] = true
    sheet:refresh()
    tapRow(sheet, _("Reading status"))
    local BookList = require("ui/widget/booklist")
    assert(dofile("/patches/KoboUndo.lua"))
    tapRow(sheet, BookList.getBookStatusString("complete", false, true))
    assert(fm.plus_dialog == sheet and sheet.page == "status"
        and BookList.getBookStatus(BOOKS[6].file) == "complete", "status changed and the page stayed")
    assert(package.loaded.kobo_undo.current(), "Undo is visible")
end)
shot("library-home-selection-all", "none", function()
    local sheet = homeSelection()
    tapRow(sheet, _("Selection & file options"))
    tapRow(sheet, _("Select all files in folder"))
    assert(fm.plus_dialog == sheet and sheet.page == "options"
        and fm.selected_files[BOOKS[6].file], "select all kept the page")
end)
shot("library-home-selection-none", "none", function()
    local sheet = homeSelection()
    tapRow(sheet, _("Selection & file options"))
    tapRow(sheet, _("Select all files in folder"))
    tapRow(sheet, _("Deselect all"))
    assert(fm.plus_dialog == sheet and sheet.page == "options"
        and not next(fm.selected_files), "deselect all kept the page")
end)
-- 67 The folder chooser: the Move… target (H18) and a plain folder setting.
shot("library-67-move-to", "none", function()
    fileManager(LIB)
    local sheets = package.loaded.kobo_home_sheets
    assert(sheets.pickFolder(_("Move to"), LIB, noop), "folder chooser")
end)
shot("library-67-folder-chooser", "none", function()
    fileManager(LIB)
    local PathChooser = require("ui/widget/pathchooser")
    show(PathChooser:new{ select_file = false, show_files = false, path = SUB, onConfirm = noop })
end)

-- 36a The floating Home folder over a cover-grid Home. The harness has no
-- CoverBrowser, so Home's grid underneath is drawn here from the same metrics
-- the panel scales (2-fern-library-folder.lua M.homeGrid).
local Folder = package.loaded.fern_library_folder
local function homeUnderlay(chooser)
    local g = Folder.homeGrid(chooser)
    local top = chooser.custom_title_bar and chooser.custom_title_bar:getHeight() or 117
    screen.bb:fill(BB.COLOR_WHITE)
    for _, win in ipairs(UIManager._window_stack) do
        local w = win.widget
        if w == chooser.ui then w:paintTo(screen.bb, 0, 0) end
    end
    screen.bb:paintRect(0, top + 1, W, g.h - 2, BB.COLOR_WHITE)
    local files = { BOOKS[6].file, BOOKS[1].file, BOOKS[4].file, BOOKS[5].file, BOOKS[3].file }
    for i = 1, g.cols * g.rows do
        local col, row = (i - 1) % g.cols, math.floor((i - 1) / g.cols)
        local x, y = g.left + col * (g.iw + g.gap), top + g.top + row * (g.ih + g.row_gap)
        if i <= #files then
            local cover = coverFor(files[i]) or coverFor(BOOKS[1].file)
            local scaled = RenderImage:scaleBlitBuffer(cover, g.iw, g.ih, true)
            screen.bb:blitFrom(scaled, x, y, 0, 0, g.iw, g.ih)
            scaled:free()
        elseif i <= #files + 3 then
            screen.bb:paintRoundedRect(x, y, g.iw, g.ih, BB.Color8(0xF2), g.radius)
            screen.bb:paintBorder(x, y, g.iw, g.ih, 2, BB.Color8(0x99), g.radius)
            local name = ({ "Essays", "Long shelf", "Sea stories" })[i - #files]
            TextWidget:new{ text = name, face = Font:getFace("cfont", 22) }:paintTo(screen.bb, x + 20, y + g.ih / 2)
        end
    end
end
local function floating(id, folder, setup)
    clearStack()
    local good, why = xpcall(function()
        fileManager(LIB)
        local chooser = fm.file_chooser
        if setup then setup(chooser) end
        assert(Folder.open(chooser, { path = folder, is_file = false }), "folder opened")
        homeUnderlay(chooser)
        for _, win in ipairs(UIManager._window_stack) do
            local w = win.widget
            if w ~= chooser.ui and not w.invisible then w:paintTo(screen.bb, win.x or 0, win.y or 0) end
        end
        emit(id)
    end, function(e) return tostring(e) .. " | " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 600) end)
    if good then results[#results + 1] = id else step("failed " .. id .. ": " .. tostring(why)) end
    clearStack()
end
floating("library-36a-floating-folder", SUB)
floating("library-36a-floating-folder-pages", LONG)
floating("library-36a-floating-folder-selecting", SUB, function(chooser)
    fm:onToggleSelectMode()
    fm.selected_files[BOOKS[2].file] = true
    chooser:refreshPath()
end)
KOBO_COLOR = false
floating("library-36a-floating-folder-gray", SUB)
KOBO_COLOR = true

-- 46 The top menu in a folder other than Home (gallery QL12, R66): the Fern
-- panel, the same as Home's, attached under the folder's header. Loaded here,
-- last, so the screens above keep the patches they had.
do
    local loaded, result = pcall(dofile, "/patches/2-kobo-menu-panel.lua")
    step((loaded and "patch loaded " or "patch failed ") .. "2-kobo-menu-panel" .. (loaded and "" or (": " .. tostring(result))))
end
local function folderPanel(path)
    fileManager(path or SUB)
    fm.menu:onShowMenu()
    local panel = fm._kobo_panel
    assert(panel and panel.host == "home", "the folder opened the Fern panel")
    assert(panel.top == fm.file_chooser.custom_title_bar:getHeight(), "the panel sits under the folder header")
    return panel
end
local function openTab(panel, key)
    for i, tab in ipairs(panel.tab_item_table) do
        if tab.kobo_key == key then panel:switchMenuTab(i); return end
    end
    error("no tab " .. key)
end
-- A longer folder, so the list shows below the panel.
shot("library-46-folder-menu", "none", function()
    openTab(folderPanel(LONG), "library")
end)
-- The rows of the stock menu's first tab (sort, book status, mixed) are in
-- Settings › Library, as at Home.
shot("library-46-folder-menu-library-settings", "none", function()
    local panel = folderPanel()
    openTab(panel, "settings")
    local row
    for _, item in ipairs(panel.item_table) do
        if item.kobo_destination == "Settings › Library" then row = item end
    end
    assert(row, "Settings › Library row")
    panel:onMenuSelect(row)
end)
shot("library-46-folder-menu-more", "none", function()
    openTab(folderPanel(), "more")
end)
-- Grayscale: the status-bar divider at the panel's top keeps the white folder
-- header and the panel apart without the tinted rail.
KOBO_COLOR = false
shot("library-46-folder-menu-gray", "none", function()
    openTab(folderPanel(LONG), "library")
end)
KOBO_COLOR = true

step("rendered " .. #results .. " screens")
local names = {}
for k in pairs(missed) do names[#names + 1] = k end
table.sort(names)
step("stub misses: " .. table.concat(names, ", "))
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
