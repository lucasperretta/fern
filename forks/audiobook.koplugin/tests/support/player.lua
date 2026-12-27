-- The scene of the narration player's tests: the player (audiobookplayer.lua and what it
-- loads) on KOReader's widgets as inert boxes, with everything it draws, asks to refresh
-- and schedules written down. Not a test: nothing here checks the plugin.
--   local S = T.use("player"){ width = 600, height = 800, scale = function(n) return n end }
-- Left out, the screen is the Kobo Libra Colour's (1264 x 1680, stock's own scale). More options:
--   ui = "stock"   stock's own UI manager instead of the recorder below    bb = "stock"   stock's own blitbuffer: real pixels
--   text(w)  the size of a text widget, instead of about 0.55 em a character
-- S has
--   dirty        every UIManager:setDirty, as { mode, region, obj }, its function form already called
--   shows        every UIManager:show, as { w, mode }; UI._window_stack holds the windows
--   scheduled    the waiting timers, as { delay, fn }; S.timers(delay), S.fire([delay]) runs those (all) once
--   texts, icons every text widget made and every image painted ({ file, x, y, w, h })
--   canvas()     a blitbuffer that writes down its calls in .calls ({ name, arguments … })
--   settings(o)  a plugin with the settings table o; writes to it are in S.writes
--   gesture(p, kind, x, y, time)   a touch gesture on a widget
--   load(file)   a plugin file under test
return function(T)
    local function class(base)
        local t = {}
        t.__index = t
        setmetatable(t, { __index = base })
        function t:extend(o)
            local c = class(self)
            for k, v in pairs(o or {}) do c[k] = v end
            return c
        end
        function t:new(o)
            o = setmetatable(o or {}, self)
            if o.init then o:init() end
            return o
        end
        return t
    end
    local function noop() end

    return function(o)
        o = o or {}
        local k = T.koreader{ width = o.width, height = o.height, scale = o.scale, ui = o.ui, now = o.now }
        local loaded = package.loaded
        loaded.logger.warn, loaded.logger.err = noop, noop
        local Geom, Screen = require("ui/geometry"), k.screen -- stock's own
        local S = { class = class, k = k, Geom = Geom, Screen = Screen, Device = k.device,
            dirty = {}, shows = {}, scheduled = {}, texts = {}, icons = {}, writes = {} }

        -- Widgets: a box of its width and height that remembers where it was painted.
        local Widget = class()
        function Widget:free() self.freed = true end
        function Widget:setText(text) self.text = text end
        function Widget:setSymbol(symbol) self.symbol = symbol end
        function Widget:getSize() return Geom:new{ w = self.width or 0, h = self.height or 0 } end
        function Widget:paintTo(bb, x, y)
            self.last_paint = { x, y, bb }
            if not self.dimen then self.dimen = self:getSize() end -- as stock's FrameContainer does
            self.dimen.x, self.dimen.y = x, y
        end
        function Widget:handleEvent(event)
            local handler = self[event.handler]
            if handler then return handler(self, unpack(event.args or {})) end
        end
        local TextWidget = class(Widget)
        function TextWidget:init() S.texts[#S.texts + 1] = self end
        function TextWidget:getSize()
            local w, h
            if o.text then w, h = o.text(self)
            else w, h = math.floor(#self.text * self.face.size * 0.55), math.floor(self.face.size * 1.3) end
            return Geom:new{ w = self.max_width and math.min(w, self.max_width) or w, h = h }
        end
        function TextWidget:paintTo(_, x, y) self.last_paint, self.painted = { x, y }, true end
        local ImageWidget = class(Widget)
        function ImageWidget:paintTo(_, x, y)
            self.last_paint = { x, y }
            S.icons[#S.icons + 1] = { file = self.file, x = x, y = y, w = self.width, h = self.height }
        end
        S.Widget, S.TextWidget, S.ImageWidget = Widget, TextWidget, ImageWidget

        function S.canvas()
            local calls = {}
            local c = { calls = calls }
            for _, name in ipairs{ "paintRect", "paintRoundedRect", "paintBorder", "paintCircle", "lightenRect",
                    "darkenRect", "blitFrom", "addblitFrom", "free", "setInverse", "paintRectRGB32",
                    "paintRoundedRectRGB32", "paintBorderRGB32", "invertRect" } do
                c[name] = function(_, ...) calls[#calls + 1] = { name, ... } end
            end
            function c:getType() return 1 end
            function c:getInverse() return 0 end
            function c:getWidth() return o.width or 1264 end
            function c:getHeight() return o.height or 1680 end
            return c
        end
        local BB = { COLOR_WHITE = { a = 255 }, COLOR_BLACK = { a = 0 }, COLOR_DARK_GRAY = { a = 85 }, COLOR_GRAY = { a = 128 } }
        function BB.Color8(v) return { a = v } end
        function BB.ColorRGB32(r, g, b) return { r = r, g = g, b = b } end
        function BB.gray(v) return { a = math.floor(v * 255) } end
        BB.COLOR_WHITE.invert = function() return BB.COLOR_BLACK end
        BB.COLOR_BLACK.invert = function() return BB.COLOR_WHITE end
        function BB.new() return S.canvas() end
        S.BB = o.bb == "stock" and require("ffi/blitbuffer") or BB

        -- The UI manager: windows, refresh requests and timers, no clock and no repaint.
        local UI = { _window_stack = {} }
        function UI:setDirty(obj, mode, region)
            if type(mode) == "function" then mode, region = mode() end
            S.dirty[#S.dirty + 1] = { mode = mode, region = region, obj = obj }
        end
        function UI:scheduleIn(delay, fn) S.scheduled[#S.scheduled + 1] = { delay = delay, fn = fn } end
        function UI:unschedule(fn)
            for i = #S.scheduled, 1, -1 do if S.scheduled[i].fn == fn then table.remove(S.scheduled, i) end end
        end
        function UI:isWidgetShown(widget)
            for _, window in ipairs(self._window_stack) do if window.widget == widget then return true end end
            return false
        end
        function UI:show(widget, mode)
            S.shows[#S.shows + 1] = { w = widget, mode = mode }
            if not self:isWidgetShown(widget) then table.insert(self._window_stack, { widget = widget }) end
        end
        function UI:close(widget)
            for i = #self._window_stack, 1, -1 do
                if self._window_stack[i].widget == widget then table.remove(self._window_stack, i) end
            end
            if type(widget) == "table" and widget.onCloseWidget then widget:onCloseWidget() end
        end
        function UI:topdown_widgets_iter()
            local i = #self._window_stack + 1
            return function() i = i - 1; return i > 0 and self._window_stack[i].widget or nil end
        end
        S.UI = o.ui == "stock" and k.ui.manager or UI
        function S.timers(delay)
            local list = {}
            for _, timer in ipairs(S.scheduled) do
                if not delay or timer.delay == delay then list[#list + 1] = timer.fn end
            end
            return list
        end
        function S.fire(delay)
            local list = S.timers(delay)
            for _, fn in ipairs(list) do UI:unschedule(fn); fn() end
            return #list
        end

        function S.settings(values)
            return {
                getSetting = function(_, key, default) if values[key] == nil then return default end return values[key] end,
                setSetting = function(_, key, value) values[key] = value; S.writes[#S.writes + 1] = key end,
            }
        end
        function S.gesture(widget, kind, x, y, time)
            return widget:handleEvent{ handler = "onGesture", args = { { ges = kind, pos = { x = x, y = y }, time = time } } }
        end
        function S.load(file) return dofile(T.plugin() .. "/" .. file) end

        for name, module in pairs({
            ["ui/size"] = { border = { thin = 1, thick = 2 }, padding = { large = 10 }, line = { thin = 1 }, span = {} },
            ["ui/font"] = { getFace = function(_, _name, size) return { size = Screen:scaleBySize(size or 0) } end },
            ["ui/uimanager"] = S.UI, ["ui/widget/widget"] = Widget, ["ui/widget/textwidget"] = TextWidget,
            ["ui/widget/imagewidget"] = ImageWidget, ["ffi/blitbuffer"] = S.BB,
            audiobook_gettext = function(s) return s end,
            ["ffi/util"] = { template = function(s, a, b)
                return (s:gsub("%%1", tostring(a)):gsub("%%2", tostring(b)))
            end },
        }) do T.module(name, module) end
        table.insert(package.loaders, 2, function(name) -- before the stock tree: any other widget is inert
            if name:match("^ui/") then return function() return class(Widget) end end
        end)
        return S
    end
end
