-- The status bar without the rest of the screen: it paints on stock's blitter, over a window that is shown.
--   T.koreader(options)   first; the bar is as wide as its screen
--   local bar = T.use("status-bar")
--   bar.open(reader)      a new status bar in a book (true) or at Home, its window shown in place of the last one
--   bar.hide()            its window is no longer shown
--   bar.frame(status)     a new picture of the bar; free it
--   bar.stale(a, b)       pixels still wrong when only the queued refreshes bring picture a to picture b
--   bar.refreshes         the refreshes queued: { widget, mode, region }; bar.events the names of events sent to
--                         its window, bar.opened the popups and pages it opened; bar.settle() empties all three
--   bar.rgb(bb, x, y)     red, green and blue of one pixel; bar.is(bb, x, y, { r, g, b }) compares them
--   bar.tap/gesture       a gesture at a place on the bar, as the window would pass it on
-- What the bar reads: bar.power (level, charging, charged, reads), bar.radios (wifi, bluetooth), bar.network,
-- bar.clock (day, twelve; nil for stock's own text). bar.vsyncs counts how often it waited for the screen.
-- os.time and os.date go with the test's clock from 10:00:00 on 15 June 2026, so that the bar's minute tick, which
-- it plans from the seconds of the hour, falls due 60 s after a bar opens and not somewhere in the test.
local realTime, realDate = os.time, os.date
return function(T)
    local k = assert(T.k, "call T.koreader() before T.use(\"status-bar\")")
    local ffi, BB = require("ffi"), require("ffi/blitbuffer")
    local Geom, Event = require("ui/geometry"), require("ui/event")
    local widgets, manager = T.use("widgets"), k.ui.manager
    pcall(ffi.cdef, "int memcmp(const void *a, const void *b, size_t n);")
    local W = { widgets = widgets, refreshes = k.ui.refreshes, events = {}, opened = {}, vsyncs = 0,
        power = { level = 72, charging = false, charged = false, reads = 0 },
        radios = { wifi = "connected", bluetooth = "idle" }, clock = { day = "19:42", twelve = "12:59 PM" } }

    local power = k.device.powerd
    function power.getCapacity() W.power.reads = W.power.reads + 1; return W.power.level end
    function power.isCharging() return W.power.charging end
    function power.isCharged() return W.power.charged end
    function power.invalidateCapacityCache() end
    k.device.hasGSensor = function() return true end
    -- Without the Kobo's own framebuffer code the bar's updates go KOReader's way, recorded by the screen of the scene. How Fern
    -- sends them on Home in Light mode: panel/status-bar-refresh.lua, which gives the screen that code first.
    if rawget(k.screen, "_isKaleidoWaveFormMode") == nil then k.screen._isKaleidoWaveFormMode = false end
    function manager.waitForVSync() W.vsyncs = W.vsyncs + 1 end
    W.network = T.module("ui/network/manager", {})
    T.module("ui/widget/networksetting", {})
    widgets.plain("ui/widget/infomessage")
    local start = realTime({ year = 2026, month = 6, day = 15, hour = 10 }) - math.floor(k.clock / 1e6)
    os.time = function(at) return at and realTime(at) or start + math.floor(k.clock / 1e6) end
    os.date = function(format, at) return realDate(format, at or os.time()) end
    local datetime = require("datetime")
    local hour, date = datetime.secondsToHour, datetime.secondsToDate
    function datetime.secondsToHour(now, twelve, ...)
        if not W.clock then return hour(now, twelve, ...) end
        return twelve and W.clock.twelve or W.clock.day
    end
    function datetime.secondsToDate(...) return W.clock and "date" or date(...) end

    -- A character is a solid block as tall as a digit, so a pixel tells where the ink is. The clock's own digits
    -- and its AM or PM have a faint edge outside that block, as smoothed glyphs do.
    local Text = widgets.TextWidget
    function Text:getSize()
        local size = self.face.size
        local width = #self.text * math.floor(size * 0.57)
        self.truncated = self.max_width and width > self.max_width
        return Geom:new{ w = self.truncated and self.max_width or width, h = math.floor(size * 1.36) }
    end
    function Text:getBaseline() return math.floor(self:getSize().h * 0.7) end
    function Text:paintTo(bb, x, y)
        local size, block = self:getSize(), math.floor(self.face.size * 0.5)
        local top = y + math.floor(size.h * 0.3)
        bb:paintRect(x, top, size.w, block, self.fgcolor)
        if self.bold then
            bb:paintRect(x - 2, top - 1, 2, 1, BB.Color8(0xf0))
        elseif self.text:match("^[AP]M$") then
            bb:paintRect(x + size.w, top + block, 2, 1, BB.Color8(0xe0))
        end
    end
    -- Icons have different widths of ink, and the ones for an idle radio are gray.
    local INSET = { ["wifi-off"] = 5, bluetooth = 16, ["bluetooth-idle"] = 16, moon = 5 }
    function widgets.IconWidget:paintTo(bb, x, y)
        local name = self.icon and self.icon:match("^lucide%-fine/(.+)$") or ""
        local inset = INSET[name] or 3
        bb:paintRect(x + inset, y + 6, self.width - 2 * inset, self.height - 12,
            name:find("idle") and BB.Color8(0x88) or BB.COLOR_BLACK)
    end

    -- Bar: another copy of the status bar than the patch itself.
    function W.open(reader, Bar)
        W.hide()
        W.window = { handleEvent = function(_, event) W.events[#W.events + 1] = event.handler:sub(3) end }
        manager:show(W.window)
        W.settle()
        return (Bar or W.StatusBar):new{ width = k.screen:getWidth(), host = W.window, show_parent = W.window, reader = reader,
            -- Nothing is known before the radios are asked, as in the first window after a start.
            popups = { status = function(_, known) return not known and W.radios or nil end,
                open = function(action) W.opened[#W.opened + 1] = action end },
            back = function() W.opened[#W.opened + 1] = "back" end,
            search = function() W.opened[#W.opened + 1] = "search" end }
    end
    function W.hide()
        for i = #manager._window_stack, 1, -1 do
            if manager._window_stack[i].widget == W.window then table.remove(manager._window_stack, i) end
        end
    end
    function W.settle()
        for _, list in ipairs({ W.refreshes, W.events, W.opened }) do
            for i = #list, 1, -1 do list[i] = nil end
        end
    end
    function W.frame(status)
        local bb = BB.new(status.width, status.dimen.h, BB.TYPE_BBRGB32)
        if k.screen.night_mode then bb:setInverse(1) end
        bb:fill(BB.COLOR_WHITE)
        status:paintTo(bb, 0, 0)
        return bb
    end
    function W.rgb(bb, x, y)
        local c = bb:getPixel(x, y):getColorRGB32()
        return c.r, c.g, c.b
    end
    function W.is(bb, x, y, want)
        local r, g, b = W.rgb(bb, x, y)
        return r == want[1] and g == want[2] and b == want[3]
    end
    function W.stale(before, after)
        local shown, wrong = before:copy(), 0
        for _, refresh in ipairs(W.refreshes) do
            local r = refresh.region
            shown:blitFrom(after, r.x, r.y, r.x, r.y, r.w, r.h)
        end
        if ffi.C.memcmp(shown.data, after.data, after.stride * after:getHeight()) ~= 0 then
            for y = 0, after:getHeight() - 1 do
                for x = 0, after:getWidth() - 1 do
                    if not W.is(shown, x, y, { W.rgb(after, x, y) }) then wrong = wrong + 1 end
                end
            end
        end
        shown:free()
        return wrong
    end
    function W.gesture(widget, name, x, y)
        return widget:handleEvent(Event:new("Gesture", { ges = name, pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }))
    end
    W.StatusBar = T.patch("kobo-status-bar")
    return W
end
