-- run-host:
-- covers: patches/2-sleep-screen-plain.lua patches/2-sleep-screen-crop.lua patches/2-sleep-screen-chapter.lua
-- covers: patches/FernSleepCovers.lua
-- tier: everyday
-- The Sleep screen without a picture (2-sleep-screen-plain.lua): every way KOReader has to fall back to its logo,
-- and every picture that can't be read, is black in each corner and all over, in Light and Night mode, upright and
-- turned, with the chosen message on it. A cover, a picture and the chapter page stay what they are without the patch.
-- Stock's own selection, Sleep screen window and picture widget run here, with all of Fern's Sleep screen patches.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ settings = { screensaver_type = "cover", screensaver_show_message = false, legacy_image_scaling = true } }
T.use("widgets")
T.module("ui/network/networklistener", {})
T.module("ffi/zstd", {})
local BB, prefs, Device = require("ffi/blitbuffer"), k.settings, require("device")
k.ui.manager.event_hook = require("ui/hook_container"):new()
function k.ui.manager:setIgnoreTouchInput() end
local W, H = 1264, 1680
local turned, night = 0, false
local Screen = k.screen
function Screen.getWidth() return turned % 2 == 1 and H or W end
function Screen.getHeight() return turned % 2 == 1 and W or H end
function Screen.getRotationMode() return turned end
function Screen:setRotationMode(mode) turned = mode end
Screen.DEVICE_ROTATED_UPRIGHT = 0
Screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
function Screen.clear() end
function Screen.refreshFull() end
function Device.hasEinkScreen() return true end

-- The files on the Kobo. Every picture that is opened is noted, and broken.png can't be read.
local lfs = require("libs/libkoreader-lfs")
local files = { ["a.epub"] = true, ["good.png"] = true, ["broken.png"] = true, ["resources/koreader.png"] = true }
local folders = { good = { "good.png" }, broken = { "broken.png" }, empty = {} }
lfs.attributes = function(path, field)
    local mode = files[path] or files[path:match("[^/]+$")]
    if field then return mode and "file" end
    return mode and { mode = "file" } or nil
end
lfs.dir = function(path)
    local list, i = folders[path] or error("cannot open " .. path), 0
    return function() i = i + 1; return list[i] end
end
T.module("document/documentregistry", {
    isImageFile = function(_, file) return file:match("%.png$") ~= nil end,
    getProvider = function() return { provider = "crengine" } end, hasProvider = function() return true end,
})
T.module("docsettings", { findCustomCoverFile = function() end })
T.module("version", { getCurrentRevision = function() return "v" end })
package.loaded["ui/renderimage"] = nil
local RenderImage = require("ui/renderimage")
local opened = {}
local function white(w, h)
    local bb = BB.new(w, h, BB.TYPE_BB8)
    bb:fill(BB.COLOR_WHITE)
    return bb
end
function RenderImage:renderImageFile(file)
    opened[#opened + 1] = file
    if not file:find("broken", 1, true) then return white(600, 600) end
end
package.loaded["ui/widget/imagewidget"] = nil

local LuaSettings = require("luasettings")
local book, cover = LuaSettings:wrap({}), nil
T.module("ui/widget/booklist", {
    hasBookBeenOpened = function(path) return path == "a.epub" end, getDocSettings = function() return book end,
})
local info = { getCoverImage = function() return cover end, expandString = function(_, text) return text end }
local reader = {
    bookinfo = info, doc_settings = book, document = { file = "a.epub", configurable = {}, getPageCount = function() return 9 end },
    toc = { toc = {} }, view = { highlight = {} }, getCurrentPage = function() return 3 end,
}
local Reader = T.module("apps/reader/readerui", {})
T.module("apps/filemanager/filemanager", { instance = { bookinfo = info } })
local SleepScreen = require("ui/screensaver")
require("logger").warn = function() end -- a picture that can't be read is told in the log, as before
T.patch("2-sleep-screen-chapter")
T.patch("2-sleep-screen-crop")
local ImageWidget = require("ui/widget/imagewidget")
local before = { setup = SleepScreen.setup, show = SleepScreen.show, checkerboard = RenderImage.renderCheckerboard,
    load = ImageWidget._loadfile }
T.patch("2-sleep-screen-plain")
local after = { setup = SleepScreen.setup, show = SleepScreen.show, checkerboard = RenderImage.renderCheckerboard,
    load = ImageWidget._loadfile }
local function patched(on)
    local set = on and after or before
    SleepScreen.setup, SleepScreen.show, RenderImage.renderCheckerboard = set.setup, set.show, set.checkerboard
    ImageWidget._loadfile = set.load
end

-- A window on the panel, as the reader sees it (Night mode shows it inverted).
local function paint(window)
    local frame = BB.new(Screen.getWidth(), Screen.getHeight(), BB.TYPE_BBRGB32) -- as the Kobo's own
    frame:fill(BB.COLOR_WHITE)
    window:paintTo(frame, 0, 0)
    if night then frame:invertRect(0, 0, frame:getWidth(), frame:getHeight()) end
    return frame
end
-- The Kobo goes to sleep: the picture on the panel.
local function sleep(case)
    SleepScreen:cleanup()
    Device.screen_saver_mode, SleepScreen.screensaver_widget = false, nil
    for _, name in ipairs{ "screensaver_type", "screensaver_dir", "screensaver_document_cover", "fern_sleep_chapter_page",
            "screensaver_hide_cover_in_filemanager", "screensaver_exclude_finished_books", "screensaver_show_message",
            "screensaver_message_container", "screensaver_stretch_images", "screensaver_img_background",
            "screensaver_rotate_auto_for_best_fit" } do
        prefs[name] = nil
    end
    prefs.screensaver_type, prefs.lastfile, prefs.screensaver_show_message = "cover", "a.epub", false
    for name, value in pairs(case.set or {}) do prefs[name] = value end
    if case.nothing_read then prefs.lastfile = nil end
    book.data = case.book or {}
    cover = case.cover and case.cover()
    reader.statistics = nil
    Reader.instance = not case.home and reader or nil
    opened = {}
    turned, Screen.night_mode = case.turned or 0, night
    SleepScreen:setup(case.event, case.event and "Powered off")
    SleepScreen:show()
    local window = SleepScreen.screensaver_widget
    if not window then return nil end
    return paint(window)
end
local function level(bb, x, y) return bb:getPixel(x, y):getColor8().a end
-- How many of the points looked at are not black: the whole outline, and a grid inside it.
local function lit(frame)
    local w, h, count = frame:getWidth(), frame:getHeight(), 0
    for y = 0, h - 1 do
        local edge = y == 0 or y == h - 1
        for x = 0, w - 1, edge and 1 or (y % 7 == 0 and 7 or w - 1) do
            if level(frame, x, y) ~= 0 then count = count + 1 end
        end
    end
    return count
end

-- ── Nothing to show ─────────────────────────────────────────────────────
local function set(type_, more)
    local all = { screensaver_type = type_ }
    for name, value in pairs(more or {}) do all[name] = value end
    return all
end
local kept_off = { exclude_screensaver = true }
local nothing = {
    ["a book without a cover, or with one that can't be read"] = {},
    ["Home, the last book without a cover"] = { home = true },
    ["no last book"] = { home = true, nothing_read = true },
    ["the last book's file is gone"] = { home = true, set = { lastfile = "gone.epub" } },
    ["a book kept off the Sleep screen"] = { book = kept_off },
    ["a finished book, ignored"] = { set = { screensaver_exclude_finished_books = true }, book = { summary = { status = "complete" } } },
    ["Home, ignored"] = { home = true, set = { screensaver_hide_cover_in_filemanager = true } },
    ["custom picture: none chosen"] = { set = set("document_cover") },
    ["custom picture: the file is gone"] = { set = set("document_cover", { screensaver_document_cover = "gone.png" }) },
    ["custom picture: a book without a cover"] = { set = set("document_cover", { screensaver_document_cover = "a.epub" }) },
    ["custom picture: it can't be read"] = { broken = true, set = set("document_cover", { screensaver_document_cover = "broken.png" }) },
    ["the last file is a picture that can't be read"] = { broken = true, home = true, set = { lastfile = "broken.png" } },
    ["picture folder: none chosen"] = { set = set("random_image") },
    ["picture folder: gone"] = { set = set("random_image", { screensaver_dir = "gone" }) },
    ["picture folder: empty"] = { set = set("random_image", { screensaver_dir = "empty" }) },
    ["picture folder: its picture can't be read"] = { broken = true, set = set("random_image", { screensaver_dir = "broken" }) },
    ["Book status, on Home"] = { home = true, set = set("bookstatus") },
    ["Reading progress, statistics off"] = { set = set("readingprogress") },
    ["Leave screen as-is, a book kept off"] = { set = set("disable"), book = kept_off },
    ["power off"] = { event = "poweroff" },
    ["restart"] = { event = "reboot" },
    ["chapter page: on Home"] = { home = true, set = { fern_sleep_chapter_page = true } },
    ["chapter page: a book kept off"] = { set = { fern_sleep_chapter_page = true }, book = kept_off },
    ["chapter page: power off"] = { event = "poweroff", set = { fern_sleep_chapter_page = true } },
    ["AI sides"] = { set = { fern_sleep_cover_fill = "ai" } },
}
local function asleep(case, name)
    local frame = sleep(case)
    check(frame ~= nil, name .. ": a Sleep screen shows")
    return assert(frame, name)
end
for name, case in pairs(nothing) do
    for _, mode in ipairs{ "Light", "Night" } do
        for _, held in ipairs{ 0, 1, 2, 3 } do
            night, case.turned = mode == "Night", held
            local where = ("%s (%s mode, held %d)"):format(name, mode, held)
            local frame = asleep(case, where)
            -- Power off and restart put their own message on it.
            if case.event then
                check(level(frame, 0, 0) == 0 and level(frame, frame:getWidth() - 1, frame:getHeight() - 1) == 0, where .. ": black corners")
            else
                eq(lit(frame), 0, where .. ": black all over")
            end
            for _, file in ipairs(opened) do check(not file:find("koreader", 1, true), where .. ": the logo is not even opened") end
        end
        case.turned = nil
    end
end

-- Every choice of KOReader's that changes how a picture lies on the screen.
night = false
for _, mode in ipairs{ false, true } do
    night = mode
    for _, name in ipairs{ "no last book", "picture folder: its picture can't be read" } do
        for _, choice in ipairs{ { screensaver_stretch_images = false }, { screensaver_stretch_images = true },
                { screensaver_img_background = "white" }, { screensaver_img_background = "none" },
                { screensaver_rotate_auto_for_best_fit = true } } do
            local case, all = nothing[name], {}
            for key, value in pairs(case.set or {}) do all[key] = value end
            for key, value in pairs(choice) do all[key] = value end
            local frame = asleep({ home = case.home, nothing_read = case.nothing_read, set = all, turned = 1 }, name)
            eq(lit(frame), 0, ("%s, %s = %s: black all over"):format(name, next(choice), tostring(select(2, next(choice)))))
        end
    end
end

-- ── The message ─────────────────────────────────────────────────────────
for _, mode in ipairs{ false, true } do
    night = mode
    -- The box. The banner's white ground is stock's text widget, which the widget stand-ins leave out: see the render.
    local frame = asleep({ set = { screensaver_show_message = true, screensaver_message = "Good night",
        screensaver_message_container = "box" } }, "a message")
    local light, w, h = 0, frame:getWidth(), frame:getHeight()
    for y = 0, h - 1, 3 do
        for x = 0, w - 1, 3 do if level(frame, x, y) > 200 then light = light + 1 end end
    end
    local where = "a message" .. (night and ", Night mode" or ", Light mode")
    check(light > 200 and light < w * h / 9 / 4, where .. ": it stands out from the black")
    for _, at in ipairs{ { 0, 0 }, { w - 1, 0 }, { 0, h - 1 }, { w - 1, h - 1 } } do
        eq(level(frame, at[1], at[2]), 0, where .. ": black around it")
    end
end

-- ── What stays ──────────────────────────────────────────────────────────
local function gradient()
    local bb = BB.new(W, H, BB.TYPE_BB8)
    for y = 0, H - 1, 40 do bb:paintRect(0, y, W, 40, BB.Color8(40 + math.floor(y / 10))) end
    return bb
end
local function pixels(frame) return require("ffi").string(frame.data, frame.stride * frame.h) end
local kept = {
    ["a cover"] = { cover = gradient },
    ["a cover, at power off"] = { cover = gradient, event = "poweroff" },
    ["a custom picture"] = { set = set("document_cover", { screensaver_document_cover = "good.png" }) },
    ["a picture folder"] = { set = set("random_image", { screensaver_dir = "good" }) },
    ["a cover held sideways"] = { cover = gradient, turned = 1 },
}
for _, mode in ipairs{ false, true } do
    night = mode
    for name, case in pairs(kept) do
        patched(false); local stock = pixels(asleep(case, name))
        patched(true); local fern = pixels(asleep(case, name))
        check(stock == fern, name .. ": the same picture as without the patch")
    end
end
night = false
eq(sleep{ set = set("disable") }, nil, "Leave screen as-is stays as it is")
eq(sleep{ set = { fern_sleep_chapter_page = true } }, nil, "a chapter page that is not ready leaves the current page")
-- The Sleep screen cover page looks for the cover through a table of its own, and is still told there is none.
cover = nil
prefs.screensaver_type, prefs.lastfile = "cover", "a.epub"
local source, why = package.loaded.fern_sleep_crop.source()
eq(tostring(source) .. " " .. tostring(why), "nil none", "the preview still says that there is no cover")

-- ── Nothing extra ───────────────────────────────────────────────────────
local made, new = 0, BB.new
BB.new = function(...) made = made + 1; return new(...) end
local function setup(case)
    SleepScreen:cleanup()
    prefs.screensaver_type, prefs.lastfile, prefs.fern_sleep_chapter_page = "cover", "a.epub", nil
    source, cover, made = nil, case, 0
    SleepScreen:setup()
    return made
end
local size = new(W, H, BB.TYPE_BB8)
patched(false); local without = setup(size)
patched(true)
eq(setup(size), without, "with a cover the patch makes no bitmap")
eq(setup(nil), 1, "without one it makes the black one")
eq(SleepScreen.image:getWidth() .. "x" .. SleepScreen.image:getHeight(), W .. "x" .. H, "at the exact size of the screen")
BB.new = new

-- ── Power off while it sleeps ───────────────────────────────────────────
-- KOReader sets up a second Sleep screen with no wake between. Each window has a picture of its own, frees it once,
-- and paints nothing that is freed; a picture chosen for power off shows. MuPDF, which would scale, isn't here.
ImageWidget.use_legacy_image_scaling = false
local function alive(bb) return bb:getAllocated() == 1 end
local function close(window)
    window[1]:handleEvent(require("ui/event"):new("CloseWidget"))
end
for name, case in pairs{
    ["no last book"] = { home = true, nothing_read = true },
    ["the last book's file is gone"] = { home = true, set = { lastfile = "gone.epub" } },
    ["a book kept off the Sleep screen"] = { book = kept_off },
    ["picture folder: gone"] = { set = set("random_image", { screensaver_dir = "gone" }) },
    ["picture folder: empty"] = { set = set("random_image", { screensaver_dir = "empty" }) },
} do
    for _, event in ipairs{ "poweroff", "reboot" } do
        for _, fit in ipairs{ true, false } do
            local where = ("%s, then %s%s"):format(name, event, fit and ", Rotate cover for best fit" or "")
            local all = { screensaver_rotate_auto_for_best_fit = fit }
            for key, value in pairs(case.set or {}) do all[key] = value end
            local bitmaps, create = {}, BB.new
            BB.new = function(w, h, kind, ...)
                local bb = create(w, h, kind, ...)
                if kind == BB.TYPE_BB8 then bitmaps[#bitmaps + 1] = bb end
                return bb
            end
            sleep{ home = case.home, nothing_read = case.nothing_read, book = case.book, set = all, turned = 3 }
            local first, black = SleepScreen.screensaver_widget, SleepScreen.image
            eq(alive(black), not fit, where .. ": the first picture is let go once it is turned, else kept")
            SleepScreen:setup(event, "Powered off")
            local second = SleepScreen.image
            check(second ~= black and alive(second), where .. ": the second Sleep screen has a picture of its own")
            if second ~= black then
                SleepScreen:show()
                local window = SleepScreen.screensaver_widget
                eq(level(paint(window), 0, 0), 0, where .. ": it is black")
                eq(alive(black), not fit, where .. ": the first picture is as it was")
                close(first)
                check(not alive(black) and alive(second), where .. ": closing the first window frees its picture alone")
                close(window)
                for i, bb in ipairs(bitmaps) do check(not alive(bb), where .. ": picture " .. i .. " is freed in the end") end
            end
            BB.new = create
        end
    end
end
local two = asleep({ home = true, nothing_read = true }, "asleep")
eq(lit(two), 0, "asleep: black")
prefs.poweroff_screensaver_type, prefs.poweroff_screensaver_dir = "random_image", "good"
SleepScreen:setup("poweroff", "Powered off")
eq(tostring(SleepScreen.image) .. " " .. tostring(SleepScreen.image_file), "nil good/good.png", "a picture chosen for power off is not hidden")
prefs.poweroff_screensaver_type, prefs.poweroff_screensaver_dir = nil, nil
ImageWidget.use_legacy_image_scaling = true

-- ── Pictures that are not the Sleep screen's ────────────────────────────
-- One that can't be read keeps KOReader's checkerboard, also while the Sleep screen shows its own broken picture, and
-- KOReader's picture cache keeps no black. The Sleep screen's own has the size that is asked for.
local function broken(cached, file)
    local image = ImageWidget:new{ file = file or "broken.png", width = 80, height = 80, file_do_cache = cached }
    image:_render()
    return image._bb
end
local function checkered(bb) return bb:getWidth() == 80 and bb:getHeight() == 80 and level(bb, 0, 0) ~= level(bb, 5, 0) end
local own_broken = nothing["picture folder: its picture can't be read"]
for _, fit in ipairs{ false, true } do
    local all = { screensaver_rotate_auto_for_best_fit = fit }
    for key, value in pairs(own_broken.set) do all[key] = value end
    eq(lit(asleep({ set = all }, "its own broken picture")), 0, "the Sleep screen's own broken picture is black")
    check(checkered(broken(true)), "a broken cover on Home is a checkerboard while the Sleep screen shows")
    check(checkered(RenderImage:renderCheckerboard(80, 80, BB.TYPE_BB8)), "and so is any other checkerboard")
    check(checkered(broken(true, SleepScreen.image_file)), "and so is the same file, loaded elsewhere with KOReader's picture cache")
end
-- With Rotate cover for best fit, show() reads the picture itself. Nothing else is loaded between that and the look here.
SleepScreen:show()
check(checkered(RenderImage:renderCheckerboard(80, 80, BB.TYPE_BB8)), "a checkerboard right after the Sleep screen's own picture is read")
local read = RenderImage.renderImageFile
function RenderImage:renderImageFile() error("no picture", 0) end
local shown, why_not = pcall(SleepScreen.show, SleepScreen)
RenderImage.renderImageFile = read
check(not shown and why_not == "no picture", "a read that fails is told")
check(checkered(RenderImage:renderCheckerboard(80, 80, BB.TYPE_BB8)), "and a checkerboard after it")
local mine = ImageWidget:new{ file = SleepScreen.image_file, width = 80, height = 60, file_do_cache = false }
mine:_loadfile()
eq(mine._bb:getWidth() .. "x" .. mine._bb:getHeight() .. " " .. level(mine._bb, 5, 0), "80x60 0", "its own is black in the size asked for")
local own_file = SleepScreen.image_file
SleepScreen:cleanup()
check(checkered(broken(true)) and checkered(broken(true, own_file)), "the cache holds the checkerboard after the wake")
check(checkered(broken(false)), "the checkerboard stays outside the Sleep screen")

T.finish()
