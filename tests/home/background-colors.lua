-- run-host:
-- covers: patches/2-clean-library-grid.lua patches/FernHomeColors.lua patches/FernHills.lua
-- covers: assets/home-backgrounds/c1-4.jpg assets/home-backgrounds/catalog.lua assets/home-backgrounds/shelf-mono-ledge.png patches/FernCurrentBook.lua patches/FernHardcover.lua patches/FernRoundedCorners.lua patches/KoboTheme.lua patches/storyteller-home/*.lua
-- covers: patches/FernHomeSearchRefresh.lua
-- tier: everyday
-- Replay Home through stock UIManager and the MTK driver, replacing the ioctl.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local ffi = require("ffi")
local bit = require("bit")

local function exercise(enable_colors)
    local k = T.koreader{ ui = "stock", settings = {
        show_parent_folder = false, library_show_current_book = false,
        library_show_shelves = true, library_home_background = "c1-4",
    } }
    local screen, settings = k.screen, k.settings
    local BB = require("ffi/blitbuffer")
    local home = T.use("grid")
    for _, name in ipairs({ "socket", "socket.http", "ssl.https" }) do T.module(name, {}) end
    T.module("ui/network/manager", { isWifiOn = function() return false end, isConnected = function() return false end })
    local trace, submitted = {}, {}
    require("ffi/mxcfb_kobo_h")
    local C = ffi.C
    local mock = setmetatable({
        ioctl = function(_, request, data)
            T.eq(request, C.HWTCON_SEND_UPDATE, "only screen updates reach the fake ioctl")
            local r = data.update_region
            submitted[#submitted + 1] = {
                r.left, r.top, r.width, r.height, data.waveform_mode,
                data.update_mode, data.flags, data.dither_mode,
            }
            return 0
        end,
    }, { __index = C })
    local driver = assert(loadfile(T.stock() .. "/ffi/framebuffer_mxcfb.lua"))
    setfenv(driver, setmetatable({ require = function(name)
        if name == "ffi" then return setmetatable({ C = mock }, { __index = ffi }) end
        return require(name)
    end }, { __index = _G }))
    local mtk = driver()
    for _, name in ipairs{ "_get_next_marker", "_isUIWaveFormMode", "_isFlashUIWaveFormMode",
        "_isREAGLWaveFormMode", "_isNightREAGL", "_isKaleidoWaveFormMode", "_isPartialWaveFormMode",
        "_isNotFastWaveFormMode", "_isFullWaveFormMode", "_isFullScreen", "refreshFullImp",
        "refreshPartialImp", "refreshUIImp", "refreshFlashUIImp", "refreshFlashPartialImp",
        "refreshFastImp", "refreshA2Imp" } do
        screen[name] = mtk[name]
    end
    screen.mech_refresh = assert(T.upvalue(mtk.init, "refresh_kobo_mtk"))
    screen.update_data, screen.marker, screen.fd = ffi.new("struct hwtcon_update_data"), 0, -1
    screen.mech_poweron = false
    screen.mech_wait_update_complete = function() return 0 end
    screen.mech_wait_update_submission = function() return 0 end
    screen.wait_for_submission_after = true
    -- This driver fixture records full updates to isolate the artwork change.
    screen.getMxcWaitForBypass = function() return true end
    screen.refresh_pixel_size, screen.alignment_constraint, screen.dither_alignment_constraint = 1, 16, 16
    screen.waveform_full, screen.waveform_ui, screen.waveform_flashui = C.HWTCON_WAVEFORM_MODE_GC16,
        C.HWTCON_WAVEFORM_MODE_AUTO, C.HWTCON_WAVEFORM_MODE_AUTO
    screen.waveform_color, screen.waveform_color_reagl = C.HWTCON_WAVEFORM_MODE_GCC16, C.HWTCON_WAVEFORM_MODE_GLRC16
    screen.waveform_partial, screen.waveform_reagl = C.HWTCON_WAVEFORM_MODE_GLR16, C.HWTCON_WAVEFORM_MODE_GLR16
    screen.waveform_night, screen.waveform_flashnight = C.HWTCON_WAVEFORM_MODE_GLKW16, C.HWTCON_WAVEFORM_MODE_GCK16
    screen.CFA_PROCESSING_FLAG = C.HWTCON_FLAG_CFA_EINK_G2
    local cover_art = BB.ColorRGB32(247, 240, 230, 255)
    local images = require("ui/renderimage")
    local scale = images.scaleBlitBuffer
    function images:scaleBlitBuffer(image, w, h, free)
        local result = scale(self, image, w, h, free)
        result:paintRectRGB32(0, 0, w, h, cover_art)
        return result
    end
    if not enable_colors then k.device.model = "Kobo_other" end
    -- The last page has one cover and one placeholder.
    home.addBooks(38)
    home.covers["/library/book38.epub"] = false
    home.link("patches")
    local input, manager = k.device.input, k.ui.manager
    local Event, Key = require("ui/event"), require("device/key")
    function input.waitEvent(_, batch) return batch end
    home.start()
    local chooser = home.show()
    home.paint()

    local function sampled()
        local layer = assert(chooser._library_background)
        return layer.image:getPixel(0, 0):getColorRGB32()
    end
    local function checkColors(active)
        local color = sampled()
        if active then
            T.check(color.r % 17 == 0 and color.g % 17 == 0 and color.b % 17 == 0, "background uses only candidate values")
            local cache = chooser._library_background.color_ledges
            T.check(cache and next(cache), "Home ledges were cached after compositing")
            for _, ledge in pairs(cache or {}) do
                local p = ledge.image:getPixel(ledge.w / 2, 4):getColorRGB32()
                T.check(p.r % 17 == 0 and p.g % 17 == 0 and p.b % 17 == 0, "ledge tops use only candidate values")
            end
        else
            T.eq(color.r, 247, "stock artwork is preserved")
            T.eq(chooser._library_background.color_ledges, nil, "stock colors have no ledge cache")
        end
    end
    local function frame(name, action, cover, expected)
        submitted = {}
        action()
        home.paint()
        T.eq(#submitted, 1, name .. " sends one screen update")
        local update = assert(submitted[1], name)
        if expected then
            T.eq(update[5], expected, name .. " waveform")
        elseif cover then
            T.eq(update[5], C.HWTCON_WAVEFORM_MODE_GCC16, name .. " color waveform")
        else
            T.eq(update[5], C.HWTCON_WAVEFORM_MODE_GC16, name .. " waveform for an empty page")
        end
        T.eq(update[1], 0, name .. " left")
        T.eq(update[2], 0, name .. " top")
        T.eq(update[3], 1264, name .. " native width")
        T.eq(update[4], 1680, name .. " native height")
        T.eq(update[6], C.UPDATE_MODE_FULL, name .. " full update")
        T.eq(bit.band(update[7], C.HWTCON_FLAG_USE_DITHERING) ~= 0, cover, name .. " hardware dithering")
        T.eq(update[8], cover and C.HWTCON_FLAG_USE_DITHERING_Y8_Y4_S or 0, name .. " dither mode")
        trace[#trace + 1] = table.concat(update, ",")
    end

    checkColors(enable_colors)
    local layer = chooser._library_background
    local first_ledge = enable_colors and layer.color_ledges[1]
    frame("forward", function() chooser:onNextPage() end, true)
    frame("back", function() chooser:onPrevPage() end, true)
    T.eq(chooser._library_background, layer, "ordinary turns reuse the background")
    if enable_colors then T.eq(layer.color_ledges[1], first_ledge, "ordinary turns reuse the composited ledge") end

    local function press() return Event:new("KeyPress", Key:new("RPgFwd", {})) end
    frame("two turns read together", function()
        for _, event in ipairs(input:waitEvent({ press(), press() })) do manager:handleInputEvent(event) end
    end, true)
    T.eq(chooser.page, 3, "both presses counted")
    frame("short page", function() chooser:onNextPage() end, true)
    T.eq(#home.tiles(), 2, "last page has two items")
    home.covers["/library/book37.epub"] = false
    frame("first paint with only Hills covers", function() chooser:updateItems() end, true)
    T.eq(chooser._has_cover_images, true, "both items have Hills covers")
    frame("settled page with only Hills covers", function() chooser:updateItems() end, true)
    frame("back to covers", function() chooser:onPrevPage() end, true)

    if enable_colors then
        settings.library_show_current_book, settings.lastfile = true, "/library/book01.epub"
        chooser:onFirstPage()
        home.paint()
        T.check(chooser._fern_current_entry, "Show current book puts the card above the two lower ledges")
        local ledges = chooser._library_background.color_ledges
        local card_second, card_third = ledges[-2], ledges[-3]
        T.check(card_second and card_third, "the card layout has two prepared ledges")
        chooser:onNextPage()
        home.paint()
        local grid_second, grid_third = ledges[2], ledges[3]
        chooser:onPrevPage()
        home.paint()
        T.eq(ledges[-2], card_second, "returning to the card reuses its second ledge")
        T.eq(ledges[-3], card_third, "returning to the card reuses its third ledge")
        chooser:onNextPage()
        home.paint()
        T.eq(ledges[2], grid_second, "returning to the grid reuses its second ledge")
        T.eq(ledges[3], grid_third, "returning to the grid reuses its third ledge")
        settings.library_show_current_book = false
        chooser.page = 3
        chooser:updateItems()
        home.paint()
    end

    settings.color_rendering = false
    frame("grayscale", function() chooser:updateItems() end, true, C.HWTCON_WAVEFORM_MODE_GC16)
    checkColors(false)
    settings.color_rendering = true
    screen.night_mode = true
    frame("Night mode", function() chooser:updateItems() end, true, C.HWTCON_WAVEFORM_MODE_GCC16)
    T.eq(chooser._library_background.color_ledges, nil, "Night mode has no color cache")
    screen.night_mode = false

    home.rotate(true)
    chooser = home.chooser()
    home.paint()
    T.eq(chooser._library_background.w, 1680, "background is rebuilt in landscape")
    checkColors(enable_colors)
    chooser.page = 1
    frame("landscape turn", function() chooser:onNextPage() end, true)
    if enable_colors then
        local controller = chooser._storyteller_home
        local before_search = chooser._library_background
        controller.search_open = true
        chooser:updateItems()
        home.paint()
        checkColors(true)
        T.eq(chooser._library_background, before_search, "Search retains the colors used before it opened")
        controller.search_open, controller.query = nil, "book"
        chooser:updateItems()
        home.paint()
        checkColors(true)
        T.eq(chooser._library_background, before_search, "a standing query retains Home's colors")
        controller.query = ""
        chooser:updateItems()
        home.paint()
        checkColors(true)
        chooser.ui.selected_files = {}
        chooser:updateItems()
        home.paint()
        checkColors(false)
    end
    return table.concat(trace, "\n")
end

local before, prepared = exercise(false), exercise(true)
local flat = T.patch("FernHomeColors")
local function candidate(r, g, b) return ("%d,%d,%d"):format(flat.nearest(r, g, b)) end
T.eq(candidate(214, 228, 237), "204,221,238", "Higher tide keeps its blue band")
T.eq(candidate(229, 223, 235), "238,221,238", "Higher tide keeps its lavender band")
T.eq(candidate(247, 247, 247), "255,255,255", "neutral input stays neutral")
T.eq(candidate(240, 231, 226), "238,221,221", "Higher tide keeps its pale pink band")
do
    local BB = require("ffi/blitbuffer")
    local image = BB.new(12, 9, BB.TYPE_BBRGB32)
    local pink, cream, speck = BB.ColorRGB32(240, 231, 226, 255),
        BB.ColorRGB32(247, 240, 230, 255), BB.ColorRGB32(238, 238, 221, 255)
    image:paintRectRGB32(0, 0, 5, 9, pink)
    image:paintRectRGB32(5, 0, 7, 9, cream)
    image:setPixel(2, 2, speck)
    image:setPixel(4, 4, speck)
    image:setPixel(9, 5, speck)
    -- The fine line is intentional. Its neighboring pixels support it.
    for y = 0, 8 do image:setPixel(7, y, pink) end
    flat.prepare{ image = image }
    local function color(x, y)
        local pixel = image:getPixel(x, y):getColorRGB32()
        return ("%d,%d,%d"):format(pixel.r, pixel.g, pixel.b)
    end
    T.eq(color(2, 2), "238,221,221", "remove the stray color inside the pink field")
    T.eq(color(9, 5), "255,238,221", "remove the stray color inside the cream field")
    T.eq(color(4, 4), "238,221,221", "preserve the edge position while removing an edge speck")
    T.eq(color(5, 4), "255,238,221", "keep the other side of the edge")
    T.eq(color(7, 4), "238,221,221", "preserve a supported one-pixel line")
    image:paintRectRGB32(0, 0, 12, 4, pink)
    image:paintRectRGB32(0, 4, 12, 5, cream)
    image:setPixel(2, 3, speck)
    image:setPixel(9, 1, cream)
    image:setPixel(8, 6, pink)
    flat.prepare{ image = image, key = "c1-4" }
    T.eq(color(2, 3), "238,221,221", "Higher tide removes the third color at its pink band edge")
    T.eq(color(2, 4), "255,238,221", "Higher tide preserves the cream band edge")
    T.eq(color(9, 1), "238,221,221", "a premature edge must be confirmed")
    T.eq(color(8, 6), "255,238,221", "a confirmed band cannot reverse")
    image:paintRectRGB32(0, 0, 6, 9, BB.ColorRGB32(227, 210, 180, 255))
    image:paintRectRGB32(6, 0, 6, 9, BB.ColorRGB32(231, 214, 184, 255))
    flat.prepare{ image = image, key = "shelf-wood" }
    T.eq(color(1, 2), "221,204,170", "Wood uses one beige across the darker half")
    T.eq(color(10, 7), "221,204,170", "Wood uses one beige across the lighter half")
    image:free()
end

do
    local BB = require("ffi/blitbuffer")
    local image = BB.new(12, 9, BB.TYPE_BBRGB32)
    local source = BB.new(8, 4, BB.TYPE_BBRGB32)
    local target = BB.new(12, 9, BB.TYPE_BBRGB32)
    local layer = { image = image, x = 0, y = 0, w = 12, h = 9 }
    flat.prepare(layer)
    T.check(flat.paintLedge(layer, 1, target, 1, 1, 8, 4, source), "the first ledge is prepared")
    local old = layer.color_ledges[1]
    local new = BB.new
    BB.new = function() error("cannot allocate memory for new bb") end
    local ok, painted = pcall(flat.paintLedge, layer, 1, target, 1, 2, 8, 4, source)
    BB.new = new
    T.check(ok and painted == false, "failed allocation asks the caller to draw the ordinary ledge")
    T.eq(layer.color_ledges[1], old, "failed allocation keeps the previous ledge")
    T.check(old.image:getAllocated() ~= 0, "the previous ledge is still live")
    T.check(flat.paintLedge(layer, 1, target, 1, 2, 8, 4, source), "the new ledge can be retried")
    T.eq(old.image:getAllocated(), 0, "successful replacement frees the previous ledge")
    flat.clear(layer)
    target:free()
    source:free()
    image:free()
end

T.eq(prepared, before, "color preparation preserves the framebuffer requests")
T.finish()
