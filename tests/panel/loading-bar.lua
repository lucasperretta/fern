-- run-host:
-- covers: patches/FernLoadingBar.lua
-- tier: everyday
-- The loading bar at the top of a book, through stock's own UIManager and Geometry: the refresh queue, its
-- merging, the periodic full refresh and "Avoid mandatory black flashes" are stock's, and the checks count what
-- reaches the screen. The strip and its colors, a known and an unknown length, several callers sharing the
-- bar, one clearing flash of the strip alone whatever else refreshes, double tap left as it was, CREngine's
-- progress after stock's delay, and the slot of the card shown while a book opens.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
-- The clock moves 1 µs per reading, so what a task schedules runs on the next pass, as on the Kobo.
local clock_us = 100e6
local k = T.koreader({ ui = "stock", now = function() clock_us = clock_us + 1; return clock_us end })
local check, mods, store, screen, input = T.check, package.loaded, k.settings, k.screen, k.device.input
local function eq(got, want, message) return T.eq(got, want, message) end
local Widget, Geom, UIManager = require("ui/widget/widget"), require("ui/geometry"), k.ui.manager

local size = { w = 1264, h = 1680 }
function screen:getWidth() return size.w end
function screen:getHeight() return size.h end
function screen:isColorEnabled() return size.color end
-- The rectangles the bar paints.
local ops = {}
screen.bb = {
    paintRectRGB32 = function(_, x, y, w, h, c) ops[#ops + 1] = { "rgb", x, y, w, h, c } end,
    paintRect = function(_, x, y, w, h, c) ops[#ops + 1] = { "gray", x, y, w, h, c } end,
}
-- What reached the screen, in the names UIManager uses.
local sent = k.screen_refreshes
local NAMES = { UI = "ui", Partial = "partial", FlashUI = "flashui", FlashPartial = "flashpartial", Full = "full",
    Fast = "fast", A2 = "a2", NoMergeUI = "[ui]", NoMergePartial = "[partial]" }
local function forget() for i = #sent, 1, -1 do sent[i] = nil end end

-- The reader's page: a full-screen window that sets double tap explicitly.
local page_paints = 0
local page = Widget:new{
    name = "page", covers_fullscreen = true, disable_double_tap = false,
    paintTo = function() page_paints = page_paints + 1 end,
}

-- ReaderRolling and ReaderUI, as much as the patch touches.
local stock_calls = {}
local ReaderRolling = T.module("apps/reader/modules/readerrolling", {})
function ReaderRolling:showEngineProgress(p) stock_calls[#stock_calls + 1] = p end
function ReaderRolling:handleEngineCallback(ev) self.last_event = ev end
local ui_closed = 0
local ReaderUI = T.module("apps/reader/readerui", { onClose = function() ui_closed = ui_closed + 1; return "closed" end })

T.patch("2-fern-loading-bar")
local Bar = mods.fern_loading_bar
assert(type(Bar) == "table", "the patch registers package.loaded.fern_loading_bar")

-- One pass of stock's loop: due tasks, then the repaint and its refreshes.
local function tick()
    UIManager:_checkTasks()
    UIManager:_repaint()
end
local function advance(seconds) clock_us = clock_us + seconds * 1e6; tick() end
local function pending() return #UIManager._task_queue end

local function reset()
    Bar._reset()
    ops = {}
    k.ui.reset()
    UIManager.refresh_counted = false
    for key in pairs(store) do store[key] = nil end
    size.w, size.h, size.color, screen.night_mode = 1264, 1680, true, false
    mods.fern_home_progress = nil
    UIManager:show(page)
    tick()
    page_paints = 0
    forget()
    UIManager.refresh_count = 0
end
local function topWidget() return UIManager._window_stack[#UIManager._window_stack].widget end
local function paintBar()
    ops = {}
    topWidget():paintTo(screen.bb, 0, 0)
    return ops
end
local function rgb(c) return ("%02X%02X%02X"):format(c.r, c.g, c.b) end
local function fmt(r) return ("%s %d,%d %dx%d"):format(NAMES[r.mode], r.x, r.y, r.w, r.h) end
local function sentList()
    local out = {}
    for i, r in ipairs(sent) do out[i] = fmt(r) end
    return table.concat(out, " | ")
end
local STRIP_FLASH = "flashui 0,0 1264x14"
local function noBigFlash(message)
    for _, r in ipairs(sent) do
        local flashing = r.mode == "FlashUI" or r.mode == "FlashPartial" or r.mode == "Full"
        if flashing and r.h > 14 and fmt(r) ~= "full 0,0 1264x1680" then
            check(false, message .. ": a flashing band larger than the strip: " .. fmt(r))
        end
        if r.mode == "FlashUI" and r.h > 14 then
            check(false, message .. ": the strip's flash grew: " .. fmt(r))
        end
    end
end

-- ── Geometry and look ───────────────────────────────────────────────────
do -- geometry
    reset()
    local s = Bar.strip()
    eq(s.x, 0, "top-left x"); eq(s.y, 0, "top edge"); eq(s.w, 1264, "full width"); eq(s.h, 14, "14 px tall")
    size.w, size.h = 1680, 1264
    eq(Bar.strip().w, 1680, "landscape: full width"); eq(Bar.strip().h, 14, "landscape: still 14 px")
    size.w, size.h = 600, 800
    eq(Bar.strip().h, 7, "a smaller screen scales the height")
end

do -- determinate paint
    reset()
    Bar.start("job", 0.4)
    eq(#UIManager._window_stack, 2, "one toast window over the page")
    check(topWidget().toast == true, "the bar is a toast: on top, never takes input")
    tick()
    eq(sentList(), "ui 0,0 1264x14", "first paint: one ui refresh of the strip only")
    local o = paintBar()
    eq(#o, 2, "two rectangles, nothing else")
    eq(o[1][1], "rgb", "color screen paints RGB")
    eq(o[1][2], 0, "track from the left edge"); eq(o[1][3], 0, "track at the top"); eq(o[1][4], 1264, "track to the right edge")
    eq(o[1][5], 14, "track height"); eq(rgb(o[1][6]), "E1E8E4", "track color")
    eq(o[2][2], 0, "fill from the left"); eq(o[2][4], 506, "fill 40 %"); eq(rgb(o[2][6]), "176343", "fill color")
end

do -- palette, night, grayscale
    reset()
    mods.fern_home_progress = { colors = function() return { 0x80, 0x20, 0x10 }, { 1, 2, 3 } end }
    Bar.start("job", 1)
    local o = paintBar()
    eq(rgb(o[2][6]), "802010", "fill follows the palette"); eq(rgb(o[1][6]), "E1E8E4", "track stays light gray")
    eq(o[2][4], 1264, "full value fills edge to edge")
    mods.fern_home_progress = { colors = function() error("broken") end }
    eq(rgb(paintBar()[2][6]), "176343", "a failing palette falls back to the green")
    mods.fern_home_progress = nil
    screen.night_mode = true
    o = paintBar()
    eq(rgb(o[2][6]), "E89CBC", "night: the fill as its complement (keeps the accent)"); eq(rgb(o[1][6]), "E1E8E4", "night: the track as is (shows dark)")
    screen.night_mode, size.color = false, false
    o = paintBar()
    eq(o[1][1], "gray", "grayscale paints gray"); eq(o[2][6].a, 73, "fill luma"); eq(o[1][6].a, 229, "track luma")
end

-- ── Indeterminate slide ─────────────────────────────────────────────────
do -- indeterminate slide
    reset()
    Bar.start("job")
    tick()
    local o = paintBar()
    eq(o[2][2], 0, "slide starts at the left"); eq(o[2][4], 316, "segment: a quarter of the width")
    eq(pending(), 1, "one step scheduled")
    local xs = {}
    for i = 1, 11 do
        forget()
        advance(Bar.SLIDE_INTERVAL)
        eq(sentList(), "ui 0,0 1264x14", "step " .. i .. ": one ui refresh of the strip")
        xs[#xs + 1] = paintBar()[2][2]
    end
    eq(table.concat(xs, ","), "190,379,569,758,948,758,569,379,190,0,190", "ping-pong across and back")
    eq(xs[5] + 316, 1264, "the segment reaches the right edge")
    -- A value stops the slide.
    forget()
    clock_us = clock_us + 1e6
    Bar.set("job", 0.5)
    eq(pending(), 0, "no slide once a value exists")
    tick()
    eq(#sent, 1, "the value shows at once (a second has passed)")
    advance(5)
    eq(#sent, 1, "no further refresh without a change")
end

-- ── Determinate throttling ──────────────────────────────────────────────
do -- throttle
    reset()
    Bar.start("job", 0.1)
    tick(); forget()
    advance(0.2); Bar.set("job", 0.2); tick()
    eq(#sent, 0, "within a second: no refresh yet"); eq(pending(), 1, "one refresh queued")
    Bar.set("job", 0.3)
    eq(pending(), 1, "still one queued")
    advance(0.8)
    eq(sentList(), "ui 0,0 1264x14", "one strip refresh after the interval")
    eq(paintBar()[2][4], 379, "it paints the newest value")
    advance(2); Bar.set("job", 0.3); tick()
    eq(#sent, 1, "same fill: no refresh")
end

-- ── Callers and removal ─────────────────────────────────────────────────
do -- callers and clearing alone
    reset()
    Bar.start("a", 0.2)
    Bar.start("b")
    tick()
    eq(#UIManager._window_stack, 2, "one bar for two callers")
    check(Bar.value() == nil, "the newest caller's (no) value shows")
    Bar.stop("b")
    eq(#UIManager._window_stack, 2, "the bar stays while a caller is left")
    eq(Bar.value(), 0.2, "back to the remaining caller's value")
    eq(pending(), 0, "the slide stopped with its caller")
    page_paints = 0; forget()
    Bar.stop("a")
    eq(#UIManager._window_stack, 1, "the bar leaves with the last caller")
    tick()
    eq(page_paints, 1, "the page repaints the strip in the same pass")
    eq(sentList(), STRIP_FLASH, "then exactly one refresh: the clearing waveform on the strip only")
    eq(UIManager.refresh_count, 0, "nothing counted toward the periodic full refresh")
    forget()
    tick(); tick()
    eq(#sent, 0, "nothing more on later passes")
    Bar.stop("a")
    tick()
    eq(#sent, 0, "stopping again does nothing")
    -- stopAll(true): no clearing refresh.
    Bar.start("c"); tick()
    forget()
    Bar.stopAll(true)
    tick(); tick()
    for _, r in ipairs(sent) do check(r.mode ~= "FlashUI", "quiet stop: no clearing refresh, got " .. fmt(r)) end
    eq(pending(), 0, "and no slide left")
end

-- ── Clearing with other refreshes in the same repaint ─
local function clearToast()
    Bar.start("job", 0.5); tick()
    forget()
    Bar.stop("job")
end
local HIGHLIGHT = Geom:new{ x = 0, y = 14, w = 1264, h = 86 } -- touches the strip's bottom edge

do -- clearing with an automatic page turn
    reset(); clearToast()
    UIManager:setDirty(page, "partial") -- narration's page turn: the whole page
    tick()
    eq(sentList(), "partial 0,0 1264x1680 | " .. STRIP_FLASH, "the page's own refresh unchanged, then the strip's flash alone")
    noBigFlash("page turn")
    -- Page turn queued first, then the bar stops.
    reset()
    Bar.start("job", 0.5); tick(); forget()
    UIManager:setDirty(page, "partial")
    Bar.stop("job")
    tick()
    eq(sentList(), "partial 0,0 1264x1680 | " .. STRIP_FLASH, "same when the page turn comes first")
end

do -- clearing with a highlight touching the strip
    reset(); clearToast()
    UIManager:setDirty(page, "ui", HIGHLIGHT)
    tick()
    eq(sentList(), "ui 0,14 1264x86 | " .. STRIP_FLASH, "highlight queued directly: its band unchanged, the strip apart")
    noBigFlash("highlight")
    -- As ReaderHighlight queues it: a function, registered after the bar's.
    reset(); clearToast()
    UIManager:setDirty(page, function() return "ui", HIGHLIGHT end)
    tick()
    eq(sentList(), "ui 0,14 1264x86 | " .. STRIP_FLASH, "highlight function after the bar's: still apart")
    noBigFlash("highlight function")
    -- A flashing dialog band touching the strip stays its own size.
    reset(); clearToast()
    UIManager:setDirty(nil, "flashui", HIGHLIGHT)
    tick()
    eq(sentList(), "flashui 0,14 1264x86 | " .. STRIP_FLASH, "another flash touching the strip does not grow")
end

do -- clearing at the periodic full refresh
    reset()
    UIManager.refresh_count = UIManager.FULL_REFRESH_COUNT - 2 -- the next page turn is the full one
    clearToast()
    UIManager:setDirty(page, "partial")
    tick()
    eq(sentList(), "full 0,0 1264x1680", "the page's own full refresh only: the strip rides on it")
    -- The bar's close alone at that boundary: no full refresh.
    reset()
    UIManager.refresh_count = UIManager.FULL_REFRESH_COUNT - 2
    clearToast()
    tick()
    eq(sentList(), STRIP_FLASH, "close alone at the boundary: the strip only, no full refresh")
    eq(UIManager.refresh_count, UIManager.FULL_REFRESH_COUNT - 2, "and the count is untouched")
end

do -- clearing with Avoid mandatory black flashes on
    reset(); clearToast()
    store.avoid_flashing_ui = true
    UIManager:setDirty(page, "partial")
    tick()
    eq(sentList(), "partial 0,0 1264x1680 | " .. STRIP_FLASH, "the strip still gets the clearing waveform, apart")
    reset(); clearToast()
    store.avoid_flashing_ui = true
    UIManager:setDirty(page, function() return "ui", HIGHLIGHT end)
    tick()
    eq(sentList(), "ui 0,14 1264x86 | " .. STRIP_FLASH, "with a highlight: apart")
end

-- ── Double tap ──────────────────────────────────────
do -- double tap and tap interval
    reset()
    eq(input.disable_double_tap, false, "the page enables double tap")
    input.tap_interval_override = 123
    Bar.start("job")
    eq(input.disable_double_tap, false, "showing the bar leaves double tap on")
    eq(input.tap_interval_override, 123, "and the tap interval")
    -- A dialog without a flag disables it (stock), its close restores the page's.
    local dialog = Widget:new{ name = "dialog" }
    UIManager:show(dialog)
    eq(input.disable_double_tap, true, "control: stock show without a flag disables double tap")
    UIManager:close(dialog)
    eq(input.disable_double_tap, false, "closing the dialog: the page's setting, not the bar's")
    Bar.stop("job")
    eq(input.disable_double_tap, false, "the bar leaves: still on")
    -- Off stays off.
    page.disable_double_tap = true
    reset()
    eq(input.disable_double_tap, true, "a page that disables double tap")
    Bar.start("job")
    eq(input.disable_double_tap, true, "showing the bar leaves it off")
    Bar.stop("job")
    page.disable_double_tap = false
    input.tap_interval_override = nil
end

-- ── CREngine progress ───────────────────────────────────────────────────
local function engineBar(rolling)
    rolling:showEngineProgress(0)
    clock_us = clock_us + 2.1e6
    rolling:showEngineProgress(0.25)
end

do -- engine progress
    reset()
    local rolling = setmetatable({}, { __index = ReaderRolling })
    rolling:showEngineProgress(0)
    eq(#sent, 0, "nothing before stock's 2 s delay")
    clock_us = clock_us + 1e6; rolling:showEngineProgress(0.2)
    eq(#sent, 0, "still nothing at 1 s")
    clock_us = clock_us + 1.1e6; rolling:showEngineProgress(0.25)
    eq(sentList(), "ui 0,0 1264x14", "painted after 2 s, the strip only")
    eq(#ops, 2, "two rectangles straight to the screen"); eq(ops[2][4], 316, "fill 25 %")
    eq(ops[1][3], 0, "on the top edge, not below the header")
    clock_us = clock_us + 0.5e6; rolling:showEngineProgress(0.5)
    eq(#sent, 1, "at most one refresh a second")
    clock_us = clock_us + 0.6e6; rolling:showEngineProgress(0.25)
    eq(#sent, 1, "an unchanged fill is not repainted")
    clock_us = clock_us + 1.1e6; rolling:showEngineProgress(0.75)
    eq(#sent, 2, "a moved fill repaints after a second")
    eq(#stock_calls, 0, "stock's corner bar is never drawn")
    page_paints = 0; forget()
    rolling:showEngineProgress()
    tick()
    eq(#sent, 0, "cleanup waits two passes, out of the engine's own repaint")
    tick()
    eq(page_paints, 1, "every window repaints over the strip")
    eq(sentList(), STRIP_FLASH, "then the clearing waveform on the strip only")
    check(rolling.engine_progress_update_not_before == nil, "the delay restarts next time")
    -- A wait shorter than 2 s never paints and never clears.
    forget()
    rolling:showEngineProgress(0); clock_us = clock_us + 1e6; rolling:showEngineProgress(0.9); rolling:showEngineProgress()
    tick(); tick()
    eq(#sent, 0, "short wait: nothing painted, nothing cleared")
    -- Load error: cleared too.
    engineBar(rolling)
    eq(#sent, 1, "painted before the error")
    forget()
    rolling:handleEngineCallback("OnLoadFileError", "bad file")
    eq(rolling.last_event, "OnLoadFileError", "stock's callback still runs")
    tick(); tick()
    eq(sentList(), STRIP_FLASH, "a load error clears the bar")
    -- Setting off.
    forget()
    store.cre_show_progress = false
    rolling:showEngineProgress(0); clock_us = clock_us + 3e6; rolling:showEngineProgress(0.5)
    eq(#sent, 0, "cre_show_progress = false: no bar")
    store.cre_show_progress = nil
end

do -- engine clearing with other refreshes
    local rolling = setmetatable({}, { __index = ReaderRolling })
    -- The re-render ends and the reader turns to its new page in the same pass.
    reset(); engineBar(rolling); rolling:showEngineProgress(); tick(); forget()
    UIManager:setDirty(page, "partial")
    tick()
    eq(sentList(), "partial 0,0 1264x1680 | " .. STRIP_FLASH, "page refresh unchanged, the strip apart")
    noBigFlash("engine page turn")
    reset(); engineBar(rolling); rolling:showEngineProgress(); tick(); forget()
    UIManager:setDirty(page, function() return "ui", HIGHLIGHT end)
    tick()
    eq(sentList(), "ui 0,14 1264x86 | " .. STRIP_FLASH, "highlight touching the strip: apart")
    reset(); UIManager.refresh_count = UIManager.FULL_REFRESH_COUNT - 2
    engineBar(rolling); rolling:showEngineProgress(); tick(); forget()
    UIManager:setDirty(page, "partial")
    tick()
    eq(sentList(), "full 0,0 1264x1680", "periodic full refresh: the strip rides on it")
    reset(); store.avoid_flashing_ui = true
    engineBar(rolling); rolling:showEngineProgress(); tick(); forget()
    UIManager:setDirty(page, "partial")
    tick()
    eq(sentList(), "partial 0,0 1264x1680 | " .. STRIP_FLASH, "Avoid mandatory black flashes on: the strip apart")
    -- Engine and toast clearing in the same pass: one strip flash.
    reset(); Bar.start("job", 0.5); tick()
    engineBar(rolling); rolling:showEngineProgress(); tick(); forget()
    Bar.stop("job")
    tick()
    eq(sentList(), STRIP_FLASH, "both clear at once: one strip flash")
end

-- ── Into the book-opening card's slot ──────────────────────
local SLOT = { x = 360, y = 925, w = 668, h = 14 }
local SLOT_UI = "ui 360,925 668x14"

do -- fixed reading progress survives blocking engine updates
    reset()
    local rolling = setmetatable({}, { __index = ReaderRolling })
    Bar.setDirectTarget({ x = 360, y = 925, w = 668, h = 14, fixed = true })
    engineBar(rolling)
    eq(#ops, 0, "no paint over reading progress")
    eq(#sent, 0, "no extra refresh")
    rolling:showEngineProgress()
    eq(Bar.directTarget(), nil, "release the fixed slot after loading")
    engineBar(rolling)
    eq(sentList(), "ui 0,0 1264x14", "later engine work uses the top edge")
    rolling:showEngineProgress(); tick(); tick()
end

do -- card target: paints into the slot
    reset()
    local rolling = setmetatable({}, { __index = ReaderRolling })
    Bar.setDirectTarget(SLOT)
    eq(Bar.directTarget().w, 668, "the target is kept")
    rolling:showEngineProgress(0)
    clock_us = clock_us + 1e6; rolling:showEngineProgress(0.2)
    eq(#sent, 0, "the slot stays blank before stock's 2 s delay")
    clock_us = clock_us + 1.1e6; rolling:showEngineProgress(0.25)
    eq(sentList(), SLOT_UI, "after 2 s: the slot alone is refreshed, not the top edge")
    eq(#ops, 2, "track and fill"); eq(ops[1][2], 360, "track at the slot's x"); eq(ops[1][3], 925, "at the slot's y")
    eq(ops[1][4], 668, "track as wide as the slot"); eq(ops[1][5], 14, "and as tall")
    eq(ops[2][4], 167, "fill 25 % of the slot's width")
    check(not Bar.directPainted(), "nothing for clearDirect to clear")
    clock_us = clock_us + 0.5e6; rolling:showEngineProgress(0.5)
    eq(#sent, 1, "still at most one refresh a second")
    clock_us = clock_us + 0.6e6; rolling:showEngineProgress(0.5)
    eq(#sent, 2, "the next second moves the fill")
    page_paints = 0; forget()
    rolling:showEngineProgress()
    tick(); tick(); tick()
    eq(#sent, 0, "done: no strip flash and no \"all\" repaint (the reader's full covers the card)")
    eq(page_paints, 0, "no window repaints for it")
    eq(Bar.directTarget(), nil, "the target is dropped at the cleanup")
    -- A later re-render of the same book goes to the top edge again.
    ops = {}; forget()
    engineBar(rolling)
    eq(sentList(), "ui 0,0 1264x14", "after the cleanup: the top edge")
    rolling:showEngineProgress(); tick(); tick()
end

do -- card target: night and grayscale
    reset()
    local rolling = setmetatable({}, { __index = ReaderRolling })
    screen.night_mode = true
    Bar.setDirectTarget(SLOT)
    engineBar(rolling)
    eq(rgb(ops[2][6]), "E89CBC", "night: the fill keeps the accent by complement, as the top edge")
    eq(rgb(ops[1][6]), "E1E8E4", "the track inverts with the card")
    rolling:showEngineProgress()
    reset()
    size.color = false
    Bar.setDirectTarget(SLOT)
    engineBar(rolling)
    eq(ops[1][1], "gray", "grayscale: the luma")
    rolling:showEngineProgress()
end

do -- card target: lifecycle
    local rolling = setmetatable({}, { __index = ReaderRolling })
    -- A load error drops it.
    reset(); Bar.setDirectTarget(SLOT)
    rolling:handleEngineCallback("OnLoadFileError", "bad file")
    eq(Bar.directTarget(), nil, "a load error drops the target")
    -- The reader ready drops it (a partial re-render after it uses the top edge).
    reset(); Bar.setDirectTarget(SLOT)
    rolling:onReaderReady()
    eq(Bar.directTarget(), nil, "ReaderReady drops the target")
    -- The reader's close drops it, so the cache save's unfill never lands in a card.
    reset(); Bar.setDirectTarget(SLOT)
    ReaderUI:onClose()
    ui_closed = 0
    eq(Bar.directTarget(), nil, "the reader's close drops the target")
    forget()
    rolling:showEngineProgress(1); clock_us = clock_us + 2.1e6; rolling:showEngineProgress(0.6)
    eq(sentList(), "ui 0,0 1264x14", "the cache save's unfill uses the top edge")
    rolling:showEngineProgress(); tick(); tick()
    -- cre_show_progress = false: nothing painted, and the cleanup still drops it.
    reset(); store.cre_show_progress = false; Bar.setDirectTarget(SLOT)
    rolling:showEngineProgress(0); clock_us = clock_us + 3e6; rolling:showEngineProgress(0.5)
    eq(#sent, 0, "bar off: the slot stays blank")
    rolling:showEngineProgress()
    eq(Bar.directTarget(), nil, "bar off: the cleanup still drops the target")
    store.cre_show_progress = nil
    -- A degenerate rectangle is no target.
    Bar.setDirectTarget({ x = 0, y = 0, w = 0, h = 14 })
    eq(Bar.directTarget(), nil, "an empty rectangle is ignored")
    eq(Bar.paintTarget(0.5), false, "paintTarget without a target paints nothing")
end

-- ── Reader close ────────────────────────────────────────────────────────
do -- reader close
    reset()
    Bar.start("audiobook"); tick()
    eq(ReaderUI:onClose(), "closed", "the reader's own close still runs")
    eq(ui_closed, 1, "once")
    eq(#UIManager._window_stack, 1, "the bar is gone before Home shows")
    forget()
    tick(); tick()
    for _, r in ipairs(sent) do check(r.mode ~= "FlashUI", "no clearing flash: the next screen repaints in full, got " .. fmt(r)) end
end

T.finish()
