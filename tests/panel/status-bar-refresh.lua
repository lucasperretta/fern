-- run-host:
-- covers: patches/KoboBatteryIcon.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/kobo-status-bar.lua
-- covers: patches/2-fern-home-progress.lua
-- tier: everyday
-- What the Kobo's display driver is asked for when the time or another mark in the status bar changes. The status
-- bar's own updates on Home in Light mode go out without dithering. A clock or Bluetooth change can shrink to
-- the changed ink. An update shared with ribbons keeps strong color and dithering in partial mode.
-- Here KOReader's own UI manager and its own Kobo framebuffer code run, and only the driver is
-- replaced. "stock" below: the same status bar without Fern's part, for the comparison.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local ffi = require("ffi")
local BATTERY, CLOCK = 2, 5

-- Stock's framebuffer code for this Kobo, on the test's screen. asked: every update sent to the driver.
local asked = {}
local function koboDriver(k)
    package.loaded["ffi/framebuffer_linux"] = require("ffi/framebuffer"):extend{ init = function() end }
    local file = assert(io.open(T.stock() .. "/ffi/framebuffer_mxcfb.lua"))
    local source = file:read("*a")
    file:close()
    local found
    source, found = source:gsub("local C = ffi%.C\n", "local C = ...\n", 1)
    eq(found, 1, "stock's framebuffer code names the C library once")
    local C = setmetatable({ ioctl = function(_, command, data)
        if command == ffi.C.HWTCON_SEND_UPDATE then
            local r = data.update_region
            asked[#asked + 1] = { x = r.left, y = r.top, w = r.width, h = r.height, waveform = data.waveform_mode,
                full = data.update_mode, flags = data.flags, dither = data.dither_mode }
        end
        return 0
    end }, { __index = function(_, name) return ffi.C[name] end })
    local class = assert(loadstring(source, "@framebuffer_mxcfb.lua"))(C)
    local kobo = setmetatable({ device = k.device, fd = 3, fb_bpp = 32, debug = function() end,
        getMxcWaitForBypass = function() return false end, noCFAPostProcess = function() return false end }, { __index = class })
    class.init(kobo)
    kobo.mech_poweron = function() end -- it writes to a file of the Kobo's kernel
    for _, from in ipairs({ class, kobo }) do
        for name, value in pairs(from) do
            if name ~= "init" and name ~= "device" then k.screen[name] = value end
        end
    end
end

-- One Home or book with the status bar on it. stock(on) takes Fern's part out or puts it back. change(time) sets the time, lets a minute tick pass and gives
-- the updates the driver was asked for.
local function scene(options)
    local settings = { twelve_hour_clock = options.twelve, night_mode = options.night, color_rendering = options.color }
    for key, value in pairs(options.saved or {}) do settings[key] = value end
    local k = T.koreader({ ui = "stock", settings = settings })
    if options.model then k.device.model = options.model end
    koboDriver(k)
    local bar = T.use("status-bar")
    if options.break_stock then options.break_stock(k.screen) end
    local s = { k = k, bar = bar, manager = k.ui.manager }
    local own = T.upvalue(bar.StatusBar.sendTurn, "calmUpdate")
    function s.stock(on) T.upvalue(bar.StatusBar.sendTurn, "calmUpdate", on and function() end or own) end
    s.stock(options.stock)
    s.manager.FULL_REFRESH_COUNT = 0
    bar.clock.day, bar.clock.twelve = options.from, options.from
    s.status = bar.open(options.reader)
    s.status.width = options.bar_width or s.status.width
    bar.window.dithered = options.dithered ~= false or nil
    bar.window.paintTo = function(_, bb)
        bb:paintRect(0, 0, bb:getWidth(), s.status.dimen.h, require("ffi/blitbuffer").COLOR_WHITE)
        s.status:paintTo(bb, 0, 0)
    end
    function s.repaint(before) -- before: what asks for it
        for i = #asked, 1, -1 do asked[i] = nil end
        if before then before() end
        s.manager:forceRePaint()
        local sent = {}
        for i, one in ipairs(asked) do sent[i] = one end
        return sent
    end
    function s.full()
        s.manager:setDirty(bar.window, "full")
        return s.repaint()
    end
    function s.change(time, before)
        bar.clock.day, bar.clock.twelve = time, time
        if before then before() end
        s.status:refresh(true, true)
        return s.repaint()
    end
    s.full()
    return s
end
local function area(one) return ("%d,%d %dx%d"):format(one.x, one.y, one.w, one.h) end
local function same(a, b, message) -- two lists of updates
    eq(#a, #b, message .. ": the number of updates")
    for i, one in ipairs(a) do
        for name, value in pairs(one) do eq(b[i] and b[i][name], value, message .. ", update " .. i .. ": " .. name) end
    end
end

local AUTO, PARTIAL, DITHER, STRONG
local function byKOReader(one) return one.flags == DITHER + STRONG and one.dither ~= 0 end
local function calm(one) return one.flags == STRONG and one.dither == 0 end
-- ── The clock's own update on Home in Light mode ────────────────────────
for _, case in ipairs({
    { "9:59 PM", "10:00 PM", true }, { "12:59 PM", "1:00 PM", true }, { "11:59 AM", "12:00 PM", true, 2 },
    { "9:59", "10:00" }, { "23:59", "0:00" }, { "19:42", "19:43" },
}) do
    local from, to, twelve, count = case[1], case[2], case[3], case[4] or 1
    local name = from .. " to " .. to
    local s = scene{ from = from, twelve = twelve, stock = true }
    AUTO, PARTIAL = ffi.C.HWTCON_WAVEFORM_MODE_AUTO, ffi.C.UPDATE_MODE_PARTIAL
    DITHER, STRONG = ffi.C.HWTCON_FLAG_USE_DITHERING, ffi.C.HWTCON_FLAG_CFA_EINK_G2
    local before = s.k.screen.bb:copy()
    local stock = s.change(to)
    eq(#stock, count, name .. ", stock: the number of updates")
    for _, one in ipairs(stock) do
        check(one.flags == DITHER + STRONG and one.dither ~= 0 and one.waveform == AUTO and one.full == PARTIAL,
            name .. ", stock: dithered with strong color, as KOReader sends it")
    end
    local stock_after = s.k.screen.bb:copy()
    s.change(from); s.full()
    s.stock(false)
    local sent = s.change(to)
    eq(#sent, count, name .. ": the number of updates")
    for i, one in ipairs(sent) do
        local old = stock[i]
        check(one.x >= old.x and one.y >= old.y and one.x + one.w <= old.x + old.w and one.y + one.h <= old.y + old.h,
            name .. ": the update stays inside the old area")
        check(one.waveform == AUTO and one.full == PARTIAL, name .. ": the waveform, and no flash")
        eq(one.flags, STRONG, name .. ": strong color without dithering")
        eq(one.dither, 0, name .. ": no dithering method")
    end
    -- The old time is gone: what lies outside the asked areas is the same in both pictures.
    local after = s.k.screen.bb
    for _, one in ipairs(sent) do before:blitFrom(after, one.x, one.y, one.x, one.y, one.w, one.h) end
    local size = after.stride * after:getHeight()
    eq(ffi.C.memcmp(before.data, after.data, size), 0, name .. ": nothing of the old time stays")
    eq(ffi.C.memcmp(stock_after.data, after.data, size), 0, name .. ": the picture is the one stock sends")
    before:free(); stock_after:free()
    -- The next update of something else is as it was.
    s.manager:setDirty(s.bar.window, "ui", require("ui/geometry"):new{ x = 96, y = 640, w = 64, h = 64 })
    local other = s.repaint()
    check(#other == 1 and other[1].flags == DITHER + STRONG and other[1].dither ~= 0, name .. ": another update is unchanged")
end

-- The last digit has a different right bearing but the same advance.
do
    local s = scene{ from = "10:20 AM", twelve = true }
    local text = s.bar.widgets.TextWidget
    local paint = text.paintTo
    function text:paintTo(bb, x, y)
        paint(self, bb, x, y)
        if self.text == "10:21" then
            local size = self:getSize()
            bb:paintRect(x + size.w - 2, y + math.floor(size.h * 0.3), 2, math.floor(self.face.size * 0.5),
                require("ffi/blitbuffer").COLOR_WHITE)
        end
    end
    local origin = s.status.slots[CLOCK].label_x
    local sent = s.change("10:21 AM")
    text.paintTo = paint
    eq(s.status.slots[CLOCK].label_x, origin, "the unchanged digits stay put")
    local one = sent[1]
    check(#sent == 1 and calm(one) and one.waveform == AUTO and one.full == PARTIAL,
        "one partial clock update in strong color without dithering")
    check(one.x >= 624 and one.w <= 32 and one.x + one.w >= 661, "only the changed stroke and driver alignment")
end

-- A failed optimization must still send the entire original clock rectangle, once.
do
    local function clock(stock) return scene{ from = "9:59 AM", twelve = true, stock = stock } end
    local normal = clock(true).change("10:00 AM")
    local trimmed = clock(false).change("10:00 AM")
    check(trimmed[1].w < normal[1].w, "the test exercises a smaller clock rectangle")
    for _, failure in ipairs({ "copy", "comparison", "send" }) do
        local s = clock(false)
        local screen = s.k.screen
        local original, send = screen.refreshUIImp, screen.mech_refresh
        local update = T.upvalue(s.bar.StatusBar.sendTurn, "calmUpdate")
        local function fail() error("failed " .. failure) end
        local copy = T.upvalue(update, "takeSquare")
        if failure == "send" then
            screen.mech_refresh = function(fb, ...)
                if fb ~= screen then fail() end
                return send(fb, ...)
            end
        elseif failure == "copy" then
            T.upvalue(update, "takeSquare", fail)
        else
            T.upvalue(update, "takeSquare", function() return { getPixel = fail, free = function() end } end)
        end
        local ok, sent = pcall(s.change, "10:00 AM")
        T.upvalue(update, "takeSquare", copy)
        screen.mech_refresh = send
        check(ok, failure .. " does not interrupt the minute change")
        if ok then same(normal, sent, failure .. ": stock area and flags") end
        s.k.ui.tick()
        eq(screen.refreshUIImp, original, failure .. ": the screen gets its function back")
    end
end

-- ── After an update without dithering, as a notice's ────────────────────
do
    local s = scene{ from = "10:21 PM", twelve = true, stock = true }
    s.k.screen:refreshUI(320, 640, 320, 160, false)
    eq(s.change("10:22 PM")[1].flags, DITHER, "stock, after a notice: KOReader leaves the strong color out")
    s.stock(false)
    s.k.screen:refreshUI(320, 640, 320, 160, false)
    eq(s.change("10:23 PM")[1].flags, STRONG, "after a notice: the clock keeps its strong color")
    s.manager:setDirty(s.bar.window, "ui", require("ui/geometry"):new{ x = 96, y = 640, w = 64, h = 64 })
    eq(s.repaint()[1].flags, DITHER, "after a notice: another update still has the color KOReader gives it")
end

-- ── What stays as KOReader sends it ─────────────────────────────────────
local function untouched(name, options, before)
    options.from = options.from or "19:42"
    local sent = {}
    for i, stock in ipairs({ true, false }) do
        options.stock = stock
        local s = scene(options)
        sent[i] = s.change(options.to or "19:43", before and function() before(s) end)
        check(#sent[i] > 0, name .. ": something was updated")
    end
    same(sent[1], sent[2], name)
    return sent[2]
end
untouched("Night mode", { night = true })
untouched("a book", { reader = true })
untouched("a screen that asks for no dithering", { dithered = false })
untouched("color turned off", { color = false })
local joined = untouched("another update over the clock in the same repaint", {}, function(s)
    s.manager:setDirty(s.bar.window, "ui", require("ui/geometry"):new{ x = 600, y = 40, w = 300, h = 300 })
end)
eq(#joined, 1, "KOReader joins the two into one update")
untouched("another Kobo", { model = "Kobo_spaColour" })
do -- From 24-hour time to AM/PM: the time and its suffix share a rectangle, and both are the clock's.
    local s = scene{ from = "19:42" }
    s.k.settings.twelve_hour_clock = true
    local sent = s.change("7:42 PM")
    check(#sent == 1 and calm(sent[1]), "the time and AM/PM in one rectangle: one update without dithering")
end

-- ── The other marks on Home ─────────────────────────────────────────────
local Geom = require("ui/geometry")
local function sign() return package.loaded.kobo_status_sign end
local function radios(s, wifi, bluetooth)
    s.bar.radios.wifi, s.bar.radios.bluetooth = wifi, bluetooth
    s.status:refreshRadios(true)
end
-- A full-screen list can have a small window above it. Only the list covers Home.
do
    local function picture(s)
        local bb = s.k.screen.bb
        return ffi.string(bb.data, bb.stride * s.status.dimen.h)
    end
    local s = scene{ from = "19:42" }
    local list = { covers_fullscreen = true, paintTo = function() end, handleEvent = function() end }
    local popup = { paintTo = function() end, handleEvent = function() end }
    s.manager:show(list)
    s.manager:show(popup)
    s.repaint()
    local count = 0
    for minute = 0, 59 do
        count = count + #s.change(("20:%02d"):format(minute))
    end
    eq(count, 0, "no driver updates for an hour of covered clock ticks")
    eq(#s.repaint(function() radios(s, "off", "connected") end), 0, "covered radio marks")
    s.manager:close(popup)
    s.manager:close(list)
    s.repaint()
    local returned = picture(s)
    s.manager:show(popup)
    s.repaint()
    eq(#s.change("21:00"), 1, "the minute still changes behind a small window")
    local visible = scene{ from = "20:59" }
    radios(visible, "off", "connected")
    visible.full()
    check(returned == picture(visible), "first uncovered paint matches the visible clock and radios")
end
local function working() return true end
local function beginSync(s)
    if s.status.reader then s.finish = sign().turnBook(working) else sign().turn(working) end
end
local function endSync(s)
    if s.finish then s.finish() else sign().turn() end
end
-- { name, area as sent, what asks for it [, what comes before] }
local ITEMS = {
    { "the battery's level", "0,0 208x128", function(s) s.bar.power.level = 41; s.status:refresh(true) end },
    { "the battery, charging", "0,0 208x128", function(s) s.bar.power.charging = true; s.status:onCharging() end },
    { "the battery's style", "0,0 208x128", function(s)
        s.k.settings.kobo_battery_style = "icon"
        s.manager:setDirty(s.bar.window)
    end },
    { "Wi-Fi", "192,0 144x128", function(s) radios(s, "off", "idle") end },
    { "Wi-Fi and Bluetooth together", "192,0 240x128", function(s) radios(s, "off", "connected") end },
    { "rotation", "944,0 144x128", function(s) s.k.settings.input_lock_gsensor = true; s.status:refresh(true) end },
    { "a status sign", "736,32 64x64", function() sign().show{ kind = "timer" } end },
    { "a status sign that goes", "736,32 64x64", function() sign().clear() end,
        function() sign().show{ kind = "timer" } end },
    { "a status sign in words", "752,0 112x128", function() sign().show{ text = "Words" } end },
    { "the first picture of the turning Sync icon", "736,32 64x64", beginSync },
    { "the turning Sync icon beside a window on the bar", "736,32 64x64", beginSync, function(s)
        s.manager:show({ dimen = Geom:new{ x = 900, y = 10, w = 50, h = 50 }, handleEvent = function() end,
            paintTo = function(_, bb) bb:paintRect(900, 10, 50, 50, require("ffi/blitbuffer").COLOR_BLACK) end })
        s.manager:setDirty(s.bar.window, "ui")
    end },
    { "the next picture of the turning Sync icon", "736,32 64x64", function(s) s.k.ui.advance(0.4) end,
        beginSync },
    { "the turning Sync icon that goes", "736,32 64x64", endSync, beginSync },
}
local function item(case, options)
    local s = scene(options)
    s.k.device.input.gesture_detector = { contact_count = 0 }
    if options.notice then s.k.screen:refreshUI(320, 640, 320, 160, false) end
    if case[4] then s.repaint(function() case[4](s) end); s.k.ui.tick() end
    local old = s.k.screen.bb:copy()
    local own = s.k.screen.refreshUIImp
    local sent = s.repaint(function() case[3](s) end)
    s.k.ui.tick()
    eq(s.k.screen.refreshUIImp, own, case[1] .. ": KOReader has its function back")
    local bb = s.k.screen.bb
    local size = bb.stride * 200 -- the status bar and what its updates reach below it
    local shown = ffi.string(bb.data, size)
    for _, one in ipairs(sent) do old:blitFrom(bb, one.x, one.y, one.x, one.y, one.w, one.h) end
    check(ffi.string(old.data, size) == shown, case[1] .. ": nothing of the old picture stays")
    old:free()
    return sent, shown
end
for _, case in ipairs(ITEMS) do
    local name = case[1]
    local stock, before = item(case, { from = "19:42", stock = true })
    local sent, after = item(case, { from = "19:42" })
    check(#stock == 1 and #sent == 1, name .. ": one update")
    eq(area(stock[1]), case[2], name .. ", stock: the area")
    check(byKOReader(stock[1]) and stock[1].waveform == AUTO and stock[1].full == PARTIAL, name .. ", stock: as KOReader sends it")
    eq(area(sent[1]), case[2], name .. ": the area")
    check(calm(sent[1]) and sent[1].waveform == AUTO and sent[1].full == PARTIAL, name .. ": only the dithering is gone")
    check(before == after, name .. ": the same picture")
    eq(item(case, { from = "19:42", notice = true, stock = true })[1].flags, DITHER, name .. ", stock, after a notice: the color is weak")
    check(calm(item(case, { from = "19:42", notice = true })[1]), name .. ", after a notice: it is strong")
    local night = item(case, { from = "19:42", night = true, stock = true })
    same(night, item(case, { from = "19:42", night = true }), name .. ", Night mode")
    if case[1]:find("turning") then
        local update = item(case, { from = "19:42", reader = true })
        check(#update == 1 and update[1].w <= 96 and update[1].h <= 96, name .. " in a book")
    else
        same(item(case, { from = "19:42", reader = true, stock = true }), item(case, { from = "19:42", reader = true }),
            name .. ", in a book")
    end
end

-- A completed request cannot stop a later request with the same owner.
do
    local s = scene{ from = "19:42", reader = true }
    s.k.device.input.gesture_detector = {contact_count=0}
    local api = sign()
    check(not api.book_turn)
    local done = api.turnBook(working)
    local finish = api.turnBook(working)
    done()
    check(api.book_turn and not api.turning)
    finish()
    check(not api.book_turn)
    api.turnBook(function() return false end)
    s.k.ui.advance(0.4)
    check(not api.book_turn, "the next picture checks that the request is still running")
end

-- KOReader maps the regional full request in phase9/d to this driver call.
do
    for _, case in ipairs({
        { "notice", true, Geom:new{ x = 550, y = 770, w = 164, h = 105 }, "544,768 176x112", ffi.C.HWTCON_WAVEFORM_MODE_GCC16 },
    }) do
        local s = scene{ from = "19:42", dithered = case[2] }
        local sent = s.repaint(function() s.manager:setDirty(s.bar.window, "full", case[3]) end)
        check(#sent == 1 and sent[1].waveform == case[5] and sent[1].full == ffi.C.UPDATE_MODE_FULL,
            case[1] .. ": one clearing update")
        eq(area(sent[1]), case[4], case[1] .. ": only its aligned rectangle")
    end
end

-- The Bluetooth mark alone on a clear Home and together with ribbons.
local function colorRefresh(stock, window_open, no_flashes, folder, late, deferred)
    local s = scene{ from = "19:42", stock = stock }
    package.loaded.kobo_reader_chrome = { homePath = function() return "/library" end }
    package.loaded.userpatch = {} -- the covers' part of that patch isn't needed
    T.patch("2-fern-home-progress")
    s.bar.window.file_chooser = { name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true,
        path = folder or "/library" }
    s.k.settings.avoid_flashing_ui = no_flashes
    if window_open then
        s.manager:show({ dimen = Geom:new{ x = 300, y = 200, w = 600, h = 300 }, paintTo = function() end,
            handleEvent = function() end })
        s.full()
    end
    local function ribbon()
        package.loaded.fern_home_progress.queueHomeColorRefresh(s.bar.window.file_chooser, s.bar.window,
            function() return Geom:new{ x = 52, y = 152, w = 1160, h = 1330 } end)
    end
    if late then s.k.screen:refreshUI(320, 640, 320, 160, false) end -- stock drops the strong color flag
    local function change(state)
        local before = s.k.screen.bb:copy()
        local function other()
            local region = Geom:new{ x = 0, y = 1400, w = 300, h = 200 }
            if deferred then s.manager:setDirty(s.bar.window, function() return "ui", region end)
            else s.manager:setDirty(s.bar.window, "ui", region) end
        end
        local original = s.k.screen.refreshPartialImp
        local sent = s.repaint(function()
            local requests = { B = function() radios(s, "connected", state) end, R = ribbon, H = other }
            for request in (late or "B"):gmatch(".") do requests[request]() end
        end)
        s.k.ui.tick()
        eq(s.k.screen.refreshPartialImp, original, "the color refresh function is restored")
        eq(#sent, 1, "the Bluetooth mark: one update")
        local one = sent[1]
        if late and #late == 3 then
            eq(area(one), "0,0 1216x1600", "the third request extends the update")
            check(byKOReader(one), late .. ": the larger update keeps strong color and dithering")
            check(one.waveform == ffi.C.HWTCON_WAVEFORM_MODE_GLRC16 and one.full == ffi.C.UPDATE_MODE_FULL,
                late .. ": a larger merge keeps Home's color waveform")
        elseif late then
            eq(area(one), "48,0 1168x1488", "the Bluetooth mark and the ribbons together")
        elseif stock or window_open or no_flashes or folder then
            eq(area(one), "320,0 112x128", "the Bluetooth mark: its area")
        else
            check(one.waveform == AUTO and one.full == PARTIAL and calm(one), state .. ": one partial update in strong color")
            check(one.w <= 80 and one.h <= 80, state .. ": only the changed mark")
            local after = s.k.screen.bb
            before:blitFrom(after, one.x, one.y, one.x, one.y, one.w, one.h)
            eq(ffi.C.memcmp(before.data, after.data, after.stride * after:getHeight()), 0, state .. ": no missed pixels")
        end
        before:free()
        return sent
    end
    if not (stock or window_open or no_flashes or folder or late) then
        change("off")
        change("idle")
    end
    return change("connected")
end
do
    colorRefresh()
    for _, order in ipairs({ "RB", "BR" }) do
        local one = colorRefresh(false, nil, nil, nil, order)[1]
        check(one.waveform == AUTO and one.full == PARTIAL and byKOReader(one),
            "the Bluetooth mark with ribbons " .. order .. ": one partial update with strong color and dithering")
    end
    for _, order in ipairs({ "BRH", "BHR", "RBH", "RHB", "HBR", "HRB" }) do
        colorRefresh(false, nil, nil, nil, order, false)
        colorRefresh(false, nil, nil, nil, order, true)
    end
    -- Where it gets no color refresh, its update is an ordinary one.
    for where, options in pairs({ ["with a window open"] = { true }, ["black flashes avoided"] = { false, true },
            ["outside Home"] = { false, nil, "/elsewhere" } }) do
        check(byKOReader(colorRefresh(true, unpack(options, 1, 3))[1]), "the Bluetooth mark, " .. where .. ", stock: as KOReader sends it")
        check(calm(colorRefresh(false, unpack(options, 1, 3))[1]), "the Bluetooth mark, " .. where .. ": without dithering")
    end
end

-- Two marks at once.
local function together(name, count, act, options)
    options = options or {}
    options.from = options.from or "19:42"
    local result = {}
    for i, stock in ipairs({ true, false }) do
        options.stock = stock
        local s = scene(options)
        s.k.device.input.gesture_detector = { contact_count = 0 }
        if options.first then s.repaint(function() options.first(s) end); s.k.ui.tick() end
        local own = s.k.screen.refreshUIImp
        result[i] = s.repaint(function() act(s) end)
        s.k.ui.tick()
        eq(s.k.screen.refreshUIImp, own, name .. ": KOReader has its function back")
        eq(#result[i], count, name .. ": the number of updates")
        for n, one in ipairs(result[i]) do
            eq(area(one), area(result[1][n]), name .. ": the area of update " .. n)
            check((stock and byKOReader or calm)(one), name .. (stock and ", stock" or "") .. ": update " .. n)
        end
    end
end
local function minute(s) s.bar.clock.day = "19:43"; s.status:refresh(true, true) end
together("the battery and the clock", 2, function(s) s.bar.power.level = 41; minute(s) end)
together("the battery, the radios and the clock", 2, function(s)
    s.bar.power.level = 41
    s.bar.radios.wifi, s.bar.radios.bluetooth = "off", "off"
    minute(s)
end)
-- On this narrower bar the Bluetooth mark and the clock share a rectangle.
together("the Bluetooth mark and the clock in one rectangle", 1, function(s)
    s.bar.radios.bluetooth = "off"
    minute(s)
end, { bar_width = 960 })
together("the clock while the Sync icon turns", 2, function(s) s.k.ui.advance(0.4); minute(s) end,
    { first = function() sign().turn(working) end })
together("a sign that comes while the clock changes", 2, function(s) sign().show{ kind = "timer" }; minute(s) end)
-- Another window's update that touches the battery's area, and one that lies inside it (the known limit).
joined = untouched("another update over the battery in the same repaint", { to = "19:42" }, function(s)
    s.bar.power.level = 41
    s.manager:setDirty(s.bar.window, "ui", Geom:new{ x = 100, y = 40, w = 300, h = 300 })
end)
eq(#joined, 1, "KOReader joins that with the battery's")
do
    local s = scene{ from = "19:42" }
    local sent = s.repaint(function()
        s.bar.power.level = 41
        s.status:refresh(true)
        s.manager:setDirty(s.bar.window, "ui", Geom:new{ x = 100, y = 40, w = 20, h = 20 })
    end)
    check(#sent == 1 and calm(sent[1]), "an update inside the battery's area goes out with it")
end

-- ── An update asked for between a repaint and the tick after it ─────────
-- KOReader's own loop: the due tasks, then the repaint, until no new task is planned; then once more 2 ms later,
-- for what falls due while it waits. A paint takes `ms`.
local function loop(s, ms)
    for i = #asked, 1, -1 do asked[i] = nil end
    local paint = s.bar.window.paintTo
    s.bar.window.paintTo = function(...) paint(...); s.k.clock = s.k.clock + ms * 1000 end
    for _ = 1, 2 do
        repeat
            s.manager:_checkTasks()
            s.manager:_repaint()
        until not s.manager._task_queue_dirty
        s.k.clock = s.k.clock + 2000
    end
    s.bar.window.paintTo = paint
    local sent = {}
    for i, one in ipairs(asked) do sent[i] = one end
    return sent
end
-- After a wake the first picture shows the radios as last seen, and 1 ms later they are asked.
local function wake(ms, stock, night)
    local s = scene{ from = "19:42", night = night, stock = stock }
    s.status.popups.status = function(_, known) return known and { wifi = "connected", bluetooth = "idle" } or s.bar.radios end
    s.status:onSuspend()
    s.k.clock = s.k.clock + 60 * 1000000
    s.bar.clock.day, s.bar.radios = "19:43", { wifi = "off", bluetooth = "connected" }
    local own = s.k.screen.refreshUIImp
    s.status:onResume()
    local sent = loop(s, ms)
    eq(s.k.screen.refreshUIImp, own, "a wake, a paint of " .. ms .. " ms: KOReader has its function back")
    return sent
end
for _, ms in ipairs({ 0, 20, 120 }) do
    local name = "a wake, a paint of " .. ms .. " ms"
    local stock, sent = wake(ms, true), wake(ms)
    check(#stock == 2 and #sent == 2, name .. ": the time, then the radios")
    for i, one in ipairs(stock) do
        check(byKOReader(one), name .. ", stock: update " .. i .. " as KOReader sends it")
        eq(area(sent[i]), area(one), name .. ": the area of update " .. i)
        check(calm(sent[i]), name .. ": update " .. i .. " without dithering")
    end
    same(wake(ms, true, true), wake(ms, false, true), name .. ", Night mode")
end
-- The same for any mark, also after an update that KOReader joined with another, and with an error in its own.
for _, case in ipairs({ { "a mark" }, { "a mark after a joined update", joined = true }, { "a mark with an error", fails = true } }) do
    local name, s = case[1] .. " between a repaint and the tick", scene{ from = "19:42" }
    local screen = s.k.screen
    local own = screen.refreshUIImp
    s.change("19:43", case.joined and function()
        s.manager:setDirty(s.bar.window, "ui", Geom:new{ x = 600, y = 40, w = 300, h = 300 })
    end)
    s.bar.power.level = 41
    s.status:refresh(true)
    s.k.ui.tick()
    check(screen.refreshUIImp ~= own, name .. ": Fern's function stays while the update waits")
    local send = screen.mech_refresh
    if case.fails then
        screen.mech_refresh = function(fb, ...)
            if fb ~= screen then error("another framebuffer") end
            return send(fb, ...)
        end
    end
    local sent = s.repaint()
    check(#sent == 1 and (case.fails and byKOReader or calm)(sent[1]), name .. ": how it was sent")
    s.k.ui.tick()
    eq(screen.refreshUIImp, own, name .. ": KOReader has its function back")
    screen.mech_refresh = send
    s.stock(true)
    s.bar.power.level = 40
    check(byKOReader(s.repaint(function() s.status:refresh(true) end)[1]), name .. ": nothing waits for the next one")
end

-- ── Nothing is left behind ──────────────────────────────────────────────
-- The clock's own area asked for by someone else, as the update sent it.
local function again(s)
    local clock = s.status.slots[CLOCK].ink_region
    s.manager:setDirty(s.bar.window, "ui", require("ui/geometry"):new{ x = clock.x, y = clock.y, w = clock.w, h = clock.h })
    return s.repaint()
end
do
    local s = scene{ from = "19:42" }
    local screen = s.k.screen
    local stock = screen.refreshUIImp
    check(calm(s.change("19:43")[1]), "the clock's update is without dithering")
    check(byKOReader(again(s)[1]), "right after it, the same area for someone else is unchanged")
    s.k.ui.tick()
    eq(screen.refreshUIImp, stock, "after the repaint KOReader has its function back")

    -- An update that KOReader joined with the clock's leaves nothing waiting.
    s.change("19:44", function()
        s.manager:setDirty(s.bar.window, "ui", require("ui/geometry"):new{ x = 600, y = 40, w = 300, h = 300 })
    end)
    s.k.ui.tick()
    eq(screen.refreshUIImp, stock, "after a joined update KOReader has its function back")
    check(byKOReader(again(s)[1]), "after a joined update the clock's area is unchanged for someone else")

    -- Someone else takes KOReader's function while Fern's is there: theirs stays, and nothing waits in Fern's.
    local fern, seen, theirs
    s.change("19:45", function()
        s.manager:setDirty(s.bar.window, "ui", require("ui/geometry"):new{ x = 600, y = 40, w = 300, h = 300 })
        s.manager:setDirty(s.bar.window, function()
            fern, seen = screen.refreshUIImp, 0
            theirs = function(...) seen = seen + 1; return fern(...) end
            screen.refreshUIImp = theirs
        end)
    end)
    check(fern ~= stock and seen == 1, "both functions are in place during the repaint")
    s.k.ui.tick()
    eq(screen.refreshUIImp, theirs, "another function in that place stays")
    check(byKOReader(again(s)[1]), "nothing waits behind it")
    check(calm(s.change("19:46")[1]) and seen == 3, "the next clock update goes through both, once")
    screen.refreshUIImp = fern
    s.k.ui.tick()
    eq(screen.refreshUIImp, stock, "once Fern's is on top again, KOReader gets its function back")

    -- The repaint can come later than the next tick.
    s.bar.clock.day = "19:47"
    s.status:refresh(true, true)
    s.k.ui.tick()
    check(calm(s.repaint()[1]), "a tick before the repaint takes nothing away")
end

-- ── A KOReader that works differently ───────────────────────────────────
untouched("no color strength to ask for", { break_stock = function(screen) screen.CFA_PROCESSING_FLAG = 0 end })
-- What KOReader's code does with the status bar's update; after one such answer all of them are KOReader's.
for _, case in ipairs({
    { "an error before the driver is asked", function() error("another framebuffer") end, byKOReader },
    { "no error, and the driver is not asked", function(_, data)
        data.flags, data.dither_mode, data.update_mode = STRONG, 0, PARTIAL
    end, byKOReader },
    { "an error after the driver was asked", function(send) send(); error("after the update") end, calm },
}) do
    local name, answer, first = case[1], case[2], case[3]
    local s = scene{ from = "11:59 AM", twelve = true }
    local screen = s.k.screen
    local own, stock, tries = screen.refreshUIImp, screen.mech_refresh, 0
    screen.mech_refresh = function(fb, ...)
        if fb == screen then return stock(fb, ...) end
        tries = tries + 1
        local rest = table.pack(...)
        return answer(function() stock(fb, unpack(rest, 1, rest.n)) end, fb.update_data)
    end
    local sent = s.change("12:00 PM")
    eq(#sent, 2, name .. ": the time and AM/PM are each updated once")
    check(first(sent[1]), name .. ": how the time was sent")
    check(byKOReader(sent[2]), name .. ": AM/PM goes KOReader's way")
    eq(screen.refreshUIImp, own, name .. ": KOReader has its function back")
    sent = s.change("12:01 PM")
    check(#sent == 1 and byKOReader(sent[1]) and tries == 1, name .. ": and so does everything after it")
end

-- ── What was saved for its former switch ────────────────────────────────
for _, value in ipairs({ true, false }) do
    local s = scene{ from = "19:42", saved = { fern_clock_calm_trial = value } }
    eq(s.k.settings.fern_clock_calm_trial, nil, "goes at the start: " .. tostring(value))
    check(calm(s.change("19:43")[1]), "and changes nothing: " .. tostring(value))
end

T.finish()
