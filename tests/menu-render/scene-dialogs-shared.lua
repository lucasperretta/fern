-- Render scene: the shared stock dialogs with Fern's one restyle
-- (patches/2-fern-dialogs-shared.lua, 2-fern-dialogs-quiet.lua) and the one
-- list restyle (2-fern-dialogs-lists.lua) on top of
-- the same fixtures as scene-stock-screens.lua, whose setup this copies.
-- One PNG per dialog, named fern-dialogs-<widget>, for before and after
-- against that scene's shared-* and numbered PNGs. Same run rules as
-- scene-stock-screens.lua (staged KOBO_PATCHES, private KOBO_RENDER_OUT).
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
        "2-book-opening-hourglass", "2-fern-dialogs-lists", "2-fern-dialogs-shared", "2-fern-dialogs-quiet" }) do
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
------------------------------------------------------------------------------
-- Shared dialogs, Fern restyle. The same contents as the stock scene.
shot("fern-dialogs-message", "reader", function()
    show(InfoMessage:new{ text = "Could not reach the Storyteller server. Your position was kept on this Kobo." })
end)
shot("fern-dialogs-confirm", "reader", function()
    show(ConfirmBox:new{ text = _("Delete file permanently?") .. "\n\n" .. BOOK.file:match("([^/]+)$"),
        ok_text = _("Delete"), ok_callback = noop })
end)
shot("fern-dialogs-multi-confirm", "reader", function()
    show(MultiConfirmBox:new{ text = _("You are connected to Wi-Fi network Example network."),
        choice1_text = _("Turn Wi-Fi off"), choice1_callback = noop,
        choice2_text = _("Connect"), choice2_callback = noop })
end)
shot("fern-dialogs-button-dialog", "reader", function()
    show(ButtonDialog:new{ title = BOOK.title, title_align = "center", buttons = {
        { { text = _("Open"), callback = noop }, { text = _("Book information"), callback = noop } },
        { { text = _("Mark as read"), callback = noop }, { text = _("Reset"), callback = noop } },
        { { text = _("Delete"), callback = noop }, { text = _("Cancel"), callback = noop } },
    } })
end)
shot("fern-dialogs-text-input", "reader", function()
    local d = show(InputDialog:new{ title = _("Edit note"), input = "Return to this passage when the tide turns.",
        allow_newline = true, buttons = { { { text = _("Cancel"), id = "close", callback = noop },
        { text = _("Save"), is_enter_default = true, callback = noop } } } })
    d:onShowKeyboard()
end)
shot("fern-dialogs-spin", "reader", function()
    show(SpinWidget:new{ title_text = _("Font size"), value = 22, value_min = 12, value_max = 255,
        value_step = 0.5, value_hold_step = 4, precision = "%.1f", default_value = 22, ok_text = _("Set size"),
        callback = noop })
end)
shot("fern-dialogs-date-time", "reader", function()
    show(DateTimeWidget:new{ year = 2026, month = 12, day = 11, ok_text = _("Set date"),
        title_text = _("Set date"), callback = noop })
end)
shot("fern-dialogs-text-viewer", "reader", function()
    show(TextViewer:new{ title = PROPS.title, text = PAGE .. "\n\n" .. PAGE })
end)
shot("fern-dialogs-about", "reader", function()
    local M = fern["2-fern-name"]
    assert(type(M) == "table" and M.showAbout, "fern name patch")
    M.showAbout()
end)
shot("fern-dialogs-usb", "reader", function()
    show(ConfirmBox:new{ text = _("Share storage via USB?"), ok_text = _("Share"), ok_callback = noop })
end)
shot("fern-dialogs-toast", "reader", function()
    -- The shared Undo's place (KoboUndo.lua, loaded at startup on the device).
    if not package.loaded.kobo_undo and io.open("/patches/KoboUndo.lua", "r") then
        pcall(dofile, "/patches/KoboUndo.lua")
    end
    show(Notification:new{ text = _("Disabled touch input") })
end)
shot("fern-dialogs-button-selector", "reader", function()
    local ButtonSelector = require("ui/widget/buttonselector")
    show(ButtonSelector:new{ title = _("Sort by"), values = { { _("Title"), "title" }, { _("Author"), "author" },
        { _("Last read"), "access" } }, current_value = "access", callback = noop })
end)
shot("fern-dialogs-multi-input", "reader", function()
    local MultiInputDialog = require("ui/widget/multiinputdialog")
    local d = show(MultiInputDialog:new{ title = _("Storyteller server"), fields = {
        { text = "https://books.example", hint = _("Address") }, { text = "", hint = _("Password"), text_type = "password" } },
        buttons = { { { text = _("Cancel"), id = "close", callback = noop }, { text = _("Save"), callback = noop } } } })
    d:onShowKeyboard()
end)
-- The book-information cover, opened the way stock opens it (the title bar
-- and × apply to this cover only); a picture in a book stays full-bleed.
shot("fern-dialogs-cover", "reader", function()
    local BookInfo = require("apps/filemanager/filemanagerbookinfo")
    local info = setmetatable({ document = doc, ui = ui, getCoverImage = function() return fixtureCover() end },
        { __index = BookInfo })
    info:onShowBookCover(BOOK.file)
end)
shot("fern-dialogs-picture", "reader", function()
    local ImageViewer = require("ui/widget/imageviewer")
    show(ImageViewer:new{ image = fixtureCover(), with_title_bar = false, fullscreen = true })
end)
-- A choice dialog without a Cancel of its own: the header with the ×.
shot("fern-dialogs-button-dialog-close", "reader", function()
    show(ButtonDialog:new{ title = BOOK.title, title_align = "center", buttons = {
        { { text = _("Open"), callback = noop }, { text = _("Book information"), callback = noop } },
        { { text = _("Mark as read"), callback = noop }, { text = _("Reset"), callback = noop } },
    } })
end)
shot("fern-dialogs-double-spin", "reader", function()
    show(DoubleSpinWidget:new{ title_text = _("Page margins"), left_text = _("Left"), right_text = _("Right"),
        left_value = 15, left_min = 0, left_max = 140, right_value = 15, right_min = 0, right_max = 140,
        callback = noop })
end)
shot("fern-dialogs-time", "reader", function()
    show(DateTimeWidget:new{ hour = 0, min = 30, ok_text = _("Start"), title_text = _("Sleep timer"),
        callback = noop })
end)
shot("fern-dialogs-frontlight", "reader", function()
    local FrontLightWidget = require("ui/widget/frontlightwidget")
    show(FrontLightWidget:new{})
end)
-- S9 keyboard, Tier 1 mockup (designed, not built: D3 in the proposal). The
-- same note editor at device size, as the design would draw it: the
-- dialog anchored just above the keyboard instead of centred in the space
-- left; keys as white boxes with the row-rule outline and the sheets' small
-- corner on paper, no gray gaps; labels in the UI sans, not monospace.
-- Done here by painting only; the patch changes nothing on the keyboard.
shot("fern-dialogs-keyboard-mock", "reader", function()
    local saved_infont = Font.fontmap.infont
    Font.fontmap.infont = Font.fontmap.cfont
    G_reader_settings:saveSetting("keyboard_key_border", false)
    local good, why = pcall(function()
        local d = show(InputDialog:new{ title = _("Edit note"), input = "Return to this passage when the tide turns.",
            allow_newline = true, buttons = { { { text = _("Cancel"), id = "close", callback = noop },
            { text = _("Save"), is_enter_default = true, callback = noop } } } })
        d:onShowKeyboard()
        local Popup = package.loaded.kobo_popup
        local line = Popup and Popup.tokenGray and Popup.tokenGray("row_line", BB.COLOR_LIGHT_GRAY) or BB.COLOR_LIGHT_GRAY
        local m = math.min(W, H)
        local r, inset = math.floor(5 * m / 500 + 0.5), math.max(2, math.floor(2 * m / 500 + 0.5))
        local function walk(w, depth)
            if type(w) ~= "table" or depth > 14 then return end
            if w.keyboard and w.label ~= nil and type(w[1]) == "table" and w[1].paintTo then
                local frame = w[1]
                local paint = frame.paintTo
                frame.paintTo = function(f, bb, x, y)
                    local size = f:getSize()
                    bb:paintRect(x, y, size.w, size.h, BB.COLOR_WHITE)
                    paint(f, bb, x, y)
                    bb:paintBorder(x + inset, y + inset, size.w - 2 * inset, size.h - 2 * inset, 1, line, r)
                end
                return
            end
            for i = 1, #w do walk(w[i], depth + 1) end
        end
        for _, win in ipairs(UIManager._window_stack) do walk(win.widget, 0) end
        -- Anchor the dialog above the keyboard.
        local center = d[1]
        local gap = math.floor(8 * m / 500 + 0.5)
        center.paintTo = function(c, bb, x, y)
            local fs = c[1]:getSize()
            c[1]:paintTo(bb, x + math.floor((c.dimen.w - fs.w) / 2), y + c.dimen.h - fs.h - gap)
        end
    end)
    Font.fontmap.infont = saved_infont
    G_reader_settings:delSetting("keyboard_key_border")
    assert(good, why)
end)

-- Q16 (recommended): the same dialogs with the popups' secondary buttons.
local Shared = fern["2-fern-dialogs-shared"]
for _, case in ipairs({
    { "fern-dialogs-q16-confirm", function()
        show(ConfirmBox:new{ text = _("Delete file permanently?") .. "\n\n" .. BOOK.file:match("([^/]+)$"),
            ok_text = _("Delete"), ok_callback = noop }) end },
    { "fern-dialogs-q16-button-dialog", function()
        show(ButtonDialog:new{ title = BOOK.title, buttons = {
            { { text = _("Open"), callback = noop }, { text = _("Book information"), callback = noop } },
            { { text = _("Mark as read"), callback = noop }, { text = _("Reset"), callback = noop } },
            { { text = _("Delete"), callback = noop }, { text = _("Cancel"), callback = noop } },
        } }) end },
}) do
    shot(case[1], "reader", function()
        Shared.POPUP_BUTTONS = true
        local good, why = pcall(case[2])
        Shared.POPUP_BUTTONS = false
        assert(good, why)
    end)
end
-- The shared list restyle: stock's contents list as ReaderToc builds it (page
-- numbers on the right, the current chapter), and a caller's detail callback
-- (the audiobook chapters: start time as m:ss).
local CHAPTERS = { "Prologue", "The Harbour", "Lanterns at Low Tide", "The Glass Orchard", "Small Weather",
    "Quiet Rooms", "The Almanac", "Epilogue" }
shot("fern-dialogs-list-contents", "reader", function()
    local items = {}
    for i, t in ipairs(CHAPTERS) do items[i] = { text = t, mandatory = tostring(i * 23 - 20) } end
    items.current = 3
    show(Menu:new{ title = _("Table of contents"), item_table = items, is_borderless = true,
        covers_fullscreen = true, single_line = true, align_baselines = true })
end)
shot("fern-dialogs-list-chapters", "reader", function()
    local items = {}
    for i, t in ipairs(CHAPTERS) do items[i] = { text = t, start = (i - 1) * 754 } end
    show(Menu:new{ title = _("Chapters"), item_table = items, is_borderless = true, covers_fullscreen = true,
        single_line = true, fern_list = {
            detail = function(item) return ("%d:%02d"):format(math.floor(item.start / 60), item.start % 60) end,
            current = function(item) return item.start == 754 * 2 end } })
end)

-- Round 4. The Wi-Fi network list (S38), look only: header with ×, white
-- rows with the row rule, 9 mm rows. Fixture networks only.
shot("fern-dialogs-wifi-list", "reader", function()
    local NetworkSetting = require("ui/widget/networksetting")
    local nets = {}
    for i, name in ipairs({ "Example network", "Library guest", "Cafe 5G", "Neighbour", "Printer-setup" }) do
        nets[i] = { ssid = name, signal_quality = 100 - i * 15, flags = i == 2 and "[ESS]" or "[WPA2-PSK-CCMP][ESS]",
            connected = i == 1 or nil, password = i == 3 and "x" or nil, bssid = "any", signal_level = -50 }
    end
    show(NetworkSetting:new{ network_list = nets })
end)
-- An error that waits for a tap: the one × beside its text (fern_close).
shot("fern-dialogs-message-close", "reader", function()
    show(InfoMessage:new{ text = "Connect the Kobo to Wi-Fi, then tap Start SSH.", fern_close = true })
end)
-- A long title keeps the × (F1), beside its first line.
shot("fern-dialogs-button-dialog-long", "reader", function()
    show(ButtonDialog:new{ title = "Remove this book from the collection and from every reading list on this Kobo?",
        buttons = { { { text = _("Remove"), callback = noop }, { text = _("Keep"), callback = noop } } } })
end)
-- Three pickers in a caller's width: − value + only when each side reaches 9 mm.
shot("fern-dialogs-date", "reader", function()
    show(DateTimeWidget:new{ year = 2026, month = 12, day = 11, hour = 21, min = 30, ok_text = _("Set"),
        title_text = _("Set date and time"), callback = noop })
end)

-- Behavior checks of the restyle, printed for the log.
do
    local box = ConfirmBox:new{ text = "x", ok_callback = noop }
    local close = box.key_events and box.key_events.Close
    step("check confirm page keys: " .. tostring(close and #close or 0) .. " close sequences")
    local fixed = ConfirmBox:new{ text = "x", dismissable = false, ok_callback = noop }
    step("check non-dismissable keeps no close keys: " .. tostring(fixed.key_events.Close == nil))
    local D = fern["2-fern-dialogs-quiet"]
    local function note(key)
        return InputDialog:new{ title = "Edit note", input = "", draft_key = key,
            buttons = { { { text = "Cancel", id = "close", callback = noop }, { text = "OK", callback = noop } } } }
    end
    local d = note("note-1")
    d._input_widget:setText("kept words")
    d.button_table:getButtonById("close").callback()
    step("check draft restored: " .. tostring(note("note-1"):getInputText() == "kept words"))
    step("check draft not on another note: " .. tostring(note("note-2"):getInputText() == ""))
    local secret = InputDialog:new{ title = "Password", input = "", text_type = "password", draft_key = "pw",
        buttons = { { { text = "Cancel", id = "close", callback = noop } } } }
    secret._input_widget:setText("hunter2")
    secret.button_table:getButtonById("close").callback()
    step("check no password draft: " .. tostring(D.drafts["note-1"] ~= nil and D.drafts.pw == nil))
    do
        local mm9 = math.ceil(9 * 300 / 25.4)
        local spin = SpinWidget:new{ title_text = "x", value = 22, value_min = 12, value_max = 255, callback = noop }
        local p = spin.value_widget
        local zone = p and p.frame and p.frame:getSize()
        local v = p and p.text_value and p.text_value:getSize()
        step("check spin side zone >= 9 mm: " .. tostring(zone and v and (zone.w - v.w) / 2 >= mm9
            and zone.h >= mm9) .. " (" .. tostring(zone and v and math.floor((zone.w - v.w) / 2)) .. " px, "
            .. tostring(zone and zone.h) .. " px tall)")
    end
    step("check toast muted: " .. tostring(Notification:notify("Font size set to: 22.", Notification.SOURCE_BOTTOM_MENU_MORE) == false))
end

step("rendered " .. #results .. " screens")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
