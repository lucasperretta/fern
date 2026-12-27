-- The scene of the listening lock screen's tests, on support/player.lua and stock's own UI manager:
-- main.lua's start and sleep-cover override, lockscreen.lua, pausedsleep.lua, pagebuttons.lua and the
-- player with its bar are the plugin's own; the light, the battery, KOReader's Kobo power handlers, the
-- reader and its narration are stand-ins. Not a test: nothing here checks the plugin.
--   local L = T.use("lock-screen")()
-- L.UI:repaint() is one repaint: it returns what it sent to the panel ({ mode, region }) and the windows
-- it painted. L.log is all that was sent since L.reset(), which starts a scene: playing, on the page.
return function(T)
    return function()
        local S = T.use("player"){ ui = "stock" }
        local k, UI, Screen, Geom, Widget, Device = S.k, S.UI, S.Screen, S.Geom, S.Widget, S.Device
        local L = { S = S, UI = UI, Screen = Screen, Geom = Geom, Widget = Widget, Device = Device, BB = S.BB,
            canvas = S.canvas, W = 1264, H = 1680, log = {}, hook_calls = 0, settings_writes = 0, cover_loads = 0,
            connected = true, opts = { page_buttons_audio = true, corner_audio_player = true },
            counts = { sleeps = 0, wakes = 0, poweroff = 0, mass_storage = 0, charging = 0 } }
        local counts = L.counts

        -- The panel: what the UI manager sends it.
        for _, mode in ipairs{ "A2", "Fast", "UI", "Partial", "FlashUI", "FlashPartial", "Full", "NoMergeUI", "NoMergePartial" } do
            Screen["refresh" .. mode .. "Imp"] = function(_, x, y, w, h)
                L.log[#L.log + 1] = { mode = mode:lower(), region = { x = x, y = y, w = w, h = h } }
            end
        end
        Screen.bb = S.canvas()
        Screen.beforePaint, Screen.afterPaint = function() end, function() end
        function Screen.getWidth() return L.W end
        function Screen.getHeight() return L.H end
        function Screen.getRotationMode() return L.W > L.H and 1 or 0 end
        function UI:repaint()
            local from, painted, wrapped = #L.log, {}, {}
            for _, window in ipairs(self._window_stack) do
                local widget = window.widget
                if not wrapped[widget] then
                    local paint = widget.paintTo
                    wrapped[widget] = { own = rawget(widget, "paintTo") }
                    widget.paintTo = function(...) painted[#painted + 1] = widget; return paint(...) end
                end
            end
            self:_repaint()
            for widget, saved in pairs(wrapped) do widget.paintTo = saved.own end
            local sent = {}
            for i = from + 1, #L.log do sent[#sent + 1] = L.log[i] end
            return sent, painted
        end
        UI.event_hook = { execute = function(_, name) if name == "InputEvent" then L.hook_calls = L.hook_calls + 1 end end }
        function L.inStack(widget)
            for i, window in ipairs(UI._window_stack) do if window.widget == widget then return i end end
        end
        function L.stackNames()
            local names = {}
            for _, window in ipairs(UI._window_stack) do
                names[#names + 1] = window.widget.name or (window.widget == L.p and "player") or "?"
            end
            return table.concat(names, ",")
        end
        L.advance = k.ui.advance
        local start = k.clock
        function L.clock() return (k.clock - start) / 1000000 end

        -- Frontlight, battery, device.
        local powerd = { is_fl_on = true, fl_was_on = true, capacity = 72, charging = false }
        function powerd:isFrontlightOn() return self.is_fl_on end
        function powerd:turnOffFrontlight() if not self.is_fl_on then return false end; self.is_fl_on = false; return true end
        function powerd:turnOnFrontlight() if self.is_fl_on then return false end; self.is_fl_on = true; return true end
        function powerd:getCapacity() return self.capacity end
        function powerd:isCharging() return self.charging end
        L.powerd = powerd
        Device.is_cover_closed, Device.screen_saver_mode, Device.screen_saver_lock = false, false, false
        function Device.getPowerDevice() return L.powerd end
        function Device.setAutoStandby() end

        -- KOReader's own Kobo handlers (frontend/device/kobo/device.lua and generic/device.lua's onPowerEvent),
        -- with counters.
        UI.poweroff_action = function()
            counts.poweroff = counts.poweroff + 1
            UI._entered_poweroff_stage = true
        end
        local function suspendHandler()
            if Device.screen_saver_mode then return end
            counts.sleeps = counts.sleeps + 1
            L.screensaver = Widget:new{ covers_fullscreen = true, name = "ScreenSaver" }
            UI:show(L.screensaver, "full")
            UI:forceRePaint()
            Device.screen_saver_mode = true
            UI:broadcastEvent{ handler = "onSuspend", args = {} }
            L.powerd.is_fl_on = false
        end
        function L.resume()
            if not Device.screen_saver_mode then return end
            counts.wakes = counts.wakes + 1
            Device.screen_saver_mode = false
            UI:close(L.screensaver)
            UI:setDirty("all", "full")
            UI:broadcastEvent{ handler = "onResume", args = {} }
            if L.powerd.fl_was_on then L.powerd.is_fl_on = true end
        end
        L.suspend = suspendHandler
        local function installStockHandlers()
            UI.event_handlers = UI.event_handlers or {}
            local h = UI.event_handlers
            for name in pairs(h) do h[name] = nil end
            h.Suspend = suspendHandler
            h.Resume = L.resume
            h.PowerPress = function() UI:scheduleIn(2, UI.poweroff_action) end
            h.PowerRelease = function()
                if not UI._entered_poweroff_stage then
                    UI:unschedule(UI.poweroff_action)
                    if Device.screen_saver_mode then
                        if Device.screen_saver_lock then h.Suspend() else h.Resume() end
                    else
                        h.Suspend()
                    end
                end
            end
            h.Charging = function() counts.charging = counts.charging + 1 end
            h.UsbPlugIn = function()
                counts.charging = counts.charging + 1
                if Device.screen_saver_mode and not Device.screen_saver_lock then h.Suspend()
                elseif not Device.screen_saver_lock then counts.mass_storage = counts.mass_storage + 1 end
            end
            h.UsbPlugOut = function() end
            h.NotCharging = function() end
            h.SleepCoverClosed = function() Device.is_cover_closed = true; h.Suspend() end
            h.SleepCoverOpened = function() Device.is_cover_closed = false; h.Resume() end
        end
        installStockHandlers()

        L.share = T.module("pluginshare", { pause_auto_suspend = false })
        local save = G_reader_settings.saveSetting
        function G_reader_settings.saveSetting(...) L.settings_writes = L.settings_writes + 1; return save(...) end
        T.module("ui/renderimage", { scaleBlitBuffer = function(_, _bb, w, h)
            return { w = w, h = h, free = function() end, scaled = true }
        end })

        -- The reader, its narration and the plugin, started as main.lua does.
        local reader = Widget:new{ covers_fullscreen = true, name = "reader", document = {}, menu = { registerToMainMenu = function() end } }
        L.reader, L.reader_keys, L.reader_gestures = reader, {}, {}
        function reader:paintTo() self.paints = (self.paints or 0) + 1 end
        function reader:onKeyPress(key) L.reader_keys[#L.reader_keys + 1] = key end
        function reader:onGesture(ges) L.reader_gestures[#L.reader_gestures + 1] = ges.ges; return true end
        local plugin
        local ms = { state = "playing", returned = 0 }
        function ms:isPlaying() return self.state == "playing" end
        function ms:isPaused() return self.state == "paused" end
        function ms:returnToNarration()
            self.returned = self.returned + 1
            plugin._readaloud_browsing_away = false
            -- It turns the page and repaints the sentence (as the real one does).
            UI:setDirty(reader, "partial")
            UI:scheduleIn(0.3, function()
                UI:setDirty(reader, function() return "ui", Geom:new{ x = 0, y = 300, w = L.W, h = 80 } end)
            end)
            return true
        end
        local App = S.load("main.lua")
        local path = T.folder() -- main.lua writes its debug log in the plugin's folder
        assert(T.run("ln -s " .. T.quote(T.plugin()) .. "/* " .. T.quote(path) .. "/"))
        local function noop() end
        plugin = setmetatable({ path = path, ui = reader, media_sync = ms,
            bt_manager = { anyAudioDeviceConnected = function() return L.connected end },
            getSetting = function(_, name, default) if L.opts[name] == nil then return default end return L.opts[name] end,
            setSetting = function(_, name, value) L.opts[name] = value; L.settings_writes = L.settings_writes + 1 end,
            _initSubmodules = noop, onDispatcherRegisterActions = noop, _checkPendingAlignedStart = noop,
            _cancelBluetoothWork = noop, _closeHeadphonePicker = noop, _cancelOverlayLoad = noop, stopReadAlong = noop,
        }, { __index = App })
        App.init(plugin)
        assert(plugin._init_ok, plugin._init_error)
        L.App, L.plugin, L.ms, L.PageButtons = App, plugin, ms, plugin._page_buttons
        local LockScreen = assert(package.loaded.audiobook_lockscreen, "main.lua loads lockscreen.lua")
        local PS = assert(package.loaded.audiobook_pausedsleep, "main.lua loads pausedsleep.lua")
        L.LockScreen, L.PS = LockScreen, PS
        -- 09:41:00 on a fixed day; the clock dep formats it.
        L.BASE = os.time{ year = 2026, month = 12, day = 12, hour = 9, min = 41, sec = 0 }
        LockScreen.deps.now = function() return L.BASE + math.floor(L.clock()) end
        LockScreen.deps.clockText = function(t) return os.date("%H:%M", t) end
        LockScreen.deps.coverImage = function()
            L.cover_loads = L.cover_loads + 1
            return { getWidth = function() return 600 end, getHeight = function() return 900 end, free = noop }
        end
        function L.lockWindow()
            local state = LockScreen.state()
            return state and state.win
        end

        local Player = S.load("audiobookplayer.lua")
        assert(Player.speedModule("playerbar"), "playerbar.lua loads")
        local p = setmetatable({
            width = L.W, height = L.H, dimen = Geom:new{ x = 0, y = 0, w = L.W, h = L.H },
            visible = true, start_minimized = true, plugin = plugin, ui_widget = reader, _plugin_chrome = true,
            is_playing = true, volume_pct = 60, playback_speed = 1.0, progress = 30,
            current_time_str = "12:04 / 41:10", title = "Book", chapter_title = "8. Chapter Eight",
            _corner_button = Widget:new{ width = 60, height = 60, image_size = 36 }, _mini_height = 88, _mini_bar = Widget:new{},
            chapter_position = function() return 8, 31 end,
            on_play_pause = function()
                ms.state = ms.state == "playing" and "paused" or "playing"
                PS.notePlayState(ms.state == "playing")
            end,
            on_close = function() ms.state = "stopped" end,
            _getThemeBackground = function() return S.BB.COLOR_WHITE end,
            _isEink = function() return true end,
        }, Player)
        p._hasNarrationSpeed = function() return true end
        p._speedText = function() return "1×" end
        ms.playback_bar = p
        p._tiny = true
        p:_buildTallBar()
        p._tall = false
        p:_applyMinimizedGeometry()
        L.p, L.bar = p, assert(p:getTallBar())

        function L.size(w, h)
            L.W, L.H = w, h
            p.width, p.height = w, h
        end
        --- A scene from the start: playing, the page and the minified player on screen. `started`: with the
        --- hooks main.lua's start installed, instead of new ones.
        function L.reset(started)
            if not started then
                LockScreen._reset()
                installStockHandlers()
            end
            k.ui.reset()
            UI._entered_poweroff_stage = nil
            PS.stop("test")
            PS.consumeWake()
            Device.screen_saver_mode, Device.screen_saver_lock, Device.is_cover_closed = false, false, false
            powerd.is_fl_on, powerd.fl_was_on, powerd.capacity, powerd.charging = true, true, 72, false
            L.powerd = powerd
            L.share.pause_auto_suspend = false
            UI._prevent_standby_count = 0
            L.size(1264, 1680)
            ms.state, ms.returned, ms.playback_bar = "playing", 0, p
            plugin._readaloud_browsing_away = false
            L.connected = true
            p.visible, p.tts_mode = true, nil
            if p:isLockScreenMode() then p:setLockScreenMode(false) end
            if p:isControlsLocked() then p:setControlsLocked(false) end
            p._tiny, p._tall = true, false
            p._none, p._none_open = nil, nil
            p:_applyMinimizedGeometry()
            for name in pairs(counts) do counts[name] = 0 end
            L.settings_writes = 0
            UI:show(reader)
            UI:show(p)
            if not started then
                plugin._prevented_lid_suspend = nil
                plugin._orig_sleep_cover_closed, plugin._orig_sleep_cover_opened = nil, nil
                App._installSleepCoverOverride(plugin)
                LockScreen.install(plugin)
            end
            UI:repaint()
            L.log = {}
        end
        function L.powerPress(hold)
            UI.event_handlers.PowerPress()
            L.advance(hold or 0.2)
            UI.event_handlers.PowerRelease()
        end
        function L.gesture(kind, x, y) return S.gesture(p, kind, x, y) end
        --- The middle of one of the bar's rectangles, on the screen.
        function L.at(r) return r.x + math.floor(r.w / 2), L.H - 416 + r.y + math.floor(r.h / 2) end

        --- The corner radius of the border painted around the cover of a window, nil without one.
        function L.coverCorner(window)
            local bb, cover = S.canvas(), window.cover_rect
            window:paintTo(bb, 0, 0)
            for _, call in ipairs(bb.calls) do
                if call[1] == "paintBorder" and call[2] == cover.x - cover.edge and call[3] == cover.y - cover.edge then
                    return call[8] or 0
                end
            end
        end
        return L
    end
end
