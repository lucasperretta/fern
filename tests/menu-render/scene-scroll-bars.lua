-- Render scene: every Fern scroll bar (R84), against its popup's or sheet's
-- side edge and in the theme's colors (patches/FernScrollBar.lua), over the
-- same reading-page fixture as scene-dialogs-shared.lua, whose setup this
-- copies. Each scrolling surface is drawn in Sage and Terracotta, in Sage
-- grayscale and in hardware-style night (painted inverted, saved with the
-- inverse flag cleared), plus Sage night with "Keep palette hues":
--   scroll-dictionary-*, scroll-dictionary-html-*  Full entry and a result switch
--   scroll-layout-*, scroll-font-*  keyboard layouts and Item font
--   scroll-map-*      the full-screen Book map, centered on a middle page
--   scroll-popup-*     a status popup (KoboPopup.lua) with many rows
--   scroll-sheet-*     the Home Folder actions sheet (2-kobo-home-sheets.lua)
--   scroll-footnote-*  the footnote sheet (2-fern-reading-footnote.lua)
--   scroll-viewer-*    the text viewer in the popup frame (2-fern-dialogs-shared.lua)
--   scroll-message-*   a long message given a height, in the popup frame
--   scroll-buttons-*   a choice dialog taller than the screen
--   scroll-input-*     a multi-line input field (its bar stays inside the field)
-- For each it prints "KOBO_STEP bar <name> ..." with the bar's right edge,
-- the frame's inner right edge and the content's right edge, and KOBO_BAD
-- when the bar is off the edge or the content runs under it. With the
-- a3070f2 patches (no FernScrollBar.lua) it renders the before state.
-- Run: KOBO_PATCHES=<staged patches> KOBO_RENDER_ASSETS=<shelf.jpg, cover.jpg>
--      KOBO_RENDER_SCRIPT=$PWD/tests/menu-render/scene-scroll-bars.lua
--      KOBO_RENDER_OUT=<own tmp dir> sh tests/menu-render/run.sh
-- Fixtures only: made-up text, no file, network or radio is touched.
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
    { file = SUB .. "/Tidewater Lanterns - Ada Example.epub", title = "Tidewater Lanterns", authors = "Ada Example" },
    { file = SUB .. "/The Glass Orchard - R. Sample.epub", title = "The Glass Orchard", authors = "R. Sample" },
    { file = SUB .. "/Notes on Small Weather - M. Placeholder.epub", title = "Notes on Small Weather", authors = "M. Placeholder" },
    { file = SUB .. "/A Field Guide to Quiet Rooms - J. Fixture.epub", title = "A Field Guide to Quiet Rooms", authors = "J. Fixture" },
    { file = SUB .. "/The Lamplighter's Almanac - T. Invented.epub", title = "The Lamplighter's Almanac", authors = "T. Invented" },
    { file = LIB .. "/Harbour Light - Ada Example.epub", title = "Harbour Light", authors = "Ada Example" },
}
local filler = string.rep("fixture ", 150000) -- about 1.2 MB, so sizes read like books
for _, b in ipairs(BOOKS) do local f = io.open(b.file, "w"); f:write(filler); f:close() end
local BOOK = BOOKS[1]

-- Fern user patches that change what these screens look like today.
dofile("/patches/KoboThemeLoad.lua")
local fern = {}
-- The consistency area's one chrome (header, ×, pager) loads first, as on
-- the device (name order), when it is there.
for _, name in ipairs({ "2-kobo-theme", "2-fern-consistency-chrome", "2-fern-name", "2-material-library-icons",
        "2-book-opening-hourglass", "2-fern-dialogs-lists", "2-fern-dialogs-shared", "2-fern-dialogs-quiet", "2-fern-scroll-bars" }) do
    local path = "/patches/" .. name .. ".lua"
    local present = io.open(path, "r")
    if present then present:close() end
    local loaded, result = present ~= nil, nil
    if present then loaded, result = pcall(dofile, path) end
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
    pages = 318, display_title = "Tidewater Lanterns" }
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
    for i, word in ipairs({ "TIDEWATER", "LANTERNS" }) do
        TextWidget:new{ text = word, face = Font:getFace("NotoSerif-Bold.ttf", 34), fgcolor = BB.COLOR_WHITE }
            :paintTo(cover, 60, 540 + i * 60)
    end
    TextWidget:new{ text = "ADA EXAMPLE", face = Font:getFace("NotoSans-Regular.ttf", 20), fgcolor = BB.COLOR_WHITE }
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

------------------------------------------------------------------------------
-- R84: the scroll bars.
local Popup = package.loaded.kobo_popup or dofile("/patches/KoboPopup.lua")
package.loaded["apps/filemanager/filemanager"] = package.loaded["apps/filemanager/filemanager"] or {}
local Sheets = dofile("/patches/2-kobo-home-sheets.lua")
local Footnote = dofile("/patches/2-fern-reading-footnote.lua")
local InfoMessage = require("ui/widget/infomessage")
local InputDialog = require("ui/widget/inputdialog")
local TextViewer = require("ui/widget/textviewer")
local ButtonDialog = require("ui/widget/buttondialog")
local FootnoteWidget = require("ui/widget/footnotewidget")
local VerticalScrollBar = require("ui/widget/verticalscrollbar")
local ImageWidget = require("ui/widget/imagewidget")
local Theme = package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
local fern_bar = package.loaded.fern_scroll_bar
step("scroll bar module: " .. (fern_bar and "FernScrollBar.lua" or "none (stock bars)"))

-- Every bar painted during a shot, where it landed.
local painted_bars = {}
do
    local paint = VerticalScrollBar.paintTo
    VerticalScrollBar.paintTo = function(bar, bb, x, y, ...)
        local r = paint(bar, bb, x, y, ...)
        if bar.enable ~= false then
            local at = bar._fern_painted or { x = x, y = y, w = bar.width, h = bar.height }
            painted_bars[#painted_bars + 1] = { bar = bar, x = at.x, y = at.y, w = at.w, h = at.h }
        end
        return r
    end
end

local shelf = ImageWidget:new{ file = "/shelf.jpg", width = W, height = H, scale_factor = 0 }
local function homePage()
    screen.bb:fill(BB.COLOR_WHITE)
    if not screen.night_mode then shelf:paintTo(screen.bb, 0, 0) end
    screen.bb:paintRect(0, 0, W, 129, BB.COLOR_WHITE)
    screen.bb:paintRect(0, 128, W, 2, BB.COLOR_DARK_GRAY)
    TextWidget:new{ text = "100%     Wi-Fi     BT        9:41", face = Font:getFace("cfont", 18) }
        :paintTo(screen.bb, 40, 45)
    screen.bb:paintRect(0, H - 110, W, 110, BB.COLOR_WHITE)
    screen.bb:paintRect(0, H - 110, W, 2, BB.COLOR_GRAY)
end

local MODES = {
    { "sage", { palette = "sage" } },
    { "terracotta", { palette = "terracotta" } },
    { "sage-gray", { palette = "sage", gray = true } },
    { "sage-night", { palette = "sage", night = true } },
    { "sage-night-hues", { palette = "sage", night = true, hues = true } },
}
if KOBO_SCROLL_REVIEW_ONLY then MODES = { MODES[1], MODES[4] } end
local function setMode(m)
    G_reader_settings:saveSetting("kobo_theme_palette", m.palette)
    G_reader_settings:saveSetting("kobo_theme_night_hues", m.hues or false)
    KOBO_COLOR = not m.gray
    screen.night_mode = m.night or false
    G_reader_settings:saveSetting("night_mode", screen.night_mode)
    if Theme and Theme.invalidate then Theme.invalidate() end
end

-- The first window frame (a FrameContainer with corners) in a widget tree.
local function frameOf(widget, depth)
    if type(widget) ~= "table" or (depth or 0) > 9 then return end
    for i = 1, #widget do
        local child = widget[i]
        if type(child) == "table" then
            if child.radius and child.radius > 0 and child.bordersize and child.dimen then return child end
            local found = frameOf(child, (depth or 0) + 1)
            if found then return found end
        end
    end
end

local function report(name, inner_right, content_right, expect_edge)
    local bar = painted_bars[#painted_bars]
    if not bar then
        print("KOBO_BAD " .. name .. ": no scroll bar was painted")
        return
    end
    local right = bar.x + bar.w
    print(string.format("KOBO_STEP bar %s x=%d w=%d right=%d frame_inner_right=%s content_right=%s gap_to_edge=%s gap_to_content=%s",
        name, bar.x, bar.w, right, tostring(inner_right), tostring(content_right),
        inner_right and tostring(inner_right - right) or "?", content_right and tostring(bar.x - content_right) or "?"))
    if fern_bar and expect_edge and inner_right and inner_right ~= right then
        print("KOBO_BAD " .. name .. ": bar ends " .. (inner_right - right) .. " px short of the frame's inner edge")
    end
    if fern_bar and content_right and content_right > bar.x then
        print("KOBO_BAD " .. name .. ": content runs under the bar")
    end
end

local function capture(id, underlay, open, measure)
    for _, mode in ipairs(MODES) do
        local name = id .. "-" .. mode[1]
        clearStack()
        painted_bars = {}
        setMode(mode[2])
        local good, why = xpcall(function()
            local widget = open()
            assert(#UIManager._window_stack > 0, "nothing was shown")
            if screen.night_mode then screen.bb:setInverse(1) end
            underlay()
            for _, win in ipairs(UIManager._window_stack) do
                local w = win.widget
                if not w.invisible then w:paintTo(screen.bb, win.x or 0, win.y or 0) end
            end
            screen.bb:setInverse(0)
            emit(name)
            if measure then measure(name, widget) end
        end, function(e) return tostring(e) .. " | " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 600) end)
        screen.bb:setInverse(0)
        if good then results[#results + 1] = name else step("failed " .. name .. ": " .. tostring(why)) end
        clearStack()
    end
    setMode({ palette = "sage" })
end

local LONG = PAGE .. "\n\n" .. PAGE .. "\n\n" .. PAGE .. "\n\n" .. PAGE .. "\n\n" .. PAGE

-- Stock scrolling windows reached from Full entry, keyboard layouts and
-- footer Item font. To run just these, prepend KOBO_SCROLL_REVIEW_ONLY = true.
local function listEdges(name, dialog)
    local frame = dialog.movable[1]
    local box = dialog.cropping_widget
    report(name, frame.dimen.x + frame.dimen.w - frame.bordersize, box.dimen.x + box[1]:getSize().w, true)
end
local function dictionaryEdges(name, dialog)
    local frame, sw = dialog.dict_frame, dialog.text_widget
    local text = sw.text_widget or sw.htmlbox_widget
    report(name, frame.dimen.x + frame.dimen.w - frame.bordersize, sw.dimen.x + text:getSize().w, true)
end
local function dictionary(html)
    local lookup = require("ui/widget/dictquicklookup")
    local dict_ui = { document = doc, doc_settings = doc_settings, handleEvent = noop,
        highlight = { onClose = noop, clear = noop },
        dictionary = { _dict_buttons = {}, preset_obj = { presets = {} }, default_layout = {
            { "prev_dict", "highlight", "next_dict" }, { "wikipedia", "search", "close" },
        } },
    }
    local definition = "harbour (noun)\nA sheltered stretch of water where boats can anchor. "
        .. "The walls of a harbour protect vessels from the wind and waves.\n\nExamples\n" .. LONG
    local dialog = show(lookup:new{ ui = dict_ui, word = "harbour", is_wiki = false, results = {
        { dict = "Example English Dictionary", word = "harbour", definition = definition },
        { dict = "Example Thesaurus", word = "harbour", is_html = true, definition = "<p>" .. LONG .. "</p>" },
    } })
    if html then dialog:changeDictionary(2) end
    return dialog
end
capture("scroll-dictionary", readerPage, function() return dictionary(false) end, dictionaryEdges)
capture("scroll-dictionary-html", readerPage, function() return dictionary(true) end, dictionaryEdges)
capture("scroll-layout", readerPage, function()
    local keyboard = require("ui/widget/virtualkeyboard")
    return show(require("ui/widget/keyboardlayoutdialog"):new{
        keyboard_state = {}, parent = { keyboard = {
            lang_to_keyboard_layout = keyboard.lang_to_keyboard_layout, getKeyboardLayout = ret("en"),
        } },
    })
end, listEdges)
capture("scroll-font", readerPage, function()
    local fonts = require("fontlist"):getFontList()
    return show(require("ui/widget/fontchooser"):new{ title = "Item font", font_file = fonts[1], callback = noop })
end, listEdges)
if KOBO_SCROLL_REVIEW_ONLY then
    step("rendered " .. #results .. " screens")
    return
end

-- Book map creates its bar early when opening midway through a long book.
capture("scroll-map", white, function()
    local map_settings = require("luasettings"):open("/tmp/map.sdr.lua")
    map_settings:saveSetting("book_map_pages_per_row", 10)
    local map_ui = { document = doc, doc_settings = map_settings, view = view,
        toc = { toc = copyToc(), toc_depth = 2, pageno = 163, toc_items_per_page_default = 14,
            fillToc = noop, cleanUpTocTitle = function(_, title) return title end },
        handmade = ui.handmade, link = { getLocationPages = ret({}) },
        gotopage = { getPinnedPageNumber = noop }, bookmark = { getBookmarkedPages = ret({}) } }
    return show(require("ui/widget/bookmapwidget"):new{ ui = map_ui })
end, function(name, map)
    report(name, W, map.cropping_widget[1]:getSize().w, true)
end)

-- 1. A status popup with more rows than fit: the Bluetooth list shape.
capture("scroll-popup", readerPage, function()
    local popup = Popup:new{ title = "Bluetooth", header_icon = "bluetooth", build = function(self)
        for i = 1, 16 do
            self:row("Headphones " .. i, i == 1 and "Connected" or "Paired",
                { { text = i == 1 and "Disconnect" or "Connect", width = 96, run = noop } })
        end
    end }
    UIManager:show(popup)
    return popup
end, function(name, popup)
    local f = popup.frame
    local d = f and f.dimen
    local inner = d and d.x + d.w - f.bordersize
    local s = popup.scroll
    local content = s and s.dimen and s.dimen.x + s[1]:getSize().w
    report(name, inner, content, true)
end)

-- 2. The Home Folder actions sheet with a long native list.
local noop_spec = function(text) return { text = text, enabled = true, callback = noop } end
local manager = { collections = {}, file_dialog_added_buttons = {}, folder_shortcuts = { title = "Folder shortcuts" },
    onToggleSelectMode = noop }
manager.file_chooser = { ui = manager, item_table = {}, updateItems = noop, refreshPath = noop,
    path = "/mnt/onboard/Books/Sea stories",
    _kobo_bottom_panel = { height = 110 }, custom_title_bar = { dimen = Geom:new{ x = 0, y = 0, w = W, h = 130 } } }
function manager.getPlusDialogButtons()
    local rows = {}
    for _, label in ipairs({ "Select files", "New folder", "Paste", "Import files here", "Switch to SDCard",
            "Set as HOME folder", "Go to HOME folder", "Open random document", "Folder shortcuts",
            "Add to folder shortcuts", "Extract and cache book information", "Registered plugin action",
            "Another plugin action", "A third plugin action", "Export the folder list", "Rescan this folder" }) do
        rows[#rows + 1] = { noop_spec(label) }
    end
    return "/mnt/onboard/Books", rows
end
capture("scroll-sheet", homePage, function()
    Sheets.showPlus(manager, { back = noop })
    return manager.plus_dialog
end, function(name, sheet)
    local f = sheet.frame
    local d = f and f.dimen
    local inner = d and d.x + d.w - f.bordersize
    local s = sheet.scroll
    local content = s and s.dimen and s.dimen.x + s[1]:getSize().w
    report(name, inner, content, true)
end)

-- Dispatch through the actual child-first gesture path, one pixel
-- outside the frame, vertically centered on the bar.
local function outsideTap(name, window, right)
    local at = painted_bars[#painted_bars]
    if not at or not right then return end
    local bar_point = Geom:new{ x = at.x + 1, y = at.y + math.floor(at.h * 0.8), w = 1, h = 1 }
    window:handleEvent(Event:new("Gesture", { ges = "tap", pos = bar_point }))
    if at.bar.low <= 0 then print("KOBO_BAD " .. name .. ": tap on bar did not scroll") end
    local point = Geom:new{ x = right + 1, y = at.y + math.floor(at.h / 2), w = 1, h = 1 }
    window:handleEvent(Event:new("Gesture", { ges = "tap", pos = point }))
    for _, win in ipairs(UIManager._window_stack) do
        if win.widget == window then
            print("KOBO_BAD " .. name .. ": outside tap did not dismiss")
            return
        end
    end
    step(name .. ": outside tap dismissed")
end

-- 3. The footnote sheet with a note longer than its space.
local NOTE = "<p>The harbour lights were moved inland in 1893, after the second storm. The old lamp room "
    .. "was kept as a store for rope and paint, and the keeper's log from that winter was the only record "
    .. "of the week the supply boat did not come.</p>"
capture("scroll-footnote", readerPage, function()
    Footnote.pending = { link = { a_xpointer = "/a", link_y = 260 },
        document = { getTextFromXPointer = function() return "12" end } }
    local popup = FootnoteWidget:new{
        html = NOTE .. NOTE .. NOTE .. NOTE .. NOTE .. NOTE .. NOTE .. NOTE .. NOTE .. NOTE,
        doc_font_size = 40, doc_margins = { left = 110, right = 110, top = 40, bottom = 40 },
        dialog = ui, close_callback = noop, follow_callback = noop,
    }
    Footnote.pending = nil
    UIManager:show(popup)
    return popup
end, function(name, popup)
    local f = popup._fern_frame
    local border = math.max(1, math.floor(1.5 * math.min(W, H) / 500 + 0.5))
    local inner = f and f.x + f.w - border
    local box = popup.htmlwidget and popup.htmlwidget.htmlbox_widget
    local content = box and box.dimen and box.dimen.x and box.dimen.x + box.dimen.w
    report(name, inner, content, true)
    outsideTap(name, popup, f and f.x + f.w)
end)

-- 4. The text viewer (book description, logs) in the popup frame.
capture("scroll-viewer", readerPage, function()
    return show(TextViewer:new{ title = "Description", text = LONG })
end, function(name, viewer)
    local f = viewer.frame
    local d = f and f.dimen
    local inner = d and d.x + d.w - f.bordersize
    local sw = viewer.scroll_widget
    local content = sw and sw.dimen and sw.text_widget and sw.dimen.x + sw.text_widget:getSize().w
    report(name, inner, content, true)
    outsideTap(name, viewer, d and d.x + d.w)
end)

-- 5. A message given a height scrolls, with the bar beyond the ×.
capture("scroll-message", readerPage, function()
    return show(InfoMessage:new{ text = LONG .. "\n\n" .. LONG, height = 700 })
end, function(name, msg)
    local f = frameOf(msg)
    local d = f and f.dimen
    local inner = d and d.x + d.w - f.bordersize
    local tw
    for _, item in ipairs(type(f and f[1]) == "table" and f[1] or {}) do
        if type(item) == "table" and item.v_scroll_bar then tw = item end
    end
    local content = tw and tw.dimen and tw.text_widget and tw.dimen.x + tw.text_widget:getSize().w
    report(name, inner, content, true)
end)

-- 6. A choice dialog with more buttons than the screen holds.
capture("scroll-buttons", readerPage, function()
    local rows = {}
    for i = 1, 34 do rows[#rows + 1] = { { text = "Collection " .. i, callback = noop } } end
    return show(ButtonDialog:new{ title = "Add to collection", title_align = "center", buttons = rows })
end, function(name, dialog)
    local f = frameOf(dialog)
    local d = f and f.dimen
    local inner = d and d.x + d.w - f.bordersize
    local c = dialog.cropping_widget
    local content = c and c.dimen and c.dimen.x and c.dimen.x + c[1]:getSize().w
    report(name, inner, content, true)
end)

-- 7. A multi-line input field: its bar belongs to the field, not the popup.
capture("scroll-input", readerPage, function()
    local dialog = InputDialog:new{ title = "Note", input = LONG, allow_newline = true, text_height = 300,
        buttons = { { { text = "Cancel", id = "close", callback = noop }, { text = "Save", callback = noop } } } }
    show(dialog)
    return dialog
end, function(name, dialog)
    local input = dialog._input_widget
    local f = input._frame_textwidget
    local sw = input.text_widget
    report(name, f.dimen.x + f.dimen.w - f.margin - f.bordersize, sw.dimen.x + sw.text_widget:getSize().w, true)
end)

step("rendered " .. #results .. " screens")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
