-- Render scene: the original and partly-Fern KOReader screens a Fern user can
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

-- Every Fern user patch, in the order the device's userpatch loader runs
-- them (by name), so each "after" screen is what a Fern user sees: the
-- shared dialog frame, quiet toasts, library rows and pickers, the reader
-- and Home sheets, the Undo, the theme and the rest. A patch that needs a
-- real device or book (the FW6 battery reader, Storyteller pagination and
-- first rotation) is skipped and says so; one that fails to load is logged
-- with KOBO_STEP and the screens render without it.
dofile("/patches/KoboThemeLoad.lua")
local fern = {}
local SKIP = { ["1-storyteller-pagination"] = "needs a CRengine book",
    ["2-kobo-fw6-battery"] = "reads the Kobo's battery files",
    ["2-storyteller-first-rotation"] = "needs a reader rotation" }
do
    local names = {}
    for name in lfs.dir("/patches") do
        local base = name:match("^(%d+%-.+)%.lua$")
        if base then names[#names + 1] = base end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        if SKIP[name] then
            step("patch skipped " .. name .. ": " .. SKIP[name])
        else
            local loaded, result = pcall(dofile, "/patches/" .. name .. ".lua")
            fern[name] = loaded and (result or true) or nil
            step((loaded and "patch loaded " or "patch failed ") .. name .. (loaded and "" or (": " .. tostring(result))))
        end
    end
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
-- night: software night mode, as the other scenes render it (the theme's
-- night tokens, the buffer painted inverted and saved with the inverse
-- flag cleared, so the PNG shows what the reader sees).
local function nightMode(on)
    screen.night_mode = on
    local Theme = package.loaded.kobo_theme
    if type(Theme) == "table" and Theme.invalidate then pcall(Theme.invalidate) end
end
local function shot(id, under, fn, night)
    clearStack()
    if night then nightMode(true) end
    local good, why = xpcall(function()
        fn()
        assert(#UIManager._window_stack > 0, "nothing was shown")
        if night then screen.bb:setInverse(1) end
        paintStack(under)
        screen.bb:setInverse(0)
        emit(id)
    end, function(e) return tostring(e) .. " | " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 600) end)
    screen.bb:setInverse(0)
    if night then nightMode(false) end
    if good then results[#results + 1] = id
    else step("failed " .. id .. ": " .. tostring(why)) end
    clearStack()
end
local function show(w) UIManager:show(w); return w end
step("fixtures")

local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local MultiConfirmBox = require("ui/widget/multiconfirmbox")
local ButtonDialog = require("ui/widget/buttondialog")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local SpinWidget = require("ui/widget/spinwidget")
local DoubleSpinWidget = require("ui/widget/doublespinwidget")
local DateTimeWidget = require("ui/widget/datetimewidget")
local KeyValuePage = require("ui/widget/keyvaluepage")
local TextViewer = require("ui/widget/textviewer")
local Menu = require("ui/widget/menu")

local function inst(class, fields)
    return setmetatable(fields or {}, { __index = class })
end

------------------------------------------------------------------------------
-- 1 Reading footer: the real ReaderFooter (with Fern's footer patch and theme
-- hook) under the stand-in page, stock default items, all at once. Fern has no
-- progress bar and no page count; a new install starts with the footer off.
local ReaderToc = require("apps/reader/modules/readertoc")
local function newToc()
    local toc = ReaderToc:new{ ui = ui, view = view }
    toc.pageno = 62
    toc:onReadSettings(doc_settings)
    ui.toc = toc
    return toc
end
shot("01-reader-footer", "reader", function()
    newToc()
    local ReaderFooter = require("apps/reader/modules/readerfooter")
    local saved = require("util").tableDeepCopy(ReaderFooter.default_settings)
    saved.all_at_once = true
    G_reader_settings:saveSetting("footer", saved)
    local footer = ReaderFooter:new{ ui = ui, view = view }
    assert(footer.settings.disable_progress_bar and not footer.settings.page_progress,
        "2-fern-reading-footer.lua is not loaded")
    footer.pageno = 62
    footer:onReaderReady()
    footer:onPageUpdate(62)
    ui.footer = footer
    local WidgetContainer = require("ui/widget/container/widgetcontainer")
    local holder = WidgetContainer:new{ dimen = Geom:new{ x = 0, y = 0, w = W, h = H } }
    function holder:paintTo(bb, x, y) footer:paintTo(bb, x, y) end
    UIManager:show(holder)
end)

-- 2 Dictionary result, 26 Wikipedia result: DictQuickLookup with a made-up
-- entry; the reader's dictionary module stand-in carries the stock layout.
local DictQuickLookup = require("ui/widget/dictquicklookup")
local dict_ui = stub("dict_ui", {
    document = doc, view = nil, handleEvent = noop, doc_settings = doc_settings,
    highlight = { highlight_dialog = nil, onClose = noop, clear = noop },
    dictionary = { _dict_buttons = {}, default_layout = {
        { "prev_dict", "highlight", "next_dict" },
        { "wikipedia", "search", "close" },
    }, preset_obj = { presets = {} } },
    wikipedia = { getWikiLanguages = function() return { "en" }, "en" end, setLastSelectedLanguage = noop },
    link = { onGotoLink = noop },
})
shot("02-dictionary-result", "reader", function()
    show(DictQuickLookup:new{
        ui = dict_ui, word = "harbour", is_wiki = false,
        word_boxes = { Geom:new{ x = 640, y = 236, w = 130, h = 34 } },
        results = {
            { dict = "Example English Dictionary", word = "harbour", is_html = false,
              definition = "harbour (n.)\n1. A place on the coast where vessels may find shelter, especially one "
                .. "protected from rough water by piers, jetties and other artificial structures.\n2. A place of "
                .. "refuge.\n\nharbour (v.)\n1. To keep a thought or feeling secretly in mind.\n2. To shelter "
                .. "or hide someone." },
            { dict = "Example Thesaurus", word = "harbour", is_html = false,
              definition = "port, anchorage, haven, marina, dock, mooring" },
        },
    })
end)
shot("03-word-long-press", "reader", function()
    -- Stock long-press on one word goes straight to the dictionary; the Fern
    -- "Selected word" sheet only follows a long final hold (rendered by
    -- scene-reader-sheets.lua). This is the quick-hold result: the popup
    -- over the word, positioned below it.
    show(DictQuickLookup:new{
        ui = dict_ui, word = "gulls", is_wiki = false,
        word_boxes = { Geom:new{ x = 420, y = 302, w = 96, h = 34 } },
        results = { { dict = "Example English Dictionary", word = "gull", is_html = false,
            definition = "gull (n.)\nA long-winged, web-footed seabird with a raucous call, typically "
                .. "having white plumage with a grey or black back." } },
    })
end)
shot("26-wikipedia-result", "reader", function()
    show(DictQuickLookup:new{
        ui = dict_ui, word = "Tide", is_wiki = true, lang = "en",
        word_boxes = { Geom:new{ x = 300, y = 236, w = 90, h = 34 } },
        results = { { dict = "Wikipedia en", word = "Tide", is_html = false, lang = "en",
            definition = "Tides are the rise and fall of sea levels caused by the combined effects of the "
                .. "gravitational forces exerted by the Moon and the Sun, and the rotation of the Earth.\n\n"
                .. "(Fixture text written for this render.)" } },
    })
end)

-- 4 Table of contents: the real ReaderToc:onShowToc.
shot("04-table-of-contents", "none", function()
    local toc = newToc()
    toc:onShowToc()
end)

-- 5 Information message, 6 Opening a book (Fern hourglass patch).
shot("05-info-message", "reader", function()
    show(InfoMessage:new{ text = "No aligned narration at this word." })
end)
shot("05-info-message-connecting", "reader", function()
    show(InfoMessage:new{ text = _("Connecting to Wi-Fi…") })
end)
shot("06-opening-book", "none", function()
    local ReaderUI = require("apps/reader/readerui")
    local BD = require("ui/bidi")
    local filemanagerutil = require("apps/filemanager/filemanagerutil")
    -- The stock opening notice only; the reader itself is not started.
    ReaderUI.showReaderCoroutine = function(_self, file)
        UIManager:show(InfoMessage:new{
            text = T(_("Opening file '%1'."), BD.filepath(filemanagerutil.abbreviate(file))),
            timeout = 0.0,
        })
    end
    local loaded, why = pcall(dofile, "/patches/2-book-opening-hourglass.lua")
    if not loaded then step("hourglass patch failed: " .. tostring(why)) end
    ReaderUI:showReaderCoroutine(BOOK.file)
end)

-- 7 Sleep screen: the real Screensaver, message box and cover variants.
local Screensaver = require("ui/screensaver")
-- Screensaver:setup needs a running UI; a reader stand-in with no document
-- (so no per-book exclusion) is enough for the message and image types.
local function withReader(fn)
    local ReaderUI = require("apps/reader/readerui")
    local before = ReaderUI.instance
    ReaderUI.instance = { document = nil, doc_settings = doc_settings, bookinfo = ui.bookinfo }
    local good, why = pcall(fn)
    ReaderUI.instance = before
    assert(good, why)
end
local function sleep()
    withReader(function() Screensaver:setup(); Screensaver:show() end)
end
shot("07-sleep-screen-message", "reader", function()
    G_reader_settings:saveSetting("screensaver_type", "disable")
    G_reader_settings:saveSetting("screensaver_show_message", true)
    G_reader_settings:saveSetting("screensaver_img_background", "white")
    sleep()
end)
shot("07-sleep-screen-cover", "none", function()
    G_reader_settings:saveSetting("screensaver_type", "cover")
    G_reader_settings:saveSetting("lastfile", BOOK.file)
    G_reader_settings:saveSetting("screensaver_show_message", false)
    G_reader_settings:saveSetting("screensaver_img_background", "black")
    sleep()
end)
-- A book without a cover: black (2-sleep-screen-plain.lua), alone and with each kind of message, day and night.
for _i, message in ipairs({ "none", "box", "banner" }) do
    for _j, night in ipairs({ false, true }) do
        shot("07-sleep-no-cover-" .. message .. (night and "-night" or ""), "none", function()
            G_reader_settings:saveSetting("screensaver_type", "cover")
            G_reader_settings:saveSetting("lastfile", BOOK.file)
            G_reader_settings:saveSetting("screensaver_show_message", message ~= "none")
            G_reader_settings:saveSetting("screensaver_message_container", message == "banner" and "banner" or "box")
            local own = rawget(ui.bookinfo, "getCoverImage")
            ui.bookinfo.getCoverImage = noop
            local good, why = pcall(sleep)
            ui.bookinfo.getCoverImage = own
            assert(good, why)
        end, night)
    end
end
G_reader_settings:delSetting("screensaver_message_container")
fakeDevice.screen_saver_mode = false

-- Sleep screen cover: each fill around the uncropped cover, two with the
-- shadow, then the panel's row, its page on Home and in a book, and the
-- full-screen preview.
local crop = package.loaded.fern_sleep_crop
local function coverSettings(fill, shadow)
    assert(crop, "the Sleep screen cover patch is loaded")
    G_reader_settings:saveSetting("screensaver_type", "cover")
    G_reader_settings:saveSetting("lastfile", BOOK.file)
    G_reader_settings:saveSetting("screensaver_show_message", false)
    crop.setMode("never")
    crop.setFill(fill)
    crop.setShadow(shadow)
end
for _i, choice in ipairs(crop and crop.FILLS or {}) do
    shot("07-sleep-cover-" .. choice[1], "none", function() coverSettings(choice[1], false); sleep() end)
end
for _i, fill in ipairs({ "white", "blur" }) do
    shot("07-sleep-cover-" .. fill .. "-shadow", "none", function() coverSettings(fill, true); sleep() end)
end
fakeDevice.screen_saver_mode = false
-- Open the panel at Settings → Sleep & power → Sleep screen, then the rows named in `...`.
local function sleepPanel(host, ...)
    local Kobo = dofile("/patches/KoboMenuPanel.lua")
    local Screens = dofile("/patches/kobo-menu-screens.lua")(Kobo)
    local top = dofile("/patches/kobo-status-bar.lua").height()
    local host_ui = host == "reader" and ui or {}
    local tree = { { { id = "screensaver", text = _("Sleep screen"),
        sub_item_table = require("ui/elements/screensaver_menu") },
        -- A second row, as a page with one row opens that row's page instead.
        { id = "autosuspend", text = _("Autosuspend timeout"), callback = noop } } }
    local panel
    local function current() return panel end
    local tabs = Kobo.build(host, host_ui, tree, { panel_ref = current,
        tabs = host == "reader" and Screens.reader(host_ui, current) or Screens.home(host_ui) })
    panel = Kobo.Panel:new{ host = host, ui = host_ui, top = top, tab_item_table = tabs,
        last_index = host == "reader" and 4 or 2, not_shown = true }
    panel.not_shown = nil
    show(panel)
    for _i, name in ipairs({ _("Sleep & power"), _("Sleep screen"), ... }) do
        local found
        for _j, item in ipairs(panel.item_table) do
            if (item.text or item.text_func and item.text_func()) == name then found = item end
        end
        panel:onMenuSelect(assert(found, "no " .. name .. " row"))
    end
    return panel
end
local COVER_ROW = _("Sleep screen cover")
shot("07-sleep-screen-page", "none", function()
    coverSettings("blur", false)
    withReader(function() sleepPanel("home") end)
end)
shot("07-sleep-cover-page-home", "none", function()
    coverSettings("blur", false)
    withReader(function() sleepPanel("home", COVER_ROW) end)
end)
shot("07-sleep-cover-page-home-night", "none", function()
    coverSettings("blur", false)
    withReader(function() sleepPanel("home", COVER_ROW) end)
end, true)
shot("07-sleep-cover-page-book", "reader", function()
    coverSettings("white", true)
    withReader(function() sleepPanel("reader", COVER_ROW) end)
end)
shot("07-sleep-cover-full-preview", "none", function()
    coverSettings("blur", true)
    withReader(function()
        for _i, widget in ipairs(sleepPanel("home", COVER_ROW).widgets) do
            if widget.places and widget.model then return widget.model.openFull() end
        end
        error("no Sleep screen cover page")
    end)
end)
for _i, key in ipairs({ "fill", "shadow", "crop" }) do
    G_reader_settings:delSetting("fern_sleep_cover_" .. key)
end

-- 8 Footnote popup: the real FootnoteWidget with a short HTML note.
shot("08-footnote-popup", "reader", function()
    local FootnoteWidget = require("ui/widget/footnotewidget")
    show(FootnoteWidget:new{
        html = "<html><body><section><p>¹ The harbour posts were replaced in the spring after the storm; "
            .. "the oldest of them still stands at the end of the pier.</p></section></body></html>",
        doc_font_name = "Noto Serif", doc_font_size = screen:scaleBySize(18),
        doc_margins = { left = 30, right = 30, top = 30, bottom = 30 },
        follow_callback = noop, on_tap_close_callback = noop, close_callback = noop, dialog = nil,
    })
end)

-- 9 Keyboard, 12 Go to page (real ReaderGoto:onShowGotoDialog).
local ReaderGoto = require("apps/reader/modules/readergoto")
shot("12-go-to-page", "reader", function()
    local g = inst(ReaderGoto, { ui = ui, view = view, document = doc })
    g:onShowGotoDialog()
end)
shot("09-keyboard-text", "reader", function()
    local d = show(InputDialog:new{ title = _("Search library"), input = "harbour",
        buttons = { { { text = _("Cancel"), id = "close", callback = noop },
                      { text = _("Search"), is_enter_default = true, callback = noop } } } })
    d:onShowKeyboard()
end)

-- 10 History: the real FileManagerHistory list and its book hold dialog;
-- 34 Collections; 33 Book information; 49 Book description; 36 Folder
-- view; 46 Folder menu; 48 File hold dialog; 54 Folder plus menu; 55
-- Delete confirmation; 58 File search; 75 New folder; 72 Folder shortcuts.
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
local ReadHistory = require("readhistory")
local now = os.time()
ReadHistory.hist = {}
for i, b in ipairs(BOOKS) do
    table.insert(ReadHistory.hist, { file = b.file, text = b.file:match("([^/]+)$"), time = now - i * 86400 * 2,
        dim = nil, select_enabled = true })
end
ReadHistory._read = function() end
ReadHistory.reload = function() end
ReadHistory.ensureLastFile = noop

shot("36-folder-view", "none", function() fileManager(SUB) end)
shot("10-history", "none", function()
    fileManager(SUB)
    fm.history:onShowHist()
end)
shot("10-history-book-hold", "none", function()
    fileManager(SUB)
    fm.history:onShowHist()
    local menu = fm.history.booklist_menu or fm.history.hist_menu
    assert(menu, "history menu")
    menu:onMenuHold(menu.item_table[1])
end)
shot("34-collections", "none", function()
    fileManager(SUB)
    local ReadCollection = require("readcollection")
    ReadCollection.coll = ReadCollection.coll or {}
    ReadCollection.coll[ReadCollection.default_collection_name] = ReadCollection.coll[ReadCollection.default_collection_name] or {}
    pcall(function()
        for i = 1, 3 do ReadCollection:addItem(BOOKS[i].file, ReadCollection.default_collection_name) end
        ReadCollection:addCollection("Sea stories")
        ReadCollection:addItem(BOOKS[2].file, "Sea stories")
        ReadCollection:addCollection("To reread")
    end)
    ReadCollection.write = noop
    ReadCollection._read = noop
    fm.collections:onShowCollList()
end)
shot("34-collection-favorites", "none", function()
    fileManager(SUB)
    local ReadCollection = require("readcollection")
    ReadCollection.write = noop
    fm.collections:onShowColl()
end)
shot("33-book-information", "none", function()
    fileManager(SUB)
    fm.bookinfo:show(BOOK.file, PROPS)
end)
shot("49-book-description", "none", function()
    fileManager(SUB)
    fm.bookinfo:onShowBookDescription(PROPS.description, BOOK.file)
end)
shot("46-folder-menu", "none", function()
    fileManager(SUB)
    fm.menu:onShowMenu()
end)
shot("48-file-hold-dialog", "none", function()
    fileManager(SUB)
    local fc = fm.file_chooser
    local item
    for _, it in ipairs(fc.item_table) do if it.path == BOOK.file then item = it end end
    assert(item, "book item in folder")
    fc:onFileHold(item)
end)
shot("54-folder-plus-menu", "none", function()
    fileManager(SUB)
    fm:onShowPlusMenu()
end)
shot("55-delete-confirmation", "none", function()
    fileManager(SUB)
    fm:showDeleteFileDialog(BOOK.file)
end)
shot("58-file-search", "none", function()
    fileManager(SUB)
    fm.filesearcher:onShowFileSearch()
end)
shot("75-new-folder", "none", function()
    fileManager(SUB)
    fm:createFolder()
end)
shot("72-folder-title-menu", "none", function()
    fileManager(SUB)
    fm:onShowFolderMenu()
end)

-- 11 Note editor, 15 Bookmarks list, 37 Highlight details, 59 Bookmark
-- search: the real ReaderBookmark methods.
local ReaderBookmark = require("apps/reader/modules/readerbookmark")
local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local function bookmarks()
    G_reader_settings:saveSetting("bookmarks_items_per_page", Menu.items_per_page_default)
    ui.highlight = ReaderHighlight:new{ ui = ui, dialog = {}, document = doc, view = view }
    local bm = inst(ReaderBookmark, { ui = ui, view = view, document = doc })
    pcall(function() bm.sorting_mode = "page"; bm.items_per_page = nil end)
    ui.bookmark = bm
    ui.highlight = ui.highlight or { writePdfAnnotation = noop }
    return bm
end
shot("11-note-editor", "reader", function()
    bookmarks():setBookmarkNote(2, false)
end)
shot("15-bookmarks-list", "none", function()
    bookmarks():onShowBookmark()
end)
shot("37-highlight-details", "reader", function()
    bookmarks():showBookmarkDetails(2)
end)
shot("59-bookmark-search", "none", function()
    local bm = bookmarks()
    bm:onShowBookmark()
    bm:onSearchBookmark()
end)

-- 13 Toast; 32 Extended selection (stock has no dialog: a toast-free page
-- with the start of the selection marked; here the copy notice).
shot("13-notification-toast", "reader", function()
    show(Notification:new{ text = _("Selection copied to clipboard.") })
end)

-- 16 Highlight color, 17 style pickers: the real ReaderHighlight methods.
local function highlight()
    local hl = ReaderHighlight:new{ ui = ui, dialog = {}, document = doc, view = view }
    hl.screen_h = H
    ui.highlight = hl
    return hl
end
shot("16-highlight-color", "reader", function() highlight():editHighlightColor(1) end)
shot("17-highlight-style", "reader", function() highlight():editHighlightStyle(1) end)

-- 18 Storyteller reading position (storyteller-book-sync.patch, ButtonDialog).
shot("18-storyteller-position", "reader", function()
    show(ButtonDialog:new{
        title = T(_("Choose a reading position\nKobo: %1   Storyteller: %2"), "19.5%", "23.1%"),
        dismissable = false,
        buttons = { { { text = _("Keep Kobo"), callback = noop }, { text = _("Use Storyteller"), callback = noop } },
                    { { text = _("Decide later"), callback = noop } } },
    })
end)

-- 19 Find in book, 22 results, 23 next/previous bar: the real ReaderSearch.
local ReaderSearch = require("apps/reader/modules/readersearch")
local function search()
    local s = inst(ReaderSearch, { ui = ui, view = view, document = doc, dialog = {},
        current_search_type = { regex = false }, findall_max_hits = 5000, max_hits = 2000 })
    pcall(function() s.findall_results_per_page = nil end)
    ui.search = s
    return s
end
shot("19-find-in-book", "reader", function() search():onShowFulltextSearchInput("harbour") end)
shot("22-find-results", "none", function()
    local s = search()
    s.last_search_text = "harbour"
    s.findall_results = {
        { start = "/body/DocFragment[3]/body/p[2]/text().10", ["end"] = "/body/DocFragment[3]/body/p[2]/text().17",
          prev_text = "the gulls walked between them as if they owned the ", matched_text = "harbour",
          next_text = " now. Mara stood at the end", pageno = 4 },
        { start = "/body/DocFragment[5]/body/p[1]/text().3", ["end"] = "/body/DocFragment[5]/body/p[1]/text().10",
          prev_text = "The ", matched_text = "harbour", next_text = " posts were replaced in the spring", pageno = 53 },
        { start = "/body/DocFragment[9]/body/p[6]/text().40", ["end"] = "/body/DocFragment[9]/body/p[6]/text().47",
          prev_text = "a light in the ", matched_text = "harbour", next_text = " that nobody had lit", pageno = 140 },
    }
    for _, item in ipairs(s.findall_results) do item.matched_word_prefix = ""; item.matched_word_suffix = "" end
    s.findall_results_max_count = 3
    s.last_search_hash = "harbour"
    s:onShowFindAllResults(true)
end)
shot("23-search-bar", "reader", function()
    local s = search()
    s.last_search_text = "harbour"
    s:onShowSearchDialog("harbour", 0, {}, true)
end)

-- 24 Translation: the real Translator with a made-up service answer.
shot("24-translation", "reader", function()
    local Translator = require("ui/translator")
    local Trapper = require("ui/trapper")
    local run = Trapper.dismissableRunInSubprocess
    Trapper.dismissableRunInSubprocess = function()
        return true, { { { "The tide had gone out further than anyone could remember.",
            "La marée était descendue plus loin que personne ne s'en souvenait." } }, nil, "fr" }
    end
    local good, why = pcall(Translator._showTranslation, Translator,
        "La marée était descendue plus loin que personne ne s'en souvenait.", true, "fr", "en", false)
    Trapper.dismissableRunInSubprocess = run
    assert(good, why)
end)

-- 25 Sleep timer (fork main.lua:3573 _showSleepTimerDialog): no help line,
-- opening at the last timer set (here 30 min, an earlier choice).
shot("25-sleep-timer", "reader", function()
    local timer = show(DateTimeWidget:new{
        title_text = _("Sleep timer"),
        hour = 0, min = 30, hour_min = 0, hour_max = 3, min_min = 0, min_max = 55, min_step = 5,
        min_hold_step = 5, ok_text = _("Set"), cancel_text = _("Cancel"), callback = noop,
    })
    paintStack("reader")
    for i, picker in ipairs{ timer.hour_widget, timer.min_widget } do
        local up, down = timer.layout[1][i], timer.layout[3][i]
        local value = picker.text_value.dimen
        assert(down.text == "−" and up.text == "+" and down.dimen.x < value.x and value.x < up.dimen.x,
            "sleep timer picker " .. i .. " must show − value + on one row")
    end
end)

-- 27 Numeric editors: SpinWidget and DoubleSpinWidget as the panel's
-- Custom value… rows open them (KoboMenuPanel.lua passes the stock item's
-- own widget); example values from the stock line spacing and margins.
shot("27-spin-widget", "reader", function()
    show(SpinWidget:new{ title_text = _("Line spacing"), info_text = _("Set line spacing (%)"),
        value = 100, value_min = 50, value_max = 200, value_step = 5, value_hold_step = 20,
        default_value = 100, unit = "%", ok_text = _("Set"), callback = noop })
end)
shot("27-double-spin-widget", "reader", function()
    show(DoubleSpinWidget:new{ title_text = _("Left/right margins"), info_text = _("Set left and right margins"),
        left_text = _("Left"), left_value = 15, left_min = 0, left_max = 140, left_default = 15,
        right_text = _("Right"), right_value = 15, right_min = 0, right_max = 140, right_default = 15,
        unit = "px", callback = noop })
end)

-- 14 Classic narration bar, 28 Full-screen player, 40 Active sleep timer:
-- the plugin's real AudiobookPlayer (staged from the fork).
local Player
do
    package.loaded.audiobook_gettext = function(s) return s end
    local loaded, result = pcall(dofile, "/patches/audiobook/audiobookplayer.lua")
    if loaded then Player = result else step("audiobook player not staged: " .. tostring(result)) end
end
local psettings = { corner_audio_player = false }
local plugin = {
    getSetting = function(_, k, default) if psettings[k] == nil then return default end return psettings[k] end,
    setSetting = function(_, k, v) psettings[k] = v end,
}
local function newPlayer(full)
    local p = Player:new{
        plugin = plugin, start_minimized = not full, is_playing = true,
        title = "Chapter Eight", chapter_title = "8. Chapter Eight", current_time_str = "12:04 / 41:10",
        playback_speed = 1.15, volume_pct = 50,
        on_play_pause = noop, on_skip_back = noop, on_skip_forward = noop, on_speed = noop, on_refocus = noop,
        on_volume = noop, on_close = noop, on_chapter_list = noop,
    }
    p.visible = true
    return p
end
shot("14-narration-bar", "reader", function()
    assert(Player, "player staged")
    local p = newPlayer(false)
    UIManager:show(p)
end)
shot("28-full-screen-player", "reader", function()
    assert(Player, "player staged")
    local p = newPlayer(true)
    p._minimized = false
    p.alpha = nil
    p.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    UIManager:show(p)
end)
shot("40-active-sleep-timer", "reader", function()
    assert(Player, "player staged")
    local p = newPlayer(false)
    p._sleep_timer_active = true
    p._sleep_timer_remaining = 23 * 60 + 40
    UIManager:show(p)
    p:onSleepTimer()
end)

-- 20 Audio chapter list (fork mediasync.lua:3367-3400, a modal Menu at 80 x 70 %).
shot("20-audio-chapters", "reader", function()
    local CenterContainer = require("ui/widget/container/centercontainer")
    local InputContainer = require("ui/widget/container/inputcontainer")
    local items = {}
    for i, v in ipairs(TOC) do
        -- fork mediasync.lua:3671: "<title>  (<duration>)"
        if v.depth == 2 then items[#items + 1] = { text = v.title .. "  (" .. string.format("%d:%02d",
            18 + (i * 7) % 17, (i * 13) % 60) .. ")", callback = noop } end
    end
    items.current = 8
    local menu = Menu:new{ title = "Chapters", item_table = items, width = W * 0.8, height = H * 0.7 }
    UIManager:show(InputContainer:new{ dimen = screen:getSize(),
        CenterContainer:new{ dimen = screen:getSize(), menu } })
end)

-- 21 End of book: the real ReaderStatus:onEndOfBook.
shot("21-end-of-book", "reader", function()
    local ReaderStatus = require("apps/reader/modules/readerstatus")
    G_reader_settings:saveSetting("lastfile", BOOK.file)
    local s = inst(ReaderStatus, { ui = ui, document = doc, view = view })
    s:onEndOfBook()
end)

-- 29 USB prompt, 41 Turn on Wi-Fi, 45 Low battery, 60 Set as default,
-- 61 Restart: the stock ConfirmBox texts.
shot("29-usb-prompt", "reader", function()
    local MassStorage = require("ui/elements/mass_storage")
    MassStorage.isEnabled = ret(true)
    MassStorage:start(true)
end)
shot("41-turn-on-wifi", "reader", function() NetworkMgr:promptWifiOn(noop) end)
shot("45-low-battery", "reader", function()
    show(ConfirmBox:new{ text = T(_("Low battery level: %1 %\n\nDismiss battery level alert?"), 9),
        ok_text = _("Dismiss"), dismissable = false, ok_callback = noop })
end)
shot("60-set-as-default", "reader", function()
    -- KoboMenuPanel.lua:626 hands a held Text choice to the stock prompt
    -- (configdialog.lua ConfigDialog:onMakeDefault), named as the panel row.
    show(ConfirmBox:new{ text = T(_("Set default %1 to %2?"), "Line spacing", "100%"),
        ok_text = _("Set as default"), ok_callback = noop })
end)
shot("61-restart-prompt", "reader", function()
    show(ConfirmBox:new{ text = _("This will take effect on next restart."), ok_text = _("Restart now"),
        cancel_text = _("Restart later"), ok_callback = noop })
end)

-- 30 Skim to, 35 Book status: real widgets on the reader stand-ins.
shot("30-skim-to", "reader", function()
    local SkimToWidget = require("ui/widget/skimtowidget")
    newToc()
    ui.bookmark = bookmarks()
    show(SkimToWidget:new{ ui = ui, callback_switch_to_goto = noop })
end)
shot("35-book-status", "none", function()
    local BookStatusWidget = require("ui/widget/bookstatuswidget")
    newToc()
    show(BookStatusWidget:new{ ui = ui })
end)

-- 38 Wi-Fi network list: the real NetworkSetting with made-up networks.
shot("38-wifi-networks", "reader", function()
    local NetworkSetting = require("ui/widget/networksetting")
    show(NetworkSetting:new{ network_list = {
        { ["ssid"] = "Example network", signal_level = -48, signal_quality = 92, flags = "[WPA2-PSK-CCMP][ESS]", connected = false },
        { ["ssid"] = "Harbour Café", signal_level = -61, signal_quality = 70, flags = "[WPA2-PSK-CCMP][ESS]" },
        { ["ssid"] = "Library guest", signal_level = -70, signal_quality = 55, flags = "[ESS]" },
        { ["ssid"] = "Upstairs", signal_level = -82, signal_quality = 30, flags = "[WPA2-PSK-CCMP][ESS]" },
    }, connect_callback = noop })
end)

-- 39 Battery statistics (batterystat.koplugin main.lua:198-265; the plugin
-- is not in the image): KeyValuePage with the plugin's own rows, title and
-- options, made-up numbers.
shot("39-battery-statistics", "none", function()
    local I = "   " -- the plugin's INDENTATION
    local function usage(kv, total, pct, rate, last, last_name, consumed)
        kv[#kv + 1] = { I .. _("Total time:"), total }
        kv[#kv + 1] = { I .. (consumed or _("Consumed:")), pct, "%" }
        kv[#kv + 1] = { I .. _("Change per hour:"), rate }
        kv[#kv + 1] = { I .. last_name, last }
    end
    local kv = {}
    kv[#kv + 1] = { _("Awake since last charge"), "" }
    usage(kv, "5:23", "21", "3.9", "18:28", _("Estimated remaining time:"))
    kv[#kv + 1] = { _("Sleeping since last charge"), "" }
    usage(kv, "12:07", "7", "0.6", "120:00", _("Estimated remaining time:"))
    kv[#kv + 1] = { _("During last charge"), "" }
    usage(kv, "1:52", "64", "34.3", "0:49", _("Estimated time for charging:"), _("Charged:"))
    kv[#kv + 1] = { _("Since last charge"), "" }
    usage(kv, "17:30", "28", "1.6", "45:00", _("Estimated remaining time:"))
    kv[#kv].separator = true
    kv[#kv + 1] = { _("Tap to reset the data"), "", callback = noop }
    show(KeyValuePage:new{ title = _("Battery statistics") .. " (72%)", kv_pairs = kv, single_page = true })
end)

-- 43 Resume prompt (fork main.lua:3496, as the audio area trimmed it: the
-- question and the chapter, no Book or Last played line), 44 No-headphones
-- advisory (fork btui.lua:960-1010), 56 Narration editor (fork main.lua:1107).
shot("43-resume-prompt", "reader", function()
    show(ConfirmBox:new{ text = table.concat({ T(_("Continue listening from %1?"), "1:12:40"),
        T(_("Chapter: %1"), "8. Chapter Eight") }, "\n"),
        ok_text = _("Resume"), cancel_text = _("Start from current page"), ok_callback = noop })
end)
shot("44-no-headphones", "reader", function()
    show(ButtonDialog:new{
        title = T(_("Bluetooth is on but %1 is not connected, so you will not hear anything."), "Headphones"),
        buttons = { { { text = T(_("Reconnect %1"), "Headphones"), callback = noop } },
                    { { text = _("Play anyway"), callback = noop } } },
    })
end)
shot("56-narration-value", "reader", function()
    show(SpinWidget:new{ title_text = _("Surrounding text"),
        info_text = _("How visible the text around the narrated sentence is while listening. 100% keeps normal text."),
        value = 60, value_min = 0, value_max = 100, value_step = 5, value_hold_step = 10,
        unit = "%", ok_text = _("Set"), callback = noop })
end)

-- 47 Browse annotations (Library › Browse annotations runs the stock
-- "Bookmark browser"): its source dialog, then the list for two books whose
-- sidecars hold the made-up annotations.
local DocSettings = require("docsettings")
for i = 1, 2 do
    local ds = DocSettings:open(BOOKS[i].file)
    ds:saveSetting("annotations", ANNOTATIONS)
    ds:saveSetting("doc_props", { title = BOOKS[i].title, authors = BOOKS[i].authors })
    ds:saveSetting("summary", { status = "reading" })
    ds:saveSetting("percent_finished", 0.2 * i)
    ds:flush()
end
shot("47-browse-annotations-source", "none", function()
    fileManager(SUB)
    fm.collections:onShowBookmarkBrowser()
end)
shot("47-browse-annotations", "none", function()
    fileManager(SUB)
    local BookmarkBrowser = require("ui/widget/bookmarkbrowser")
    BookmarkBrowser.ui = fm
    BookmarkBrowser.source_key = "history"
    BookmarkBrowser:show({ [BOOKS[1].file] = true, [BOOKS[2].file] = true }, fm)
end)

-- 50 Advanced screen settings: KoboStatusPopups' bare TouchMenu, through the
-- real popup hand-off with the file manager's real menu.
shot("50-advanced-screen-settings", "none", function()
    fileManager(SUB)
    local Popups = dofile("/patches/KoboStatusPopups.lua")
    local popup = Popups.openScreen({ ui = fm })
    Popups.openAdvancedScreen(popup)
    -- Keep only the menu the link opened (the popup hands off and closes).
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        if stack[i].widget == popup then table.remove(stack, i) end
    end
end)

-- 51 Reading statistics, Current book (statistics.koplugin main.lua:1258,
-- 1613-1672; the plugin is not in the image): KeyValuePage with the
-- plugin's own rows and options, made-up numbers.
shot("51-reading-statistics", "none", function()
    local more = "▸"
    show(KeyValuePage:new{ title = _("Current statistics"), value_align = "right", single_page = true, kv_pairs = {
        { _("Time spent reading this session"), "38m" },
        { _("Pages read this session"), 17, separator = true },
        { _("Time spent reading today") .. " " .. more, "52m", callback = noop },
        { _("Pages read today"), 24, separator = true },
        { _("Total time spent on this book"), "6h 41m" },
        { _("Time spent reading"), "6h 12m" },
        { _("Estimated reading time left") .. " ⓘ", "4h 33m", callback = noop, separator = true },
        { _("Days reading this book") .. " " .. more, 18, callback = noop },
        { _("Average time per day"), "22m", separator = true },
        { _("Book start date"), "(40 days ago) 2026-11-01" },
        { _("Estimated finish date") .. " ⓘ", "(in 12 days) 2026-12-23", callback = noop, separator = true },
        { _("Current page/Total pages"), "62/318" },
        { _("Pages read"), "61 (19%)" },
        { _("Average time per page"), "1m 4s", separator = true },
        { _("Book highlights"), 6 },
        { _("Book notes"), 2 },
    } })
end)

-- 52 Row help text (touchmenu.lua:934): InfoMessage of the row's help.
shot("52-row-help", "reader", function()
    -- The stock Auto DPI row's help text (screen_dpi_menu_table.lua:55).
    show(InfoMessage:new{ text = _("The DPI of your screen is automatically detected so items can be drawn with the right amount of pixels. This will usually display at (roughly) the same size on different devices, while remaining sharp. Increasing the DPI setting will result in larger text and icons, while a lower DPI setting will look smaller on the screen."),
        timeout = nil })
end)

-- 53 Book cover viewer: ImageViewer with the made-up cover.
shot("53-cover-viewer", "none", function()
    local ImageViewer = require("ui/widget/imageviewer")
    local cover = fixtureCover()
    show(ImageViewer:new{ image = cover, with_title_bar = false, fullscreen = true, image_disposable = true,
        scale_factor = 0 })
end)

-- 57 Frontlight dialog: the real FrontLightWidget on the power fixture.
shot("57-frontlight", "reader", function()
    local FrontLightWidget = require("ui/widget/frontlightwidget")
    show(FrontLightWidget:new{})
end)

------------------------------------------------------------------------------
-- Ranks 61+: cheap rows with the same shared dialogs.
shot("63-wifi-password", "reader", function()
    local d = show(InputDialog:new{ title = "Example network", input = "", input_hint = _("password"),
        text_type = "password", buttons = { { { text = _("Cancel"), id = "close", callback = noop },
        { text = _("Connect"), is_enter_default = true, callback = noop } } } })
    d:onShowKeyboard()
end)
shot("68-found-audiobook", "reader", function()
    -- fork main.lua:2112
    show(ConfirmBox:new{ text = T(_("No embedded narration found for this book.\n\nFound matching audiobook:\n%1\n\nPlay it?"),
        "Tidewater Lanterns.m4b"), ok_text = _("Play"), cancel_text = _("Cancel"), ok_callback = noop })
end)
shot("80-reset-book-settings", "none", function()
    fileManager(SUB)
    local filemanagerutil = require("apps/filemanager/filemanagerutil")
    local button = filemanagerutil.genResetSettingsButton(BOOK.file, noop)
    assert(button and button.callback, "reset button")
    button.callback()
end)
shot("85-about-fern", "reader", function()
    local M = fern["2-fern-name"]
    assert(type(M) == "table" and M.showAbout, "fern name patch")
    M.showAbout()
end)
shot("85-about-fern-no-frond", "reader", function() -- the frond's file can't be drawn
    local M = fern["2-fern-name"]
    local logo = M.logo
    M.logo = "/no/such.svg"
    local good, why = pcall(M.showAbout)
    M.logo = logo
    assert(good, why)
end)
-- A streamed OPDS page that didn't load: the picture and the viewer as plugins/opds.koplugin/opdspse.lua:146-161 make them.
for _i, night in ipairs({ false, true }) do
    shot("86-opds-failed-page" .. (night and "-night" or ""), "none", function()
        show(require("ui/widget/imageviewer"):new{ fullscreen = true, with_title_bar = false, image_disposable = true,
            image = assert(require("ui/renderimage"):renderImageFile("resources/koreader.png", false), "a page") })
    end, night)
end

------------------------------------------------------------------------------
-- Shared dialog types on their own (one each), for the restyle work.
shot("shared-message-box", "reader", function()
    show(InfoMessage:new{ text = "Could not reach the Storyteller server. Your position was kept on this Kobo." })
end)
shot("shared-confirm-box", "reader", function()
    show(ConfirmBox:new{ text = _("Delete file permanently?") .. "\n\n" .. BOOK.file:match("([^/]+)$"),
        ok_text = _("Delete"), ok_callback = noop })
end)
shot("shared-multi-confirm-box", "reader", function()
    show(MultiConfirmBox:new{ text = _("You are connected to Wi-Fi network Example network."),
        choice1_text = _("Turn Wi-Fi off"), choice1_callback = noop,
        choice2_text = _("Connect"), choice2_callback = noop })
end)
shot("shared-button-dialog", "reader", function()
    show(ButtonDialog:new{ title = BOOK.title, title_align = "center", buttons = {
        { { text = _("Open"), callback = noop }, { text = _("Book information"), callback = noop } },
        { { text = _("Mark as read"), callback = noop }, { text = _("Reset"), callback = noop } },
        { { text = _("Delete"), callback = noop }, { text = _("Cancel"), callback = noop } },
    } })
end)
shot("shared-text-input-keyboard", "reader", function()
    local d = show(InputDialog:new{ title = _("Edit note"), input = "Return to this passage when the tide turns.",
        allow_newline = true, buttons = { { { text = _("Cancel"), id = "close", callback = noop },
        { text = _("Save"), is_enter_default = true, callback = noop } } } })
    d:onShowKeyboard()
end)
shot("shared-menu-list", "none", function()
    local items = {}
    for _, b in ipairs(BOOKS) do items[#items + 1] = { text = b.title, mandatory = b.authors } end
    show(Menu:new{ title = _("Menu"), item_table = items, is_borderless = true, is_popout = false,
        covers_fullscreen = true, title_bar_fm_style = true })
end)
-- The one pager ("← 2 / 3 →", 2-fern-consistency-chrome.lua) on a list
-- long enough to page, opened on its second page.
shot("shared-menu-list-pages", "none", function()
    local items = {}
    for i = 1, 3 do
        for _, b in ipairs(BOOKS) do items[#items + 1] = { text = b.title .. " · " .. i, mandatory = b.authors } end
    end
    local menu = show(Menu:new{ title = _("Menu"), item_table = items, is_borderless = true, is_popout = false,
        covers_fullscreen = true, title_bar_fm_style = true, perpage = 7 })
    if menu and menu.onNextPage then menu:onNextPage() end
end)
shot("shared-spin-widget", "reader", function()
    show(SpinWidget:new{ title_text = _("Font size"), value = 22, value_min = 12, value_max = 255,
        value_step = 0.5, value_hold_step = 4, precision = "%.1f", default_value = 22, ok_text = _("Set size"),
        callback = noop })
end)
shot("shared-date-time-widget", "reader", function()
    show(DateTimeWidget:new{ year = 2026, month = 12, day = 11, ok_text = _("Set date"),
        title_text = _("Set date"), callback = noop })
end)
shot("shared-key-value-page", "none", function()
    show(KeyValuePage:new{ title = _("Book information"), kv_pairs = {
        { _("Title:"), PROPS.title }, { _("Authors:"), PROPS.authors }, { _("Series:"), "Coast Trilogy #1" },
        { _("Pages:"), "318" }, { _("Language:"), "en" }, { _("Keywords:"), "Fiction, Sea" }, "----",
        { _("Filename:"), BOOK.file:match("([^/]+)$") }, { _("Format:"), "EPUB" }, { _("Size:"), "1.2 MB" },
    } })
end)
shot("shared-text-viewer", "reader", function()
    show(TextViewer:new{ title = PROPS.title, text = PAGE .. "\n\n" .. PAGE })
end)
shot("shared-toast", "reader", function()
    show(Notification:new{ text = T(_("Default highlight style changed to '%1'."), _("Underline")) })
end)

-- Night (CR6): one list, one dialog and the file browser in night mode, the
-- same fixtures as their day shots. The floating folder's night shot lives
-- in the library scene (requested there).
shot("night-menu-list-pages", "none", function()
    local items = {}
    for i = 1, 3 do
        for _, b in ipairs(BOOKS) do items[#items + 1] = { text = b.title .. " · " .. i, mandatory = b.authors } end
    end
    local menu = show(Menu:new{ title = _("Menu"), item_table = items, is_borderless = true, is_popout = false,
        covers_fullscreen = true, title_bar_fm_style = true, perpage = 7 })
    if menu and menu.onNextPage then menu:onNextPage() end
end, true)
shot("night-confirm-box", "reader", function()
    show(ConfirmBox:new{ text = _("Delete file permanently?") .. "\n\n" .. BOOK.file:match("([^/]+)$"),
        ok_text = _("Delete"), ok_callback = noop })
end, true)
shot("night-spin-widget", "reader", function()
    show(SpinWidget:new{ title_text = _("Font size"), value = 22, value_min = 12, value_max = 255,
        value_step = 0.5, value_hold_step = 4, precision = "%.1f", default_value = 22, ok_text = _("Set size"),
        callback = noop })
end, true)
shot("night-folder-view", "none", function() fileManager(SUB) end, true)

step("rendered " .. #results .. " screens")
local names = {}
for k in pairs(missed) do names[#names + 1] = k end
table.sort(names)
step("stub misses: " .. table.concat(names, ", "))
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
