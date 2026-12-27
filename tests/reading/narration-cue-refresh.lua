-- run-host:
-- covers: patches/koreader-v2026.07.1-daytime-narration.patch patches/2-reader-close-refresh.lua
-- covers: forks/audiobook.koplugin/highlightmanager.lua forks/audiobook.koplugin/focusdim.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: read-along
-- What each narration cue asks of the screen driver, from the plugin's HighlightManager through the built UI manager
-- and stock's own framebuffer code for the Kobo Libra Colour, down to the driver call. The call goes to a small model
-- of the driver: a full update drives every pixel of its area, a partial one those that changed, and an update runs
-- until the app waits for its completion.
--   * the narration refresh: one area of any size, tight lines included, with no unchanged ink driven. The pixels that end
--     black go first, alone, with DU, and no other pixel does. The rest follows at once with GL16, and no pixel is in both;
--   * anything but gray content in Light mode, a window over the page and any error: KOReader's own partial refresh, to
--     the last value;
--   * a cue that comes while the update before it runs waits for that one, so the two never meet;
--   * a cue already on screen sends and paints nothing when it is marked again, and never at the cost of a refresh
--     that something else waits for: a page turn, a closed window, a wake, Night mode, the one owed at the start.
-- After every step the screen holds what a whole new drawing of the page and its windows gives.
-- Not held here: what a waveform does to a pixel on its way, whether the color step gives a pixel another value when only its
-- neighbors change, and how any of this looks. Only a Kobo shows that.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local ffi, bit = require("ffi"), require("bit")
local check, eq = T.check, T.eq
local W, H, INK, GRAY, WHITE = 1264, 1680, 0xFF000000, 0xFF909090, 0xFFFFFFFF
local built = T.use("build")("koreader", { "frontend/ui/uimanager.lua" })
local words = ffi.typeof("uint32_t *")
local function pixels(bb) return ffi.cast(words, bb.data) end

---- The driver under stock's framebuffer code -------------------------------------------------------------------
local function driver()
    local d = { panel = ffi.new("uint32_t[?]", W * H), run = ffi.new("uint8_t[?]", W * H) }
    ffi.fill(d.panel, W * H * 4, 0xFF)
    -- gray: pixels a black-and-white waveform is asked to turn gray
    function d.reset() d.log, d.unchanged, d.met, d.gray, d.direct = {}, 0, 0, 0, 0 end
    d.reset()
    function d.update(fb, u)
        local r, full = u.update_region, u.update_mode == 1
        for y = r.top, r.top + r.height - 1 do
            for i = y * W + r.left, y * W + r.left + r.width - 1 do
                local changed = fb[i] ~= d.panel[i]
                if full and not changed and fb[i] ~= WHITE then d.unchanged = d.unchanged + 1 end
                if full or changed then
                    if d.run[i] ~= 0 then d.met = d.met + 1 end
                    if u.waveform_mode == 1 then
                        d.direct = d.direct + 1
                        if fb[i] ~= INK then d.gray = d.gray + 1 end
                    end
                    d.run[i], d.panel[i] = 1, fb[i]
                end
            end
        end
        d.marker = u.update_marker
        d.log[#d.log + 1] = ("%d %s %d,%d %dx%d%s"):format(u.waveform_mode, full and "full" or "partial", r.left, r.top,
            r.width, r.height, u.dither_mode ~= 0 and " dithered" or "")
    end
    function d.completed(marker)
        if marker == d.marker then ffi.fill(d.run, W * H) end
        d.log[#d.log + 1] = "done " .. (marker - d.marker)
    end
    return d
end

-- Stock's framebuffer_mxcfb.lua over plain memory, its ioctl calls sent to the model.
local function framebuffer(k, d)
    package.loaded["ffi/framebuffer_linux"] = require("ffi/framebuffer"):extend{
        fb_bpp = 32, fd = 3, native_rotation_mode = 0, cur_rotation_mode = 0,
        _vinfo = { red = { offset = 0 } }, _finfo = { line_length = W * 4 },
        init = function(self)
            local BB = require("ffi/blitbuffer")
            self.bb = BB.new(W, H, BB.TYPE_BBRGB32)
            self.bb:fill(BB.COLOR_WHITE)
            require("ffi/framebuffer").init(self)
        end,
        setHWNightmode = function(self, on) self.hw_night_mode = on end,
        getHWNightmode = function(self) return self.hw_night_mode == true end,
    }
    local f = assert(io.open(T.stock() .. "/ffi/framebuffer_mxcfb.lua"))
    local source, found = f:read("*a"):gsub("local C = ffi%.C\n", "local C = ...\n", 1)
    f:close()
    assert(found == 1, "stock's framebuffer code changed")
    require("ffi/posix_h")
    require("ffi/mxcfb_kobo_h")
    require("ffi/util").writeToSysfs = function() end -- keeps the panel powered
    local C = ffi.C
    local fb
    local calls = setmetatable({ ioctl = function(_, request, data)
        if request == C.HWTCON_SEND_UPDATE then d.update(pixels(fb.bb), data)
        elseif request == C.HWTCON_WAIT_FOR_UPDATE_COMPLETE then d.completed(data[0])
        elseif request == C.HWTCON_WAIT_FOR_UPDATE_SUBMISSION then d.log[#d.log + 1] = "sent"
        end
        return 0
    end }, { __index = function(_, name) return C[name] end })
    local real = assert(loadstring(source, "@ffi/framebuffer_mxcfb.lua"))(calls)
    fb = real:new{ device = k.device, debug = function() end, mxcfb_bypass_wait_for = false }
    fb.isColorEnabled, fb.isColorScreen = function() return true end, function() return true end
    if G_reader_settings:isTrue("night_mode") then fb:toggleNightMode() end -- as stock's Device:init does
    return fb
end

---- An open book ------------------------------------------------------------------------------------------------
-- Letters are 10 px wide with a gray edge; every fourth has a tail. On tight pages tails reach into the line below.
local function book(settings, tight)
    local k = T.koreader{ settings = settings }
    package.loaded.logger.warn = function() end -- the plugin's log, and that of a check that fails
    T.module("audiobook_gettext", function(s) return s end)
    T.module("ui/widget/infomessage", {})
    local s = { driver = driver(), values = {}, page = 1, pos = 1, tint = nil }
    local d = s.driver
    s.screen = framebuffer(k, d)
    k.device.screen = s.screen
    package.loaded["ui/uimanager"] = nil
    local UI = dofile(built .. "/frontend/ui/uimanager.lua")
    package.loaded["ui/uimanager"] = UI
    UI.FULL_REFRESH_COUNT = 0
    s.ui = UI
    local Geom = require("ui/geometry")
    local step = tight and 40 or 60
    local function box(line, from, to) return { x = from, y = 80 + line * step, w = to - from, h = step } end
    s.cues = {
        a = { box(0, 40, 600) }, b = { box(0, 610, 1200) },                -- two on one line
        c = { box(1, 40, 1220), box(2, 40, 1220), box(3, 40, 1220), box(4, 40, 1220), box(5, 40, 1220),
            box(6, 40, 1220), box(7, 40, 700) },                           -- wrapped over seven lines
        d = { box(7, 710, 1220) }, e = { box(9, 40, 300) }, f = { box(11, 40, 900) },
        g = { box(20, 900, 1200) },
    }
    local text = {}
    for _, boxes in pairs(s.cues) do
        for _, b in ipairs(boxes) do text[#text + 1] = { x = b.x, y = b.y, w = b.w } end
    end
    local function letters(bb)
        local p = pixels(bb)
        for _, b in ipairs(text) do
            for x = b.x + 2, b.x + b.w - 3 do
                local letter, column = math.floor(x / 10), x % 10
                if column < 7 then
                    local bottom = b.y + 34 + (letter % 4 == 0 and 10 or 0)
                    local color = (column == 0 or column == 6) and GRAY or INK
                    for y = b.y + 8 + letter % 3 * 4, bottom do p[y * W + x] = color end
                end
            end
        end
        if s.tint then p[(s.cues.a[1].y + 20) * W + 100] = s.tint end
    end
    local range
    local document = { getCurrentPage = function() return s.page end, getCurrentPos = function() return s.pos end,
        clearSelection = function() end, getTextFromXPointers = function() return "one" end,
        getScreenBoxesFromPositions = function()
            local boxes = {}
            for i, b in ipairs(s.cues[range]) do boxes[i] = { x = b.x, y = b.y, w = b.w, h = b.h } end
            return boxes
        end }
    s.reader = { name = "ReaderUI", covers_fullscreen = true, document = document,
        dimen = Geom:new{ x = 0, y = 0, w = W, h = H }, handleEvent = function() end }
    local view = { registerViewModule = function() end, state = { drawn = true }, highlight = {}, img_count = 0,
        view_mode = "page" }
    s.view = view
    local plugin = { getSetting = function(_, key, default)
        local value = s.values[key]
        if value == nil then return default end
        return value
    end }
    -- band: s.stop counts down the pixels that onlyBlack looks at, then it stops with an error
    local band = bit.band
    bit.band = function(a, b) -- luacheck: ignore
        if s.stop and b == 0xFFFFFF then
            s.stop = s.stop - 1
            if s.stop == 0 then error("stopped halfway") end
        end
        return band(a, b)
    end
    local HighlightManager = dofile(T.plugin() .. "/highlightmanager.lua")
    bit.band = band -- luacheck: ignore
    local hm = HighlightManager:new{ style = "background", plugin = plugin,
        ui = { document = document, view = view, rolling = { current_header_height = 0 }, dialog = s.reader } }
    hm._fragmentTextRange = function(_, _, id) range = id; return "from", "to", "one" end
    s.hm = hm
    function s.reader:paintTo(bb, x, y)
        s.paints = (s.paints or 0) + 1
        bb:fill(require("ffi/blitbuffer").COLOR_WHITE)
        letters(bb)
        hm:_paintOverlay(bb, x, y)
    end
    -- A window with its own letters.
    function s.window(x, y, w, h, color)
        local window = { dimen = Geom:new{ x = 0, y = 0, w = W, h = H }, { dimen = Geom:new{ x = x, y = y, w = w, h = h } },
            handleEvent = function() end }
        function window:paintTo(bb) -- luacheck: ignore
            local p = pixels(bb)
            for row = y, y + h - 1 do for col = x, x + w - 1 do
                p[row * W + col] = (row - y < 3 or (row % 40 < 20 and col % 9 < 4)) and (color or INK) or WHITE
            end end
        end
        return window
    end
    -- The screen against a whole new drawing.
    function s.whole(what)
        local BB, painted, paints = require("ffi/blitbuffer"), hm._painted, s.paints
        local fresh = BB.new(W, H, BB.TYPE_BBRGB32)
        for _, window in ipairs(UI._window_stack) do window.widget:paintTo(fresh, 0, 0) end
        hm._painted, s.paints = painted, paints
        local p, wrong = pixels(fresh), 0
        for i = 0, W * H - 1 do if p[i] ~= d.panel[i] then wrong = wrong + 1 end end
        eq(wrong, 0, what .. ": pixels on screen that a new drawing does not give")
        fresh:free()
    end
    function s.tick(what)
        UI:forceRePaint()
        if what then s.whole(what) end
        return table.concat(d.log, " | ")
    end
    function s.ask(id)
        local cue = { fragment_id = id, text = "one" }
        check(hm:highlightSentence(cue, { sentences = { cue } }), "the cue is on the page: " .. id)
    end
    -- One cue: what the driver is asked for.
    function s.cue(id, what)
        d.reset()
        s.paints = 0
        s.ask(id)
        return s.tick(what or id)
    end
    function s.show(window) UI:show(window); UI:forceRePaint(); d.reset() end
    function s.set(values) for key, value in pairs(values) do s.values[key] = value end end
    UI:show(s.reader)
    UI:forceRePaint()
    return s
end
local AHEAD = { aligned_focus_mode = "ahead" }
-- stock: KOReader's own partial refresh, as where Fern's change to its UI manager is missing
local function open(values, tight, settings, stock)
    local s = book(settings, tight)
    s.set(values or {})
    if stock then s.ui.refreshChangedPixels = nil end
    s.cue("a")
    return s
end

---- KOReader's own partial refresh of a cue, to the last value ---------------------------------------------------
-- { cue, area }. Each is one GLR16 update of every pixel, after the one before it is done, and waited for.
local around = { { "b", "32,80 1168x64" }, { "c", "32,80 1200x480" }, { "d", "32,128 1200x432" }, { "e", "32,496 1200x192" } }
local ahead = { { "b", "592,80 608x64" }, { "c", "0,80 1264x480" }, { "d", "688,496 544x64" }, { "e", "0,496 1264x192" } }
local function whole(area) return "4 full " .. area .. " | done 0" end
for name, case in pairs{ ["All around"] = { around }, ["Only ahead"] = { ahead, AHEAD } } do
    local s = open(case[2], false, nil, true)
    for _, step in ipairs(case[1]) do
        eq(s.cue(step[1], name .. ", " .. step[1]), whole(step[2]), name .. ", KOReader's: " .. step[1])
        check(s.driver.unchanged > 0 or step[1] == "b" or step[1] == "d", "unchanged ink is driven with it: " .. step[1])
    end
end

---- The narration refresh ----------------------------------------------------------------------------------------
local function changed(area) return "3 partial " .. area .. " | sent" end
-- The log without the first part, then the area of that part.
local function rest(log)
    local area = log:match("1 partial (%S+ %S+) | sent | ")
    return (log:gsub("1 partial %S+ %S+ | sent | ", "", 1)), area
end
-- That area: the boxes of the new cue. Tight pages have others.
local incoming = { b = "608,80 592x64", c = "32,128 1200x432", d = "704,496 528x64", e = "32,608 272x80" }
for mode, steps in pairs{ around = around, ahead = ahead } do
    for _, tight in ipairs{ false, true } do
        local s = open(nil, tight)
        s.set{ aligned_focus_mode = mode }
        s.cue("a")
        local what = ("%s%s, "):format(mode, tight and ", tight lines" or "")
        for i = 1, 2 * #steps - 1 do -- forth, then back
            local step = steps[i] or steps[2 * #steps - i]
            local log = s.cue(step[1], what .. step[1])
            if i > 1 then
                eq(log:sub(1, 9), "done 0 | ", what .. "after the update before it: " .. step[1])
                log = log:sub(10)
            end
            local first
            log, first = rest(log)
            -- Going back, Only ahead has no words that turn black.
            eq(first ~= nil, mode == "around" or i <= #steps, what .. "a first part when words turn black: " .. step[1])
            if first and not tight and i <= #steps then eq(first, incoming[step[1]], what .. "of the new cue: " .. step[1]) end
            eq(s.driver.direct > 0, first ~= nil, what .. "with pixels in it: " .. step[1])
            eq(s.driver.gray, 0, what .. "gray pixels sent with DU: " .. step[1])
            eq(log:match("^3 partial %S+ %S+ | sent$"), log, what .. "one update of the changed pixels: " .. step[1])
            if not tight and i <= #steps then eq(log, changed(step[2]), what .. "the area KOReader's has: " .. step[1]) end
            eq(s.driver.unchanged, 0, what .. "unchanged ink driven: " .. step[1])
            eq(s.driver.met, 0, what .. "pixels still moving from the update before: " .. step[1])
        end
    end
end
-- The screen's own waveforms are back after it.
do
    local s = open()
    local ui, reagl, fast = s.screen.waveform_ui, s.screen.waveform_reagl, s.screen.waveform_fast
    s.cue("b")
    eq(s.screen.waveform_fast, fast, "the fast waveform")
    eq(s.screen.waveform_ui, ui, "the waveform of other refreshes")
    eq(s.screen.waveform_reagl, reagl, "and the one that is always a full update")
end
-- The settings of its former switches change nothing.
for _, key in ipairs{ "aligned_focus_day_du_trial", "aligned_focus_day_gl16_trial", "aligned_focus_day_waveform_trial" } do
    for _, value in ipairs{ true, false } do
        local log, first = rest(open{ [key] = value }.cue("b"))
        eq(first .. " | " .. log, incoming.b .. " | " .. changed(around[1][2]), key .. " saved as " .. tostring(value))
    end
end
-- The first part fails: KOReader's partial refresh.
do
    local s = open()
    local mark = s.ui.refreshChangedPixels
    function s.ui:refreshChangedPixels(region, c, waveform)
        mark(self, region, c, waveform, function() error("no") end)
    end
    eq(s.cue("b", "a first part that fails"), whole(around[1][2]), "a first part that fails")
    -- It stops halfway, with old pixels in the buffer: the new ones are back before anything is sent.
    for _, pixels in ipairs{ 1, 2000, 9000 } do
        s = open()
        s.stop = pixels
        eq(s.cue("b", "a first part that stops at pixel " .. pixels), whole(around[1][2]), "stops at pixel " .. pixels)
        eq(s.stop, 0, "it did stop")
        s.stop = nil
        check(s.cue("c", "the next cue"):find("1 partial", 1, true), "the next cue has its first part again")
    end
    -- The driver call of that part alone fails.
    s = open()
    local send = s.screen.refreshUIImp
    s.screen.refreshUIImp = function() s.screen.refreshUIImp = send; error("no") end
    eq(s.cue("b", "a first part that is not sent"), whole(around[1][2]), "a first part that is not sent")
    -- The new pixels can't be put back after it: the page is painted again.
    s = open()
    mark = s.ui.refreshChangedPixels
    function s.ui:refreshChangedPixels(region, c, waveform, first)
        mark(self, region, c, waveform, function()
            local area, black = first()
            return area, black, function() error("no") end
        end)
    end
    eq(s.cue("b", "new pixels that are not put back"), "1 partial " .. incoming.b .. " | sent | done 0 | " .. whole(around[1][2]),
        "new pixels that are not put back: KOReader's partial refresh after the first part")
    s.ui.refreshChangedPixels = mark
    check(s.cue("c", "the cue after it"):find("1 partial", 1, true), "the cue after it has its first part again")
    -- Neither part reaches under the minified player.
    s = open()
    local bar = s.window(0, 400, W, 180)
    bar._minimized, bar.dimen = true, bar[1].dimen
    s.hm.plugin.media_sync = { playback_bar = bar }
    s.show(bar)
    local log, first = rest(s.cue("c"))
    eq(first, "32,128 1200x272", "the first part ends above the minified player")
    eq(log, changed("32,80 1200x320"), "and so does the rest")
    -- The new cue begins where the player does, and its first rows show above the player's own drawing.
    s = open()
    s.cue("e")
    bar = s.window(0, 752, W, 180)
    bar._minimized, bar.dimen = true, require("ui/geometry"):new{ x = 0, y = 740, w = W, h = 192 }
    s.hm.plugin.media_sync = { playback_bar = bar }
    s.show(bar)
    log, first = rest(s.cue("f"))
    eq(first, nil, "no first part when no box of the new cue is above the player")
    eq(log, changed("32,608 880x144"), "one update for what shows")
end
-- An error on the way to the driver: KOReader's partial refresh, and the screen's own waveforms are back.
do
    local s = open()
    local ui, reagl, send = s.screen.waveform_ui, s.screen.waveform_reagl, s.screen.refreshUIImp
    s.screen.refreshUIImp = function() error("no") end
    eq(s.cue("b", "an error on the way"), whole(around[1][2]), "an error on the way to the driver")
    s.screen.refreshUIImp = send
    eq(s.screen.waveform_ui, ui, "the waveform of other refreshes after an error")
    eq(s.screen.waveform_reagl, reagl, "and the one that is always a full update")
end

---- With a window over the page: KOReader's partial refresh, around the window -----------------------------------
do
    local s
    for name, box in pairs{ over = { 300, 200, 500, 200 }, beside = { 300, 1200, 500, 200 } } do
        local logs = {}
        for i, stock in ipairs{ true, false } do
            s = open(nil, false, nil, stock)
            s.show(s.window(unpack(box)))
            logs[i] = s.cue("c", "a window " .. name .. " the cue")
        end
        eq(logs[2], logs[1], ("a window %s the cue"):format(name))
        eq(select(2, logs[2]:gsub("4 full", "")), name == "over" and 4 or 1, "in how many pieces: " .. name)
    end
    s = open()
    s.show{ dimen = s.reader.dimen, paintTo = function() end, handleEvent = function() end }
    eq(s.cue("b"), whole(around[1][2]), "a window whose place is unknown")
    -- It opens between the cue and its paint without a refresh of its own.
    s = open()
    s.ask("b")
    s.driver.reset()
    table.insert(s.ui._window_stack, { x = 0, y = 0, widget = s.window(300, 1200, 500, 200) })
    eq(s.tick(), whole(around[1][2]), "a window that opens before the paint")
    -- The player's own bar is no window over the page.
    s = open()
    local bar = s.window(0, 1500, W, 180)
    s.hm.plugin.media_sync = { playback_bar = bar }
    s.show(bar)
    local log, first = rest(s.cue("b"))
    eq(first, incoming.b, "with the bottom player: the first part")
    eq(log, changed(around[1][2]), "and the rest")
end

---- Everything else: KOReader's partial refresh ------------------------------------------------------------------
do
    local function stays(what, change, settings, expected)
        local s = open(nil, false, settings)
        if change then change(s) end
        eq(s.cue("b", what), expected or whole(around[1][2]), what)
    end
    stays("color in the area", function(s) s.tint = 0xFF0000FF; s.ui:setDirty(s.reader, "partial"); s.tick() end)
    stays("an image on the page", function(s) s.view.img_count = 1 end)
    stays("a scrolled view", function(s) s.view.view_mode = "scroll" end)
    stays("a page not drawn yet", function(s) s.view.state.drawn = false end)
    stays("another Kobo", function() require("device").model = "Kobo_spaColour" end)
    stays("a UI manager without the change", function(s) s.ui.refreshChangedPixels = nil end)
    stays("text selected on the page", function(s) s.view.highlight.temp = { {} } end)
    stays("an error before the paint", function(s) s.view.state = nil end)
    stays("an error after the paint", function(s)
        local mark = s.ui.refreshChangedPixels
        function s.ui:refreshChangedPixels(region, _, ...) mark(self, region, function() error("no") end, ...) end
    end)
    stays("the reading footer in the area", function(s)
        s.view.footer_visible, s.view.footer = true, { getHeight = function() return H - 130 end }
        s.ui:setDirty(s.reader, "partial"); s.cue("a")
    end)
    stays("the header in the area", function(s)
        s.hm.ui.rolling.current_header_height = 90
        s.ui:setDirty(s.reader, "partial"); s.cue("a")
    end)
    stays("Night mode", nil, { night_mode = true }, "9 full " .. around[1][2] .. " | done 0")
    -- Text that becomes colored with the same paint.
    local s = open()
    s.driver.reset()
    s.ask("b"); s.tint = 0xFF0000FF
    s.driver.reset()
    eq(s.tick("color with the paint"), whole(around[1][2]), "color that comes with the paint")
    -- The style that colors the cue, and normal text around it.
    s = open(); s.hm.current_style = "yellow"; s.cue("a")
    check(not s.cue("b"):find(" partial ", 1, true), "yellow: KOReader's color refresh")
    local logs = {}
    for i, stock in ipairs{ true, false } do
        s = open({ aligned_focus_dim = 0 }, false, nil, stock)
        logs[i] = s.cue("b", "100%")
    end
    eq(logs[2], logs[1], "Surrounding text 100%: KOReader's refresh for user interface")
    check(logs[2]:find("257 partial", 1, true), "which is AUTO, changed pixels only: " .. logs[2])
    -- A page turn, and the first cue on a page.
    s = open(); s.page = 2
    check(s.cue("b"):find("4 full 0,0 1264x1680", 1, true), "the first cue on a page")
end

---- A cue that comes while the update before it runs ------------------------------------------------------------
do
    local s = open()
    s.cue("b")
    s.driver.reset()
    local running = 0
    for i = 0, W * H - 1 do running = running + s.driver.run[i] end
    check(running > 0, "the app goes on while the update of a cue still runs")
    eq((rest(s.cue("c"))), "done 0 | " .. changed("32,80 1200x480"), "the next cue waits until it is done, then is sent")
    eq(s.driver.met, 0, "so none of its pixels is still moving")
    -- What the wait is for: without it the two updates meet.
    s.screen.refreshWaitForLast = function() end
    s.cue("b")
    check(s.driver.met > 0, "without the wait, pixels of both updates meet")
    -- KOReader's partial refresh after one of them waits by itself.
    s.screen.refreshWaitForLast = nil
    s.view.img_count = 1
    eq(s.cue("c"), "done 0 | " .. whole("32,80 1200x480"), "KOReader's partial refresh waits too")
    eq(s.driver.met, 0, "and nothing meets")
end

---- The same cue again ------------------------------------------------------------------------------------------
-- skip_repeated_cue_refresh_trial: the former switch. What is saved for it means nothing.
for _, case in ipairs{ {}, AHEAD, { aligned_focus_dim = 0 }, { skip_repeated_cue_refresh_trial = false }, { night = true } } do
    local s = open(case, false, case.night and { night_mode = true })
    s.cue("b")
    for _ = 1, 3 do
        eq(s.cue("b", "the same cue again"), "", "the same cue again: nothing is sent")
        eq(s.paints, 0, "and nothing painted")
    end
    check(s.cue("c", "the next cue after a repeat") ~= "", "the next cue is sent")
    check(s.cue("b", "back") ~= "", "and the one before it again")
end
-- Whatever changed on the page brings the refresh back.
for what, change in pairs{
    ["another strength"] = function(s) s.set{ aligned_focus_dim = 30 } end,
    ["Dim text"] = function(s) s.set(AHEAD) end,
    ["another style"] = function(s) s.hm.current_style = "yellow" end,
    ["another page"] = function(s) s.page = 2 end,
    ["another place in a scrolled view"] = function(s) s.pos = 2 end,
    ["a new layout"] = function(s) s.hm.ui.rolling.rendering_hash = 7 end,
    ["boxes that moved"] = function(s) s.cues.a[1].w = 500 end,
    ["Night mode"] = function(s) s.screen.night_mode = true end,
    ["another screen buffer"] = function(s) s.screen.bb = s.screen.bb:copy() end,
    ["the highlight cleared in between"] = function(s) s.hm:clearHighlights() end,
} do
    local s = open()
    change(s)
    check(s.cue("a") ~= "", "the same cue is sent again after " .. what)
end
-- Never at the cost of a refresh that waits.
do
    local s = open()
    local d = s.driver
    -- A window closes: the page under it comes back, with the cue in the same tick.
    local window = s.window(300, 60, 500, 300)
    s.show(window)
    s.ui:close(window, "ui", window[1].dimen)
    s.ask("a")
    s.tick("a window closed with the same cue")
    eq(d.unchanged > 0, true, "the page under the window is refreshed")
    -- A page turn that is not painted yet.
    d.reset(); s.page = 2
    s.ui:setDirty(s.reader, "partial")
    s.ask("a")
    check(s.tick("a page turn"):find("0,0 1264x1680", 1, true), "a page turn goes out whole")
    -- A refresh without a paint.
    d.reset()
    s.ui:setDirty(nil, "full")
    s.ask("a")
    check(s.tick("a refresh asked for by itself"):find("2 full 0,0 1264x1680", 1, true), "a full refresh that waits goes out")
end
-- A window that stays open beside or over the cue: still nothing, and the page under it is right when it closes.
for _, at in ipairs{ 60, 900 } do
    local s = open()
    local window = s.window(300, at, 500, 300)
    s.show(window)
    eq(s.cue("a", "the same cue under a window"), "", "the same cue with a window open: nothing is sent")
    s.driver.reset()
    s.ui:close(window, "ui", window[1].dimen)
    check(s.tick("that window closed") ~= "", "its page comes back when it closes")
end
-- A sleep and a wake: the Sleep screen covers the page. The cue is marked again under it and with the wake.
for _, at in ipairs{ "asleep", "with the wake", "after the wake" } do
    local s = open()
    local sleep = s.window(0, 0, W, H)
    sleep.covers_fullscreen = true
    s.ui:show(sleep, "full")
    s.tick("the Sleep screen")
    if at == "asleep" then eq(s.cue("a", "marked again asleep"), "", "asleep: nothing is sent") end
    s.driver.reset()
    s.ui:close(sleep)
    s.ui:setDirty("all", "full")
    if at == "with the wake" then s.ask("a") end
    check(s.tick("the wake, marked again " .. at):find("2 full 0,0 1264x1680", 1, true), "the wake draws the whole page: " .. at)
    eq(s.cue("a", "marked again after the wake"), "", "then the same cue sends nothing")
end
-- Another cue while the Sleep screen covers the page, and the first one again: the page still gets its cue.
do
    local s = open()
    local sleep = s.window(0, 0, W, H)
    sleep.covers_fullscreen = true
    s.ui:show(sleep, "full")
    s.tick("the Sleep screen")
    s.ask("c"); s.tick("another cue under it")
    s.ask("a"); s.tick("the first one again")
    -- The screen is compared with a drawing from the same state, so what waits to be drawn is held on its own.
    local waits = s.hm._pending_boxes
    eq(waits and waits[1] and waits[1].y, s.cues.a[1].y, "what waits to be drawn is the cue being spoken")
    s.ui:close(sleep)
    s.ui:setDirty("all", "full")
    s.tick("the wake after two cues")
end
-- Night mode switched as KOReader does it, with the cue in the same tick or after it.
for _, same in ipairs{ true, false } do
    local s = open()
    s.driver.reset()
    s.screen:toggleNightMode()
    s.ui:setDirty("all", "full")
    if same then s.ask("a") end
    check(s.tick("Night mode") ~= "", "Night mode draws the page")
    eq(s.cue("a", "the same cue in Night mode"), "", "then the same cue sends nothing")
end
-- A page turn in the same tick as a cue goes out whole and counts.
do
    local s = open()
    s.driver.reset(); s.page = 2
    s.ui:setDirty(s.reader, "partial")
    s.ask("b")
    eq(s.tick("a page turn"), whole("0,0 1264x1680"), "a page turn: one refresh of the whole screen")
    s.driver.reset()
    s.ui:setDirty(nil, "full")
    s.ask("a")
    check(s.tick("a full refresh that waits"):find("2 full 0,0 1264x1680", 1, true), "a full refresh goes out")
end
-- The full refresh owed at the start of narration (2-reader-close-refresh.lua): owed when a dialog closes, paid once
-- the first cue is there. The same cue may be on screen already.
for _, order in ipairs{ "cue, then paid", "paid, then cue" } do
    local s = open()
    T.patch("2-reader-close-refresh")
    check(s.ui.fernOweRefresh and s.ui.fernPayRefresh, "the owed refresh is there")
    s.driver.reset()
    s.ui:fernOweRefresh(s.reader)
    if order == "cue, then paid" then s.ask("a"); s.tick(); s.ui:fernPayRefresh(s.reader)
    else s.ui:fernPayRefresh(s.reader); s.ask("a") end
    local log = s.tick("the refresh owed at the start, " .. order)
    eq(select(2, log:gsub("2 full 0,0 1264x1680", "")), 1, "it is paid, once: " .. order .. ": " .. log)
end
T.finish()
