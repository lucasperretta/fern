-- Render scene: the book-opening notice (R86) over a made-up Home grid.
-- With the R86 patches it renders the book card (opening-card-*); with the
-- earlier patches (no package.loaded.fern_opening_card) the stock box with
-- the hourglass (opening-before-*):
--   *-day            Sage, a cover, a one-line title and its author
--   *-night          hardware-style night (painted inverted, saved with the
--                    inverse flag cleared), Keep palette hues off
--   *-night-hues     night with Keep palette hues
--   *-terracotta     the Terracotta palette
--   *-gray           color rendering off
--   *-not-indexed    no book info: no cover or author, the title from the
--                    file name (two lines, then an ellipsis)
--   *-two-lines      a long title on two lines
--   *-landscape      1680 x 1264
--   *-progress-*     (card only) the book's saved progress during engine updates
--                    after 2 s, at 42 %, day, night and Terracotta
-- It prints "KOBO_STEP card <name> x y w h slot ..." for each card, and
-- KOBO_BAD when the card is not centred, its size is not the design's, or a
-- engine refresh overwrites saved progress.
-- Run: KOBO_PATCHES=<staged patches> KOBO_RENDER_SCRIPT=$PWD/tests/menu-render/scene-opening-card.lua
--      KOBO_RENDER_OUT=<own tmp dir> sh tests/menu-render/run.sh
-- Fixtures only: made-up titles and covers; no file, network or radio is touched.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
G_reader_settings:saveSetting("home_dir", "/mnt/onboard/Books")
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
-- The engine's direct paint refreshes the slot; record where.
local refreshed = {}
screen.refreshUI = function(_, x, y, w, h) refreshed[#refreshed + 1] = { x = x, y = y, w = w, h = h } end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end }
setmetatable(power, { __index = function() return function() return false end end })
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    isKobo = true, hasGSensor = true, hasBattery = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {}, inhibitInputUntil = function() end } end
    if k == "getPowerDevice" then return function() return power end end
    if k == "powerd" then return power end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
step("env")

local UIManager = require("ui/uimanager")
local TextWidget = require("ui/widget/textwidget")
UIManager.scheduleIn = function() end
UIManager.nextTick = function() end
UIManager.tickAfterNext = function() end
UIManager.unschedule = function() end
UIManager.broadcastEvent = function() end
UIManager.event_handlers = UIManager.event_handlers or {}

-- Stock's opening (readerui.lua showReaderCoroutine) without the loader:
-- the notice, then the forced repaint, which paints the stack here.
local ReaderUI = require("apps/reader/readerui")
local InfoMessage = require("ui/widget/infomessage")
local BD = require("ui/bidi")
local filemanagerutil = require("apps/filemanager/filemanagerutil")
local T = require("ffi/util").template
local _ = require("gettext")
ReaderUI.showReaderCoroutine = function(_self, file, _provider, seamless)
    UIManager:show(InfoMessage:new{
        text = T(_("Opening file '%1'."), BD.filepath(filemanagerutil.abbreviate(file))),
        timeout = 0.0, invisible = seamless,
    })
    UIManager:forceRePaint()
end
ReaderUI.doShowReader = function() end
UIManager.forceRePaint = function()
    for _, win in ipairs(UIManager._window_stack) do
        local w = win.widget
        if not w.invisible then w:paintTo(screen.bb, win.x or 0, win.y or 0) end
    end
end

-- Made-up covers: a block of color, a rule and the title.
local function fixtureCover(title, author, color)
    local cover = BB.new(600, 900, BB.TYPE_BBRGB32)
    cover:paintRectRGB32(0, 0, 600, 900, BB.ColorRGB32(color[1], color[2], color[3], 0xFF))
    cover:paintRect(40, 200, 520, 4, BB.COLOR_WHITE)
    local y = 260
    for word in title:gmatch("%S+") do
        TextWidget:new{ text = word, face = Font:getFace("NotoSerif-Bold.ttf", 30), fgcolor = BB.COLOR_WHITE }
            :paintTo(cover, 60, y)
        y = y + 70
    end
    TextWidget:new{ text = author:upper(), face = Font:getFace("NotoSans-Regular.ttf", 16), fgcolor = BB.COLOR_WHITE }
        :paintTo(cover, 60, 800)
    return cover
end
local GRID = {
    { "Tidewater Lanterns", "Ada Example", { 0x6E, 0x3C, 0x3A } },
    { "The Glass Orchard", "R. Sample", { 0x2E, 0x3E, 0x52 } },
    { "Notes on Small Weather", "M. Placeholder", { 0xD9, 0xD2, 0xC4 } },
    { "Quiet Rooms", "J. Fixture", { 0x3F, 0x55, 0x3E } },
    { "Harbour Light", "Ada Example", { 0x24, 0x24, 0x24 } },
    { "Salt Lines", "T. Invented", { 0xB5, 0x8A, 0x63 } },
    { "The Lamplighter", "R. Sample", { 0x50, 0x58, 0x5E } },
    { "Low Tide", "M. Placeholder", { 0xC9, 0xB3, 0xAE } },
    { "Field Notes", "J. Fixture", { 0x5C, 0x6B, 0x45 } },
    { "Eleven Winters", "T. Invented", { 0x8E, 0x55, 0x3C } },
    { "Slack Water", "Ada Example", { 0x45, 0x50, 0x6E } },
    { "The Supply Boat", "R. Sample", { 0x5E, 0x52, 0x6A } },
}
local grid_covers = {}
for i, g in ipairs(GRID) do grid_covers[i] = fixtureCover(g[1], g[2], g[3]) end

-- Home stand-in: status strip, the 4 x 3 cover grid on shelves, the footer.
local function homePage()
    screen.bb:fill(BB.COLOR_WHITE)
    local w, h = screen:getWidth(), screen:getHeight()
    screen.bb:paintRect(0, 116, w, 2, BB.COLOR_LIGHT_GRAY)
    TextWidget:new{ text = "100%     Wi-Fi     BT        9:41", face = Font:getFace("cfont", 18) }:paintTo(screen.bb, 40, 40)
    local cols, rows = 4, 3
    local top, bottom = 150, h - 140
    local cell_w, cell_h = math.floor(w / cols), math.floor((bottom - top) / rows)
    local cw, ch = math.floor(cell_w * 0.74), math.floor(cell_h * 0.78)
    for r = 0, rows - 1 do
        for c = 0, cols - 1 do
            local cover = grid_covers[r * cols + c + 1]
            local scaled = cover:scale(cw, ch)
            local x, y = c * cell_w + math.floor((cell_w - cw) / 2), top + r * cell_h + math.floor((cell_h - ch) / 2) - 10
            if screen.night_mode then screen.bb:invertblitFrom(scaled, x, y, 0, 0, cw, ch)
            else screen.bb:blitFrom(scaled, x, y, 0, 0, cw, ch) end
            scaled:free()
        end
        screen.bb:paintRect(30, top + (r + 1) * cell_h - 22, w - 60, 8, BB.Color8(0xD8))
    end
    screen.bb:paintRect(0, h - 117, w, 2, BB.COLOR_LIGHT_GRAY)
    TextWidget:new{ text = "1 / 6", face = Font:getFace("cfont", 18) }:paintTo(screen.bb, math.floor(w / 2) - 30, h - 80)
end

-- Fern patches that set the look: the theme, the popup frame, the card and the bar
-- (whose fill follows Home's progress palette, 2-fern-home-progress.lua).
dofile("/patches/KoboThemeLoad.lua")
for _, name in ipairs({ "2-kobo-theme", "2-fern-consistency-chrome", "2-book-opening-hourglass",
        "2-fern-dialogs-shared", "2-fern-home-progress", "2-fern-loading-bar" }) do
    local path = "/patches/" .. name .. ".lua"
    local present = io.open(path, "r")
    if present then present:close() end
    local loaded, result = present ~= nil, nil
    if present then loaded, result = pcall(dofile, path) end
    step((loaded and "patch loaded " or "patch failed ") .. name .. (loaded and "" or (": " .. tostring(result))))
end
local Card = package.loaded.fern_opening_card
local Bar = package.loaded.fern_loading_bar
local prefix = Card and "opening-card" or "opening-before"
step("rendering " .. prefix)

-- Book info, as the panel's cover cache gives it.
local LIB = "/mnt/onboard/Books/"
local BOOKS = {
    [LIB .. "Tidewater Lanterns - Ada Example.epub"] = { title = "Tidewater Lanterns", authors = "Ada Example",
        color = GRID[1][3] },
    [LIB .. "A Field Guide to the Quiet Rooms of an Invented Coastal Town.epub"] = {
        title = "A Field Guide to the Quiet Rooms of an Invented Coastal Town", authors = "J. Fixture",
        color = GRID[4][3] },
}
local BOOK = LIB .. "Tidewater Lanterns - Ada Example.epub"
local LONG = LIB .. "A Field Guide to the Quiet Rooms of an Invented Coastal Town.epub"
local UNINDEXED = LIB .. "The Life and Opinions of an Imaginary Gentleman, Volume One.epub"
local covers = {}
package.loaded.kobo_book_info = {
    cached = function(path) return covers[path] end,
    get = function(path)
        local b = BOOKS[path]
        if not b then return nil end
        covers[path] = { title = b.title, authors = b.authors, has_cover = true,
            cover_bb = fixtureCover(b.title, b.authors, b.color) }
        return covers[path]
    end,
}

local Theme = package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
local function setMode(m)
    G_reader_settings:saveSetting("kobo_theme_palette", m.palette or "sage")
    G_reader_settings:saveSetting("kobo_theme_night_hues", m.hues or false)
    KOBO_COLOR = not m.gray
    screen.night_mode = m.night or false
    G_reader_settings:saveSetting("night_mode", screen.night_mode)
    W, H = m.landscape and 1680 or 1264, m.landscape and 1264 or 1680
    if screen.bb:getWidth() ~= W then
        screen.bb:free()
        screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
    end
    if Theme and Theme.invalidate then Theme.invalidate() end
end
local function clearStack()
    local stack = UIManager._window_stack
    for i = #stack, 1, -1 do
        local w = stack[i] and stack[i].widget
        if w then pcall(UIManager.close, UIManager, w) end
    end
    UIManager._window_stack = {}
    if Bar and Bar.setDirectTarget then Bar.setDirectTarget(nil) end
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

local function measure(name, progress)
    local win = UIManager._window_stack[#UIManager._window_stack]
    local card = win and win.widget
    if not (card and card.box) then return end
    local b, s = card.box, card:slotRect()
    step(string.format("card %s x=%d y=%d w=%d h=%d slot=%d,%d %dx%d", name, b.x, b.y, b.w, b.h,
        s and s.x or -1, s and s.y or -1, s and s.w or -1, s and s.h or -1))
    if math.abs((W - b.w) - 2 * b.x) > 1 or math.abs((H - b.h) - 2 * b.y) > 1 then
        print("KOBO_BAD " .. name .. ": the card is not centred")
    end
    if b.w ~= 960 then print("KOBO_BAD " .. name .. ": width " .. b.w .. ", not 960") end
    local want = ({ ["two-lines"] = 348, ["not-indexed"] = 296 })[name:match("%-(two%-lines)$") or name:match("%-(not%-indexed)$") or ""] or 286
    if b.h ~= want then print("KOBO_BAD " .. name .. ": height " .. b.h .. ", not " .. want) end
    if progress and (#refreshed ~= 0 or card.content.part ~= progress) then
        print("KOBO_BAD " .. name .. ": saved progress changed or triggered an extra refresh")
    end
end

local results = {}
local function capture(name, mode, file, progress)
    clearStack()
    refreshed = {}
    setMode(mode)
    local good, why = xpcall(function()
        if screen.night_mode then screen.bb:setInverse(1) end
        homePage()
        local home = package.loaded.fern_home_progress
        if home then home.progressOf = function() return progress and { part = progress } end end
        ReaderUI:showReaderCoroutine(file)
        if progress then
            local Rolling = require("apps/reader/modules/readerrolling")
            -- Past stock's 2 s delay (a set, elapsed "not before" time).
            local rolling = setmetatable({ engine_progress_update_not_before = 1 }, { __index = Rolling })
            rolling:showEngineProgress(0.86)
        end
        screen.bb:setInverse(0)
        emit(name)
        measure(name, progress)
    end, function(e) return tostring(e) .. " | " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 600) end)
    screen.bb:setInverse(0)
    if good then results[#results + 1] = name else step("failed " .. name .. ": " .. tostring(why)) end
    clearStack()
end

capture(prefix .. "-day", {}, BOOK)
capture(prefix .. "-night", { night = true }, BOOK)
capture(prefix .. "-night-hues", { night = true, hues = true }, BOOK)
capture(prefix .. "-terracotta", { palette = "terracotta" }, BOOK)
capture(prefix .. "-gray", { gray = true }, BOOK)
capture(prefix .. "-not-indexed", {}, UNINDEXED)
capture(prefix .. "-two-lines", {}, LONG)
capture(prefix .. "-landscape", { landscape = true }, BOOK)
if Card and Bar and Bar.setDirectTarget then
    capture(prefix .. "-progress-day", {}, BOOK, 0.42)
    capture(prefix .. "-progress-night", { night = true }, BOOK, 0.42)
    capture(prefix .. "-progress-terracotta", { palette = "terracotta" }, BOOK, 0.30)
    capture(prefix .. "-progress-not-indexed", {}, UNINDEXED, 0.30)
end
step("rendered " .. #results .. " screens")
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
