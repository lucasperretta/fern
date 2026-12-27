-- KOBO_RENDER_SCRIPT=phase9/n.lua. Fern's navigation screens with an invented book.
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

-- Installs the navigation screens over stock's, and Fern's bars in the image viewer and the crop.
assert(dofile("/patches/2-fern-reading-lists.lua").navigation == Nav)
local Event = require("ui/event")
local ReaderToc = require("apps/reader/modules/readertoc")
local LONG = "The Keeper of the Ninth Marker Counts Every Boat That Never Came Back from the Northern Shore before the First Snow"
local function book(o)
    o = o or {}
    local ui = { page = 34, doc_props = { display_title = "The Quiet Sea" }, events = {} }
    ui.getCurrentPage = function() return ui.page end
    ui.handleEvent = function(_, e) if e.handler == "onGotoPage" then ui.page = e.args[1] end end
    ui.document = { is_pdf = false, isTocAlternativeToc = function() return false end, flows = {}, getPageCount = function() return 312 end, hasHiddenFlows = function() return false end,
        getCurrentPage = function() return ui.page end, getPageFlow = function() return 0 end,
        getPageMap = function()
            local list = {}
            for i = 1, 60 do list[i] = { label = tostring(i), page = i * 5 - 3, xpointer = "x" .. i } end
            return list
        end }
    ui.doc_settings = { has = function(_, k) return o.pin and k == "pinned_page" or false end, readSetting = function(_, k) return o[k] end,
        saveSetting = function(_, k, v) o[k] = v end, delSetting = function(_, k) o[k] = nil end }
    ui.link = { addCurrentLocationToStack = function() end, onGoBackLink = function() end }
    ui.view = { shouldInvertBiDiLayoutMirroring = function() return false end, dogear_visible = o.marked, footer = { setTocMarkers = function() end } }
    ui.pagemap = { wantsPageLabels = function() return false end, cleanPageLabel = function(_, s) return s end }
    ui.annotation = { annotations = { { page = 3 }, { page = 60 } } }
    ui.bookmark = { getBookmarkPageNumber = function(_, a) return a.page end, onPageUpdate = function() end, toggleBookmark = function() end }
    local no = function() return false end
    ui.handmade = { isHandmadeTocEnabled = no, isHandmadeTocEditEnabled = no, isHandmadeHiddenFlowsEnabled = no, isHandmadeHiddenFlowsEditEnabled = no }
    local toc = o.toc or {
        { "The Harbor", 1, 1 }, { "The Pier", 1, 2 }, { "A Folded Chart", 8, 2 }, { "The Ninth Marker", 24, 2 }, { o.long and LONG or "Rain at Noon", 41, 2 },
        { "The Crossing", 63, 1 }, { "The Ferryman’s Rope", 64, 2 }, { "Names in Brass", 97, 2 }, { "The Long Watch", 121, 2 },
        { "The Shore", 160, 1 }, { "Low Water", 161, 2 }, { "What the Gulls Kept", 188, 2 }, { "Lamps on the Hill", 230, 2 }, { "Afterword", 290, 1 } }
    local items, depth = {}, 0
    for i, v in ipairs(toc) do items[i] = { title = v[1], page = v[2], depth = v[3], index = i }; depth = math.max(depth, v[3]) end
    ui.toc = setmetatable({ ui = ui, toc = items, pageno = ui.page, toc_depth = depth }, { __index = ReaderToc })
    ui.toc.fillToc = function() end
    ui.toc.getTocTicksFlattened = function() local t = {} for i, v in ipairs(items) do t[i] = v.page end return t end
    ui.toc.getMaxDepth = function() return depth end
    ui.toc.isTocTooFine = no
    ui.toc.getPreviousChapter = function(_, p) local r for _i, v in ipairs(items) do if v.page < p then r = v.page end end return r end
    ui.toc.getNextChapter = function(_, p) for _i, v in ipairs(items) do if v.page > p then return v.page end end end
    local gone = { ui = ui, getPinnedPageNumber = function() return 97 end, onPinPage = function() end }
    ui.gotopage = gone
    gone.onShowGotoDialog = function() end
    ui.thumbnail = { ui = ui, tidyCache = function() end, cancelPageThumbnailRequests = function() end,
        getPageThumbnail = function(_, page, w, h, id, cb)
            local bb = BB.new(w, h, BB.TYPE_BBRGB32)
            bb:fill(BB.COLOR_WHITE)
            for y = 30, h - 40, 16 do bb:paintRect(24, y, w - 48 - (page * y) % 60, 5, BB.gray(0.6)) end
            cb({ bb = bb }, id, false)
        end }
    return ui
end
-- The bar the first move in Skim offers (2-fern-consistency-jump-undo.lua).
local function moved(v)
    v:activate("chapter-next")
    dofile("/patches/KoboUndo.lua").show{ button = "Back to p. 34", above = v.undoAbove(), undo = function() end }
end
each(function()
    Nav.chapters(book().toc); shoot("chapters")
    local v = Nav.chapters(book{ long = true }.toc)
    v:activate("1:The Harbor"); v:activate("6:The Crossing"); v:activate("10:The Shore"); shoot("chapters-long")
    Nav.chapters(book{ toc = {} }.toc); shoot("chapters-none")
    v = Nav.chapters(book().toc); v:activate("search"); shoot("chapters-search")
    v = Nav.chapters(book().toc); v:activate("search"); v:setText("chapters", "watch"); v:activate("find"); shoot("chapters-found")
    v = Nav.chapters(book().toc); v:activate("search"); v:setText("chapters", "zebra"); v:activate("find"); shoot("chapters-nothing")
    Nav.goTo(book().gotopage); shoot("goto")
    v = Nav.goTo(book{ pin = true }.gotopage); v:activate("key:9"); v:activate("key:7"); shoot("goto-typed")
    v = Nav.goTo(book{ pin = true }.gotopage); for _i = 1, 3 do v:activate("key:9") end; shoot("goto-range")
    v = Nav.goTo(book().gotopage); v:activate("segment:true"); v:activate("key:4"); v:activate("key:2"); shoot("goto-percent")
    Nav.skim(book().gotopage); shoot("skim")
    v = Nav.skim(book{ long = true, marked = true }.gotopage, 50); shoot("skim-marked")
    moved(Nav.skim(book().gotopage)); shoot("skim-back")
    G_reader_settings:saveSetting("skim_dialog_position", "bottom")
    Nav.skim(book().gotopage); shoot("skim-bar")
    moved(Nav.skim(book().gotopage)); shoot("skim-bar-back")
    G_reader_settings:delSetting("skim_dialog_position")
    local ui = book()
    Nav.pageNumbers{ ui = ui, cleanPageLabel = function(_, s) return s end }; shoot("page-numbers")
    ui = book(); Nav.bookMap(ui.thumbnail); shoot("map")
    ui = book{ long = true }; Nav.bookMap(ui.thumbnail); shoot("map-long")
    ui = book{ book_map_flat = true }; Nav.bookMap(ui.thumbnail); shoot("map-flat")
    G_reader_settings:saveSetting("book_map_ten_pages_markers", 1)
    ui = book{ book_map_flat = true }; Nav.bookMap(ui.thumbnail); shoot("map-flat-numbers")
    G_reader_settings:delSetting("book_map_ten_pages_markers")
    ui = book(); v = Nav.bookMap(ui.thumbnail); v:activate("menu"); shoot("map-menu")
    ui = book(); v = Nav.bookMap(ui.thumbnail); v:activate("menu"); UIManager:getTopmostVisibleWidget():activate("Available gestures"); shoot("map-gestures")
    ui = book(); v = Nav.bookMap(ui.thumbnail); v:activate("menu"); UIManager:getTopmostVisibleWidget():activate("About book map"); shoot("map-about")
    ui = book(); Nav.pageBrowser(ui.thumbnail); shoot("browser")
    ui = book(); v = Nav.pageBrowser(ui.thumbnail); v:activate("menu"); shoot("browser-menu")
    -- One page whose thumbnail could not be drawn.
    ui = book()
    local draw = ui.thumbnail.getPageThumbnail
    ui.thumbnail.getPageThumbnail = function(t, page, ...) if page == 32 then return true end return draw(t, page, ...) end
    Nav.pageBrowser(ui.thumbnail); shoot("browser-empty")
    ui = book{ page_browser_thumbnails_pagenums = 1, page_browser_toc_depth = 1 }; Nav.pageBrowser(ui.thumbnail); shoot("browser-first")
    -- Stock's image viewer and crop with Fern's bars.
    local ImageViewer = require("ui/widget/imageviewer")
    local function picture(w, h)
        local bb = BB.new(w, h, BB.TYPE_BBRGB32)
        bb:fill(BB.gray(0.15))
        for i = 0, 7 do bb:paintRect(40 + i * 50, 40 + i * 30, w - 80 - i * 100, 14, BB.gray(0.7)) end
        return bb
    end
    local function image(more)
        local o = { image = picture(900, 600), fullscreen = true }
        for key, value in pairs(more) do o[key] = value end
        local viewer = ImageViewer:new(o)
        UIManager:show(viewer)
        return viewer
    end
    image{ title_text = "A folded chart" }; shoot("image")
    image{ title_text = "", caption = LONG:rep(40) }; shoot("image-scroll")
    image{ with_title_bar = false, buttons_visible = true }; shoot("image-buttons")
    image{ title_text = LONG, caption = LONG:rep(3), buttons_visible = true }; shoot("image-caption")
    image{ fullscreen = false, with_title_bar = false, buttons_visible = true, image = picture(W, H) }; shoot("image-window")
    v = image{ image = { picture(300, 300), picture(300, 300), picture(300, 300), image_disposable = true }, with_title_bar = false, buttons_visible = true }
    v:onShowNextImage(); shoot("image-pages")
    local view = { zoom_mode = "page", dimen = Geom:new{ x = 0, y = 0, w = W, h = H }, state = { page = 4, zoom = 1, offset = { x = 90, y = 70 } }, recalculate = function() end }
    local crop = require("apps/reader/modules/readercropping"):new{ view = view, document = { configurable = { text_wrap = 0 }, bbox = {},
        getPageBBox = function() return { x0 = 60, y0 = 60, x1 = W - 260, y1 = H - 420 } end } }
    crop.ui = { handleEvent = function(_, e) if e.handler == "onSetDimensions" then view.dimen = e.args[1] end end }
    crop:onPageCrop("manual"); shoot("crop")
    Nav.number{ title = "Zoom factor", value = 1.2, min = 0.1, max = 10, step = 0.1, default = 1, format = function(n) return ("%.1f"):format(n) end, set = function() end }; shoot("number")
    Nav.number{ title = "Autoturn time", text = "Turns the page by itself.", always = true, set = function() end, extra = { { label = "Disable", run = function() end } }, fields = {
        { label = "Minutes", value = 0, min = 0, max = 1440, default = 0 }, { label = "Seconds", value = 45, min = 0, max = 59, default = 30 } } }; shoot("autoturn")
    Nav.write{ title = "Chapter title", subtitle = "On page 34.", hint = "Chapter title", ok = "Add", set = function() end }; shoot("chapter-title")
    Nav.write{ title = "Chapter title", subtitle = "On page 34.", text = "The Pier", ok = "Save", set = function() end,
        extra = { { label = "Use selected text", run = function() end }, { label = "Remove", icon = "trash", run = function() end } } }; shoot("chapter-edit")
    local W_ = package.loaded.fern_window
    for id, name in pairs({ ["Clear location history?"] = "clear-locations", ["Exit KOReader?"] = "exit",
        ["Are you sure you want to clear your custom table of contents?"] = "clear-contents",
        ["Use publisher page numbers?\nThe document will be reloaded."] = "use-numbers" }) do
        assert(Nav.fromQuestion{ text = id, ok_callback = function() end }, id); shoot(name)
    end
    for text, entry in pairs(Nav.help) do
        assert(Nav.fromNotice{ text = text }); shoot(entry[1] == "Custom contents" and "help-contents" or "help-hidden")
    end
    assert(Nav.fromNotice{ text = "Zoom set to:\n\n    mode: page\n    number of columns: 2.00\n    number of rows: 1.00\n    horizontal overlap: 0 %\n    vertical overlap: 0 %\n    zoom factor: 1.50" }); shoot("zoom-set")
end)
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR "..tostring(err)))
