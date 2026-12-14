-- run-host: {fork} {stock} {repo}
-- The listening lock screen (R75 12.3, lockscreen.lua) with the real player
-- (audiobookplayer.lua, playerbar.lua), the real paused-sleep timers
-- (pausedsleep.lua) and main.lua's real sleep-cover override, on a fake
-- KOReader that keeps a window stack and counts what reaches the panel:
--   * power: a short press while narration plays locks, another unlocks; a
--     2 s hold is unchanged from stock (KOReader powers off), locked or
--     not, with no lock or unlock first; not playing (or text-to-speech):
--     as before;
--   * cover: closing locks, opening unlocks; a press under a closed cover
--     does nothing;
--   * the lock: light off, the cover, clock and battery, the bar in
--     lock-screen mode on top; KOReader's auto-sleep and standby held off;
--     one full refresh in, one full refresh out;
--   * taps on the light and the bar work, all else is ignored; page keys reach
--     the reader; the page buttons still find the player in front;
--   * the book advances underneath without a refresh; the unlock shows the
--     narrated sentence (after going back to it when browsed away: retried
--     once, then another way, never shown as followed when it didn't land);
--     a sleep or a close during that wait releases everything at once;
--   * a sheet left over the book closes on unlock: the page is what shows;
--   * the clock refreshes once a minute in its own rectangle; the battery
--     when it changes;
--   * edge cases: pause, end of book (bar kept or gone), the output drop,
--     the sleep timer pausing or suspending, the paused-sleep timeout and
--     its wake on the book page, rotation, a charger (no USB storage popup),
--     the book closed, the window closed by someone else, a failed lock;
--   * nothing is persisted, and every hold is undone on each path.
-- Usage: luajit tests/kobo-lock-screen.lua <audiobook.koplugin> <stock> <Fern>
local root = assert(arg[1]) .. "/"

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n" .. debug.traceback() .. "\n")
    end
end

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

local Geom = class()
function Geom:new(o)
    o = setmetatable(o or {}, Geom)
    o.x, o.y, o.w, o.h = o.x or 0, o.y or 0, o.w or 0, o.h or 0
    return o
end
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:combine(b)
    local x, y = math.min(self.x, b.x), math.min(self.y, b.y)
    return Geom:new{ x = x, y = y, w = math.max(self.x + self.w, b.x + b.w) - x,
        h = math.max(self.y + self.h, b.y + b.h) - y }
end

local Widget = class()
function Widget:free() self.freed = true end
function Widget:setText(text) self.text = text end
function Widget:setSymbol(s) self.symbol = s end
function Widget:getSize() return Geom:new{ w = self.width or 0, h = self.height or 0 } end
function Widget:paintTo(_, x, y) self.last_paint = { x, y } end
function Widget:handleEvent(event)
    local h = self[event.handler]
    if h then return h(self, unpack(event.args or {})) end
end

-- The Kobo Libra Colour, rotatable.
local W, H, rotation = 1264, 1680, 0
local Screen = {
    getWidth = function() return W end, getHeight = function() return H end,
    getRotationMode = function() return rotation end,
    scaleBySize = function(_, n) return math.ceil(n * math.min(W, H) / 600) end,
}

local TextWidget = class(Widget)
function TextWidget:init()
    local px = self.face.size
    self.width = math.floor(#self.text * px * 0.55)
    if self.max_width and self.width > self.max_width then self.width = self.max_width end
    self.height = math.floor(px * 1.3)
end
local ImageWidget = class(Widget)

-- ── A fake UIManager: window stack, dirty marks, refresh queue, repaint ──
local clock = 0
local tasks = {}
local UI = { _window_stack = {}, _dirty = {}, _funcs = {}, _queue = {}, event_handlers = {},
    _prevent_standby_count = 0, hook_calls = 0 }
UI.event_hook = { execute = function(_, name) if name == "InputEvent" then UI.hook_calls = UI.hook_calls + 1 end end }
local RANK = { fast = 1, a2 = 1, ui = 2, ["[ui]"] = 2, partial = 3, ["[partial]"] = 3, flashui = 4,
    flashpartial = 4, full = 5 }
local function intersects(a, b)
    return a.x < b.x + b.w and b.x < a.x + a.w and a.y < b.y + b.h and b.y < a.y + a.h
end
function UI:_refresh(mode, region)
    if not mode then return end
    region = region and Geom:new{ x = region.x, y = region.y, w = region.w, h = region.h }
        or Geom:new{ x = 0, y = 0, w = W, h = H }
    for _, r in ipairs(self._queue) do
        if intersects(r.region, region) then
            r.region = r.region:combine(region)
            if RANK[mode] > RANK[r.mode] then r.mode = mode end
            return
        end
    end
    self._queue[#self._queue + 1] = { mode = mode, region = region }
end
local function inStack(widget)
    for i, e in ipairs(UI._window_stack) do if e.widget == widget then return i end end
end
function UI:setDirty(widget, mode, region)
    if widget == "all" then
        for _, e in ipairs(self._window_stack) do self._dirty[e.widget] = true end
    elseif widget and inStack(widget) then
        self._dirty[widget] = true
    end
    if type(mode) == "function" then
        self._funcs[#self._funcs + 1] = mode
    elseif mode then
        self:_refresh(mode, region)
    end
end
function UI:show(widget, mode, region)
    local stack = self._window_stack
    local i = #stack
    if not widget.toast then while i > 0 and stack[i].widget.toast do i = i - 1 end end
    table.insert(stack, i + 1, { x = 0, y = 0, widget = widget })
    self:setDirty(widget, mode, region)
end
function UI:close(widget, mode, region)
    local stack = self._window_stack
    local idx = inStack(widget)
    if not idx then return end
    if widget.handleEvent then widget:handleEvent{ handler = "onCloseWidget", args = {} } end
    idx = inStack(widget)
    if idx then table.remove(stack, idx) end
    self._dirty[widget] = nil
    local start = 1
    for i = #stack, 1, -1 do if stack[i].widget.covers_fullscreen then start = i; break end end
    for i = start, #stack do self:setDirty(stack[i].widget) end
    self:_refresh(mode, region)
end
local bb_calls
local function canvas()
    local calls = {}
    local c = { calls = calls }
    for _, m in ipairs{ "paintRect", "paintRoundedRect", "paintBorder", "paintCircle", "lightenRect", "darkenRect",
            "blitFrom", "addblitFrom", "free", "setInverse", "paintRectRGB32" } do
        c[m] = function(_, ...) calls[#calls + 1] = { m, ... } end
    end
    function c:getType() return 1 end
    function c:getInverse() return 0 end
    return c
end
local screen_log = {}
--- One repaint, as UIManager:_repaint does it: windows under the topmost
--- one covering the screen are never painted; their refreshes still reach
--- the panel. Returns the refreshes sent and the windows painted.
function UI:repaint()
    local stack = self._window_stack
    local start = 1
    for i = #stack, 1, -1 do if stack[i].widget.covers_fullscreen then start = i; break end end
    local painted, dirty = {}, false
    for i = start, #stack do
        local w = stack[i].widget
        if dirty or self._dirty[w] then
            w:paintTo(canvas(), stack[i].x, stack[i].y)
            painted[#painted + 1] = w
            self._dirty[w] = nil
            dirty = true
        end
    end
    for _, f in ipairs(self._funcs) do
        local m, r = f()
        if m then self:_refresh(m, r) end
    end
    self._funcs = {}
    if dirty and not self._queue[1] then self:_refresh("partial") end
    local out = self._queue
    self._queue = {}
    for _, r in ipairs(out) do screen_log[#screen_log + 1] = r end
    return out, painted
end
function UI:forceRePaint() self:repaint() end
function UI:scheduleIn(delay, fn, ...)
    local args = { ... }
    tasks[#tasks + 1] = { at = clock + delay, fn = fn, args = args, seq = #tasks + 1 }
end
function UI:nextTick(fn, ...) self:scheduleIn(0, fn, ...) end
function UI:tickAfterNext(fn, ...) self:scheduleIn(0, fn, ...) end
function UI:unschedule(fn)
    local n = 0
    for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i); n = n + 1 end end
    return n > 0
end
function UI:preventStandby() self._prevent_standby_count = self._prevent_standby_count + 1 end
function UI:allowStandby()
    assert(self._prevent_standby_count > 0, "allow/prevent mismatch")
    self._prevent_standby_count = self._prevent_standby_count - 1
end
function UI:broadcastEvent(event)
    local seen = {}
    local i = #self._window_stack
    while i > 0 do
        local w = self._window_stack[i] and self._window_stack[i].widget
        if w and not seen[w] then
            seen[w] = true
            if w.handleEvent then w:handleEvent(event) end
            i = #self._window_stack
        else
            i = i - 1
        end
    end
end
function UI:suspend() self:nextTick(self.event_handlers.Suspend) end
function UI:isWidgetShown(w) return inStack(w) ~= nil end
function UI:getNthTopWidget(n) local e = self._window_stack[#self._window_stack - (n or 1) + 1]; return e and e.widget end
function UI:onRotation()
    self:setDirty("all", "full")
    self:forceRePaint()
end
local function advance(dt)
    local to = clock + dt
    while true do
        local best
        for i, t in ipairs(tasks) do
            if t.at <= to and (not best or t.at < tasks[best].at or (t.at == tasks[best].at and t.seq < tasks[best].seq)) then
                best = i
            end
        end
        if not best then break end
        local t = table.remove(tasks, best)
        clock = math.max(clock, t.at)
        t.fn(unpack(t.args))
    end
    clock = to
end

-- Front light, battery, device.
local powerd = { is_fl_on = true, fl_was_on = true, capacity = 72, charging = false, ramps = {} }
function powerd:isFrontlightOn() return self.is_fl_on end
function powerd:turnOffFrontlight() if not self.is_fl_on then return false end; self.is_fl_on = false; self.ramps[#self.ramps + 1] = "off"; return true end
function powerd:turnOnFrontlight() if self.is_fl_on then return false end; self.is_fl_on = true; self.ramps[#self.ramps + 1] = "on"; return true end
function powerd:getCapacity() return self.capacity end
function powerd:isCharging() return self.charging end
local Device = {
    screen = Screen, is_cover_closed = false, screen_saver_mode = false, screen_saver_lock = false,
    hasEinkScreen = function() return true end, hasFrontlight = function() return true end,
    isAndroid = function() return false end, isKobo = function() return true end,
    isKindle = function() return false end,
    getPowerDevice = function() return powerd end,
}

-- KOReader's own Kobo handlers (frontend/device/kobo/device.lua and
-- generic/device.lua's onPowerEvent), with counters.
local counts = { sleeps = 0, wakes = 0, poweroff = 0, mass_storage = 0, charging = 0 }
local screensaver
UI.poweroff_action = function()
    counts.poweroff = counts.poweroff + 1
    UI._entered_poweroff_stage = true
end
local function suspendHandler()
    if Device.screen_saver_mode then return end
    counts.sleeps = counts.sleeps + 1
    screensaver = Widget:new{ covers_fullscreen = true, name = "ScreenSaver" }
    UI:show(screensaver, "full")
    UI:forceRePaint()
    Device.screen_saver_mode = true
    UI:broadcastEvent{ handler = "onSuspend", args = {} }
    powerd.is_fl_on = false
end
local function resumeHandler()
    if not Device.screen_saver_mode then return end
    counts.wakes = counts.wakes + 1
    Device.screen_saver_mode = false
    UI:close(screensaver)
    UI:setDirty("all", "full")
    UI:broadcastEvent{ handler = "onResume", args = {} }
    if powerd.fl_was_on then powerd.is_fl_on = true end
end
local function installStockHandlers()
    local h = UI.event_handlers
    for k in pairs(h) do h[k] = nil end
    h.Suspend = suspendHandler
    h.Resume = resumeHandler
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

local BB = { COLOR_WHITE = { a = 255 }, COLOR_BLACK = { a = 0 } }
BB.COLOR_WHITE.invert = function() return BB.COLOR_BLACK end
BB.COLOR_BLACK.invert = function() return BB.COLOR_WHITE end
function BB.Color8(v) return { a = v } end
function BB.ColorRGB32(r, g, b) return { r = r, g = g, b = b } end
function BB.gray(v) return { a = math.floor(v * 255) } end
BB.new = function() return canvas() end

local share = { pause_auto_suspend = false }
local settings_writes = 0
local hardcover_enabled = true
_G.G_reader_settings = setmetatable({
    isTrue = function() return false end, nilOrFalse = function() return true end,
    nilOrTrue = function(_, key) return key ~= "library_hardcover" or hardcover_enabled end,
    readSetting = function(_, key)
        check(not key:match("^library_grid_radius"), "the cover face has square corners independently of Home")
    end,
    saveSetting = function() settings_writes = settings_writes + 1 end,
}, { __index = function() return function() end end })

local noop = function() end
package.loaded["logger"] = setmetatable({}, { __index = function() return noop end })
package.loaded["datastorage"] = { getPatchesDir = function() return root .. "patches" end }
package.loaded["device"] = Device
package.loaded["ui/geometry"] = Geom
package.loaded["ui/size"] = { border = { thin = 1 }, padding = { large = 10 }, line = {}, span = {} }
package.loaded["ui/font"] = { getFace = function(_, _name, size) return { size = Screen:scaleBySize(size) } end }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/widget/textwidget"] = TextWidget
package.loaded["ui/widget/imagewidget"] = ImageWidget
package.loaded["ui/widget/widget"] = Widget
package.loaded["ui/widget/container/inputcontainer"] = class(Widget)
package.loaded["ui/widget/container/widgetcontainer"] = class(Widget)
package.loaded["ui/renderimage"] = {
    scaleBlitBuffer = function(_, _bb, w, h) return { w = w, h = h, free = noop, scaled = true } end,
}
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, a, b)
    return (s:gsub("%%1", tostring(a)):gsub("%%2", tostring(b))) end }
package.loaded["ffi/blitbuffer"] = BB
package.loaded["pluginshare"] = share
table.insert(package.loaders, function(name)
    if name:match("^ui/") then return function() return class(Widget) end end
end)

-- ── The modules under test ──
local PS = dofile(root .. "pausedsleep.lua")
package.loaded["audiobook_pausedsleep"] = PS
PS.deps.now = function() return clock end
PS.deps.scheduleIn = function(s, fn) UI:scheduleIn(s, fn) end
PS.deps.unschedule = function(fn) UI:unschedule(fn) end
PS.deps.suspend = function() UI:suspend() end
PS.deps.testModeOn = function() return false end

local LockScreen = dofile(root .. "lockscreen.lua")
package.loaded["audiobook_lockscreen"] = LockScreen
-- 09:41:00 on a fixed day; the clock dep formats it.
local BASE = os.time{ year = 2026, month = 12, day = 12, hour = 9, min = 41, sec = 0 }
LockScreen.deps.now = function() return BASE + math.floor(clock) end
LockScreen.deps.clockText = function(t) return os.date("%H:%M", t) end
local cover_loads = 0
LockScreen.deps.coverImage = function()
    cover_loads = cover_loads + 1
    return { getWidth = function() return 600 end, getHeight = function() return 900 end, free = noop }
end
LockScreen.deps.pluginShare = function() return share end

local Player = dofile(root .. "audiobookplayer.lua")
assert(Player.speedModule("playerbar"), "playerbar.lua loads")
local PageButtons = dofile(root .. "pagebuttons.lua")

-- main.lua's real sleep-cover override (and its hooks' wiring).
local main_src = assert(io.open(root .. "main.lua")):read("*a")
check(main_src:find('package.loaded["audiobook_lockscreen"] = try_dofile(_utils_dir .. "lockscreen.lua")', 1, true),
    "main.lua loads lockscreen.lua once per run")
check(main_src:find("pcall(LockScreen.install, self)", 1, true), "main.lua installs the power hook")
check(select(2, main_src:gsub("pcall%(LockScreen%.uninstall, self%)", "")) == 2,
    "main.lua ends a lock on CloseDocument and CloseWidget")
check(main_src:find("pcall(LockScreen.onCoverClosed, plugin)", 1, true)
    and main_src:find("pcall(LockScreen.onCoverOpened, plugin)", 1, true), "the cover override asks the lock screen")
local App = dofile(root .. "main.lua")
-- main.lua assigns these module upvalues in init(); give them the fakes.
for _, fn in ipairs{ App._installSleepCoverOverride, App._removeSleepCoverOverride } do
    for i = 1, 60 do
        local name = debug.getupvalue(fn, i)
        if not name then break end
        if name == "UIManager" then debug.setupvalue(fn, i, UI) end
        if name == "Device" then debug.setupvalue(fn, i, Device) end
    end
end

-- ── The world: a reader, its narration, the player ──
local reader_keys, reader_gestures = {}, {}
local reader = Widget:new{ covers_fullscreen = true, name = "reader", document = {} }
function reader:paintTo() self.paints = (self.paints or 0) + 1 end
function reader:onKeyPress(key) reader_keys[#reader_keys + 1] = key end
function reader:onGesture(ges) reader_gestures[#reader_gestures + 1] = ges.ges; return true end

local opts = { page_buttons_audio = true }
local plugin
local connected = true
local ms = { state = "playing", returned = 0 }
function ms:isPlaying() return self.state == "playing" end
function ms:isPaused() return self.state == "paused" end
function ms:returnToNarration()
    self.returned = self.returned + 1
    plugin._readaloud_browsing_away = false
    -- It turns the page and repaints the sentence (as the real one does).
    UI:setDirty(reader, "partial")
    UI:scheduleIn(0.3, function() UI:setDirty(reader, function() return "ui", Geom:new{ x = 0, y = 300, w = W, h = 80 } end) end)
    return true
end
plugin = setmetatable({
    _init_ok = true, ui = reader, media_sync = ms,
    bt_manager = { anyAudioDeviceConnected = function() return connected end },
    getSetting = function(_, k, default) if opts[k] == nil then return default end return opts[k] end,
    setSetting = function(_, k, v) opts[k] = v; settings_writes = settings_writes + 1 end,
}, { __index = App })

local corner = Widget:new{ width = 60, height = 60, image_size = 36 }
local mini_bar = Widget:new{}
local p = setmetatable({
    width = W, height = H, dimen = Geom:new{ x = 0, y = 0, w = W, h = H },
    visible = true, start_minimized = true, plugin = plugin, ui_widget = reader, _plugin_chrome = true,
    is_playing = true, volume_pct = 60, playback_speed = 1.0, progress = 30,
    current_time_str = "12:04 / 41:10", title = "Book", chapter_title = "8. Chapter Eight",
    _corner_button = corner, _mini_height = 88, _mini_bar = mini_bar,
    chapter_position = function() return 8, 31 end,
    on_play_pause = function()
        ms.state = ms.state == "playing" and "paused" or "playing"
        if ms.state == "playing" then PS.notePlayState(true) else PS.notePlayState(false) end
    end,
    on_close = function() ms.state = "stopped" end,
    _getThemeBackground = function() return BB.COLOR_WHITE end,
    _isEink = function() return true end,
}, Player)
p._hasNarrationSpeed = function() return true end
p._speedText = function() return "1×" end
ms.playback_bar = p
opts.corner_audio_player = true
p._tiny = true
p:_buildTallBar()
p._tall = false
p:_applyMinimizedGeometry()
local bar = assert(p:getTallBar())

local function stackNames()
    local t = {}
    for _, e in ipairs(UI._window_stack) do t[#t + 1] = e.widget.name or (e.widget == p and "player") or "?" end
    return table.concat(t, ",")
end
local function lockWindow()
    local s = LockScreen.state()
    return s and s.win
end

local function reset()
    LockScreen._reset()
    installStockHandlers()
    for k in pairs(UI._dirty) do UI._dirty[k] = nil end
    UI._window_stack, UI._funcs, UI._queue = {}, {}, {}
    UI._entered_poweroff_stage = nil
    tasks = {}
    PS.stop("test")
    PS.consumeWake()
    Device.screen_saver_mode, Device.screen_saver_lock, Device.is_cover_closed = false, false, false
    powerd.is_fl_on, powerd.fl_was_on, powerd.capacity, powerd.charging = true, true, 72, false
    share.pause_auto_suspend = false
    UI._prevent_standby_count = 0
    W, H, rotation = 1264, 1680, 0
    p.width, p.height = W, H
    ms.state, ms.returned, ms.playback_bar = "playing", 0, p
    plugin._readaloud_browsing_away = false
    plugin._prevented_lid_suspend = nil
    plugin._orig_sleep_cover_closed, plugin._orig_sleep_cover_opened = nil, nil
    connected = true
    p.visible, p.tts_mode = true, nil
    if p:isLockScreenMode() then p:setLockScreenMode(false) end
    if p:isControlsLocked() then p:setControlsLocked(false) end
    p._tiny, p._tall = true, false
    p._none, p._none_open = nil, nil
    p:_applyMinimizedGeometry()
    for k in pairs(counts) do counts[k] = 0 end
    settings_writes = 0
    UI:show(reader)
    UI:show(p)
    App._installSleepCoverOverride(plugin)
    LockScreen.install(plugin)
    UI:repaint()
    screen_log = {}
end

local function powerPress(hold)
    UI.event_handlers.PowerPress()
    advance(hold or 0.2)
    UI.event_handlers.PowerRelease()
end
local function gesture(kind, x, y)
    return p:handleEvent{ handler = "onGesture", args = { { ges = kind, pos = { x = x, y = y } } } }
end
local function at(r) return r.x + math.floor(r.w / 2), H - 416 + r.y + math.floor(r.h / 2) end

local real_setDirty = UI.setDirty
--- Holds released: the light, auto-sleep, standby, the filter, the timers.
local function checkReleased(what, light)
    check(not LockScreen.isLocked(), what .. ": unlocked")
    check(powerd.is_fl_on == light, what .. ": light " .. tostring(light))
    check(share.pause_auto_suspend == false, what .. ": KOReader's auto-sleep back")
    check(UI._prevent_standby_count == 0, what .. ": standby allowed again")
    check(UI.setDirty == real_setDirty, what .. ": setDirty restored")
    check(not PS.isActive(), what .. ": paused-sleep timers off")
    check(not inStack(lockWindow() or {}) and not stackNames():find("audiobook_lock_screen"), what .. ": window gone")
    check(not p:isLockScreenMode(), what .. ": the player left lock-screen mode")
    check(UI.event_handlers.UsbPlugIn and not tostring(debug.getinfo(UI.event_handlers.UsbPlugIn, "S").source):find("lockscreen"),
        what .. ": USB handler restored")
end

-- ════════════════════════════════════════════════════════════════════════
-- 1. Not playing: power and cover behave as before.
reset()
ms.state = "paused"
powerPress()
check(counts.sleeps == 1 and not LockScreen.isLocked(), "paused: the power press sleeps as before")
resumeHandler()
reset()
ms.state = "paused"
UI.event_handlers.SleepCoverClosed()
check(counts.sleeps == 1 and not LockScreen.isLocked(), "paused: the cover sleeps as before")
UI.event_handlers.SleepCoverOpened()
check(counts.wakes == 1, "paused: the cover wakes as before")
-- Text-to-speech keeps the old behavior (it has no taller bar).
reset()
p.tts_mode = true
powerPress()
check(counts.sleeps == 1 and not LockScreen.isLocked(), "text-to-speech: the power press sleeps as before")
p.tts_mode = nil

-- 2. A 2 s hold, while playing: unchanged from stock (KOReader powers off).
reset()
powerPress(2.1)
check(counts.poweroff == 1 and not LockScreen.isLocked() and counts.sleeps == 0,
    "a long press: unchanged from stock (power-off), no lock")

-- 2b. Locked, a 2 s hold: unchanged from stock. The power-off runs during
-- the hold; the lock code neither unlocks nor locks first.
reset()
powerPress()
UI:repaint()
UI.event_handlers.PowerPress()
advance(2.1)
check(counts.poweroff == 1 and LockScreen.isLocked() and counts.sleeps == 0,
    "locked, a 2 s hold: stock power-off, no unlock first")
UI.event_handlers.PowerRelease()
check(LockScreen.isLocked() and counts.sleeps == 0 and powerd.is_fl_on == false,
    "its release is KOReader's: no unlock, no lock, the light still off")
LockScreen.uninstall(plugin) -- the power-off's Close reaches main.lua's CloseDocument
check(not LockScreen.isLocked() and powerd.is_fl_on == false and powerd.fl_was_on == true,
    "powering off: the light stays off; the user's light is kept for the boot")
check(share.pause_auto_suspend == false and UI._prevent_standby_count == 0, "powering off: holds released")

-- 3. A short press while playing locks.
reset()
cover_loads = 0
local stock_paints = reader.paints or 0
powerPress()
check(LockScreen.isLocked(), "a short press while playing locks")
check(counts.sleeps == 0 and counts.poweroff == 0, "no sleep, no power-off")
check(powerd.is_fl_on == false and powerd.fl_was_on == true, "light off; the wake and unlock know it was on")
check(share.pause_auto_suspend == true and UI._prevent_standby_count == 1, "auto-sleep and standby held off")
check(PS.isActive(), "the paused-sleep timers run")
check(stackNames() == "reader,audiobook_lock_screen,player", "lock screen above the reader, the player on top: " .. stackNames())
check(p:isLockScreenMode() and p:isExpanded() and not bar.L.collapse, "the bar: lock-screen mode, expanded, no ⌄")
check(opts.corner_audio_player == true, "the corner choice is not saved")
local sent, painted = UI:repaint()
check(#sent == 1 and sent[1].mode == "full" and sent[1].region.w == W and sent[1].region.h == H,
    "entering: one full refresh")
check((reader.paints or 0) == stock_paints, "the reader is not painted under the lock screen")
local win = lockWindow()
check(painted[1] == win and painted[2] == p, "the lock screen and the bar are painted")
check(cover_loads == 1 and win.cover_rect and win.cover_rect.y - win.cover_rect.edge == 120,
    "the cover at the mock's top (60 css px)")
check(win.cover_rect.h == 1036 and win.cover_rect.w == 691 and win.cover_rect.x == math.floor((W - 691) / 2),
    "the standalone cover fits the box with its border, aspect kept")
check(win.cover_rect.y + win.cover_rect.h + win.cover_rect.edge + 104 == H - 416, "52 css px above the bottom player")
check(win.clock_rect.x == 48 and win.clock_rect.y == 32 and win._clock_str == "09:41", "the clock, top left")
check(win.battery_rect.x + win.battery_rect.w == W - 48 and win._bat_level == 72, "the battery, top right")

local function checkSquareBorder(window)
    local bb, cover = canvas(), window.cover_rect
    window:paintTo(bb, 0, 0)
    local edge = cover.edge
    for _, call in ipairs(bb.calls) do
        if call[1] == "paintBorder" and call[2] == cover.x - edge and call[3] == cover.y - edge then
            check((call[8] or 0) == 0, "the standalone cover border has square corners")
            return
        end
    end
    check(false, "the standalone cover border was painted")
end
checkSquareBorder(win)

-- 4. Only taps inside the round light button and on bar controls work.
local n_g = #reader_gestures
powerd.fl_intensity, powerd.fl_warmth = 37, 64
gesture("tap", 672, 92) -- inside the bounding square but outside the circle
gesture("tap", 674, 52)
gesture("hold", 632, 52)
gesture("hold_release", 632, 52)
gesture("swipe", 632, 52)
check(not powerd.is_fl_on and #reader_gestures == n_g, "misses and other gestures are swallowed")
check(gesture("tap", 632, 52) and powerd.is_fl_on, "the sun turns the light on")
check(gesture("tap", 632, 52) and not powerd.is_fl_on, "the second tap turns it off")
check(powerd.fl_intensity == 37 and powerd.fl_warmth == 64 and powerd.fl_was_on and settings_writes == 0,
    "the light level, warmth and wake state are untouched")
check(gesture("tap", 600, 500) and #reader_gestures == n_g, "a tap on the cover is ignored")
check(gesture("swipe", 600, 300) and #reader_gestures == n_g, "a swipe is ignored")
check(gesture("hold", 100, 60) and #reader_gestures == n_g, "a hold on the clock row is ignored")
gesture("hold_release", 100, 60)
local L = bar.L
local x, y = at(L.play)
check(gesture("tap", x, y) and ms.state == "paused", "the play pill pauses")
check(LockScreen.isLocked() and PS.isActive(), "paused: still locked, timers run")
check(gesture("tap", x, y) and ms.state == "playing", "and plays again")

-- 5. Page keys reach the reader; the page buttons find the player in front.
local n_k = #reader_keys
p:handleEvent{ handler = "onKeyPress", args = { { RPgFwd = true, key = "RPgFwd" } } }
check(#reader_keys == n_k + 1, "a page key goes on to the reader")
check(PageButtons.player() == p, "the page buttons still drive the player while locked")

-- 6. The book advances underneath with no refresh.
UI:repaint()
local before = reader.paints or 0
UI:setDirty(reader, "partial")                                    -- a page turn
UI:setDirty(reader, function() return "ui", Geom:new{ x = 0, y = 200, w = W, h = 90 } end) -- the sentence
UI:setDirty("all", "ui")                                          -- MediaSync's relayout
UI:setDirty(reader, "full")                                       -- the periodic full flash
sent, painted = UI:repaint()
check(#sent == 0 and #painted == 0, "page turns, highlight and relayouts send nothing to the panel")
check((reader.paints or 0) == before and UI._dirty[reader], "the reader is not painted, but stays marked")
-- The bar's own ticks still go out, in the bar.
p:updateTimeDisplay(725, 2470)
sent = UI:repaint()
check(#sent >= 1, "the bar's clock ticks")
for _, r in ipairs(sent) do
    check(r.region.y >= H - 416 and r.mode == "fast", "only inside the bar, fast")
end
-- The player's form-change path ("all" with a region) repaints the bar only.
UI:setDirty("all", function() return "ui", Geom:new{ x = 0, y = H - 416, w = W, h = 416 } end)
sent, painted = UI:repaint()
check(#sent == 1 and sent[1].region.y == H - 416 and sent[1].mode == "ui", "a bounded 'all' stays bounded")
check(painted[1] == win, "and never paints the reader")

-- 7. The clock: once a minute, its own rectangle.
UI:repaint()
local before_clock = win._clock_str
advance(60 - math.floor(clock) % 60 - 1.5)
sent = UI:repaint()
check(#sent == 0 and win._clock_str == before_clock, "nothing inside the minute")
advance(2)
sent = UI:repaint()
check(#sent == 1 and sent[1].mode == "ui" and win._clock_str == os.date("%H:%M", BASE + math.floor(clock))
    and win._clock_str ~= before_clock, "the next minute: one refresh")
check(sent[1].region.y == win.clock_rect.y and sent[1].region.h == win.clock_rect.h
    and sent[1].region.x == win.clock_rect.x and sent[1].region.w <= W / 2, "in the clock's rectangle")
powerd.capacity = 71
advance(60)
sent = UI:repaint()
check(#sent == 2, "clock and battery the same minute: two small rectangles")
advance(60)
sent = UI:repaint()
check(#sent == 1 and sent[1].region.x < win.clock_rect.x + win.clock_rect.w, "the clock again")
powerd.capacity = 70
advance(30)
check(#UI:repaint() == 0, "a battery change waits for the minute")
advance(30)
sent = UI:repaint()
check(#sent == 2, "clock and battery: two small rectangles")

-- 8. Controls lock: the bar's lock works as built, nothing else changes.
x, y = at(L.lock)
check(gesture("tap", x, y) and p:isControlsLocked(), "the Lock chip locks the controls")
x, y = at(L.play)
check(gesture("tap", x, y) and ms.state == "playing", "a locked control ignores taps")
check(gesture("tap", 600, 500) and #reader_gestures == n_g, "outside: still ignored")
UI:repaint()
x, y = at(L.lock)
gesture("touch", x, y); advance(0.25)
sent = UI:repaint()
check(#sent == 1 and sent[1].mode == "fast" and sent[1].region.w == L.lock.w, "hold fill: the chip only")
advance(0.3)
check(not p:isControlsLocked(), "500 ms hold unlocks the controls")
gesture("hold_release", x, y)
check(LockScreen.isLocked(), "still on the lock screen")
UI:repaint()

-- 9. Another short press unlocks: one full refresh to the page.
local hooks_before = UI.hook_calls
powerPress()
sent, painted = UI:repaint()
checkReleased("power unlock", true)
check(#sent == 1 and sent[1].mode == "full" and sent[1].region.w == W, "leaving: one full refresh")
check(painted[1] == reader, "the page is painted")
check(stackNames() == "reader,player", "the stack is as it was")
check(p._tiny and not p:isExpanded(), "the player is back to the corner")
check(UI.hook_calls == hooks_before + 1, "KOReader's auto-sleep counts from the unlock")
check(ms.returned == 0, "following narration: no jump needed")
check(settings_writes == 0, "nothing was saved")
check(#tasks == 0 or (function() for _, t in ipairs(tasks) do if t.fn ~= nil then return false end end return true end)(),
    "no clock left scheduled")

-- A temporary light must not become the reader's light on unlock or wake.
for _, sleep in ipairs{ false, true } do
    reset()
    powerd.is_fl_on, powerd.fl_was_on = false, false
    powerPress()
    UI:repaint()
    gesture("tap", 632, 52)
    check(powerd.is_fl_on and not powerd.fl_was_on, "the light is on just for the lock screen")
    if sleep then
        suspendHandler()
        check(not powerd.is_fl_on and not powerd.fl_was_on, "suspend leaves the light off")
        resumeHandler()
    else
        powerPress()
    end
    checkReleased("light originally off", false)
    check(powerd.fl_intensity == 37 and powerd.fl_warmth == 64 and settings_writes == 0, "levels unchanged")
end

-- 10. Browsed away: the unlock goes back to the sentence first, then one refresh.
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
powerPress()
check(ms.returned == 1 and LockScreen.isLocked(), "back to the narrated sentence, still covered")
sent = UI:repaint()
check(#sent == 0, "the jump draws nothing")
advance(0.31)
sent = UI:repaint()
check(#sent == 0, "its highlight repaint draws nothing")
powerPress(0.05)
check(LockScreen.isLocked(), "a press during that wait does not re-lock or double-unlock")
advance(0.2)
sent, painted = UI:repaint()
checkReleased("browsed-away unlock", true)
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "then one full refresh to that page")

-- 10b. A sleep during that wait: everything released at once, the reveal dropped.
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
powerPress()
check(LockScreen.isLocked() and LockScreen.state().unlocking, "waiting for the page to settle")
UI:suspend()
advance(0)
check(counts.sleeps == 1, "a real sleep in the wait")
checkReleased("sleep during the wait", false)
local function fullsIn(list)
    local n = 0
    for _, r in ipairs(list) do if r.mode == "full" then n = n + 1 end end
    return n
end
screen_log = {}
advance(1)
UI:repaint()
check(fullsIn(screen_log) == 0 and inStack(screensaver), "the dropped reveal draws nothing under the sleep screen")
resumeHandler()
UI:repaint()
-- The book closed during the wait.
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
powerPress()
LockScreen.uninstall(plugin)
checkReleased("closed during the wait", true)
UI:repaint()
screen_log = {}
advance(1)
UI:repaint()
check(fullsIn(screen_log) == 0, "the dropped reveal sends nothing later")
-- The cover closed again during the wait: stays locked.
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
powerPress()
UI.event_handlers.SleepCoverClosed()
advance(1)
check(LockScreen.isLocked() and not LockScreen.state().unlocking and counts.sleeps == 0,
    "the cover closed in the wait: still locked")
UI.event_handlers.SleepCoverOpened()
advance(1)
check(not LockScreen.isLocked(), "opening it unlocks")

-- 10c. The way back fails: tried once more, then another way, and only then
-- the page. Never shown as following narration when it doesn't.
local real_return = ms.returnToNarration
local tries = 0
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
ms.returnToNarration = function(self)
    tries = tries + 1
    if tries == 1 then return false end
    return real_return(self)
end
powerPress()
check(tries == 2 and LockScreen.isLocked(), "a failed return is tried once more, still covered")
advance(0.5)
sent, painted = UI:repaint()
checkReleased("refocused on the retry", true)
check(not plugin._readaloud_browsing_away and LockScreen.lastRefocus() == true, "the page follows narration")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "then one full refresh to the page")
-- Reported done, but the view did not land (still browsing away after the wait).
tries = 0
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
ms.returnToNarration = function(self)
    tries = tries + 1
    if tries == 1 then
        plugin._readaloud_browsing_away = false
        UI:scheduleIn(0.35, function() plugin._readaloud_browsing_away = true end)
        return true
    end
    return real_return(self)
end
powerPress()
advance(0.5)
check(tries == 2 and LockScreen.isLocked() and #UI:repaint() == 0, "it did not land: tried again, still covered")
advance(0.5)
UI:repaint()
check(not LockScreen.isLocked() and not plugin._readaloud_browsing_away, "then shown, on the sentence")
-- Both fail (false, then an error): the sentence at the audio's time.
tries = 0
reset()
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
local navs, views = {}, 0
ms.returnToNarration = function()
    tries = tries + 1
    if tries == 1 then return false end
    error("no cue")
end
ms.timing_data = { { fragment_id = "s1" }, { fragment_id = "s2" } }
ms.media_engine = { getPosition = function() return 42 end }
ms._findSentenceAtTime = function(_, t) return t == 42 and 2 or nil end
ms.navigateToSentenceEntry = function(_, entry)
    navs[#navs + 1] = entry.fragment_id
    UI:setDirty(reader, "partial")
    return true
end
ms.refreshCueForView = function() views = views + 1; plugin._readaloud_browsing_away = false end
powerPress()
check(tries == 2 and navs[1] == "s2" and LockScreen.isLocked(), "both failed: the sentence at the audio's time, covered")
check(#UI:repaint() == 0, "that jump draws nothing")
advance(0.5)
sent, painted = UI:repaint()
check(views == 1 and not LockScreen.isLocked() and not plugin._readaloud_browsing_away,
    "checked against the view, then shown")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "one full refresh to the page")
-- Every way fails: shown as browsed away, with the return target up.
tries = 0
reset()
p:setReturnHint(false)
powerPress()
UI:repaint()
plugin._readaloud_browsing_away = true
ms.navigateToSentenceEntry = function() return false end
powerPress()
sent, painted = UI:repaint()
check(tries == 2 and not LockScreen.isLocked() and LockScreen.lastRefocus() == false, "no way back: unlocked")
check(plugin._readaloud_browsing_away == true and p._return_hint_active, "shown as browsed away, the return target up")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "one full refresh")
ms.returnToNarration, ms.navigateToSentenceEntry, ms.refreshCueForView = real_return, nil, nil
ms.timing_data, ms.media_engine, ms._findSentenceAtTime = nil, nil, nil
p:setReturnHint(false)

-- 11. The cover: closing locks, a press under it does nothing, opening unlocks.
reset()
UI.event_handlers.SleepCoverClosed()
check(LockScreen.isLocked() and counts.sleeps == 0 and Device.is_cover_closed == true,
    "closing the cover while playing locks (no sleep)")
check(not plugin._prevented_lid_suspend, "the old lid block is not used")
UI:repaint()
powerPress()
check(LockScreen.isLocked() and counts.sleeps == 0, "a press under the closed cover changes nothing")
UI.event_handlers.SleepCoverOpened()
sent = UI:repaint()
checkReleased("cover unlock", true)
check(Device.is_cover_closed == false and counts.wakes == 0, "opening unlocks, no resume")
check(#sent == 1 and sent[1].mode == "full", "one full refresh")
-- Locked by power, then the cover closes and opens: unlocks on open.
reset()
powerPress()
UI.event_handlers.SleepCoverClosed()
check(LockScreen.isLocked() and counts.sleeps == 0, "cover over a power lock: stays locked")
UI.event_handlers.SleepCoverOpened()
check(not LockScreen.isLocked(), "opening it unlocks")

-- 12. Paused while locked: the 15-minute timer sleeps; the wake shows the page.
reset()
powerPress()
UI:repaint()
plugin._prevented_lid_suspend = true -- as if the old lid block were up
ms.state = "paused"
PS.notePlayState(false)
advance(899)
check(LockScreen.isLocked() and counts.sleeps == 0, "paused: locked, no sleep before 15 min")
screen_log = {}
advance(2)
check(counts.sleeps == 1, "paused 15 min: real sleep")
check(plugin._prevented_lid_suspend == false, "before_sleep cleared the lid block")
check(not LockScreen.isLocked() and not stackNames():find("audiobook_lock_screen"), "the lock ended at the Suspend")
check(share.pause_auto_suspend == false and UI._prevent_standby_count == 0, "auto-sleep and standby released")
check(powerd.fl_was_on == true, "the wake will restore the light")
local fulls = 0
for _, r in ipairs(screen_log) do if r.mode == "full" then fulls = fulls + 1 end end
check(#screen_log == 1 and fulls == 1, "only the sleep screen's own refresh: " .. #screen_log)
check(#UI:repaint() == 0, "the quiet unlock sends nothing after it")
check(PS.wokeFromTimeout(), "the wake is marked as the timer's")
resumeHandler()
sent, painted = UI:repaint()
check(powerd.is_fl_on and not LockScreen.isLocked(), "awake: light on, not locked")
check(painted[1] == reader and stackNames() == "reader,player", "the wake shows the book page")
check(p._tiny and not p:isLockScreenMode(), "the player in its book form")
-- A power press now is an ordinary press again (narration paused): sleep.
powerPress()
check(counts.sleeps == 2 and not LockScreen.isLocked(), "after the wake, paused: the press sleeps as before")
resumeHandler()

-- 12b. A sleep with no sleep screen ("leave the screen as it is"): the page
-- is drawn under the dark light before the device sleeps.
reset()
powerPress()
UI:repaint()
local saved_suspend = UI.event_handlers.Suspend
UI.event_handlers.Suspend = function()
    counts.sleeps = counts.sleeps + 1
    Device.screen_saver_mode = true
    UI:broadcastEvent{ handler = "onSuspend", args = {} }
end
UI:suspend()
advance(0)
sent, painted = UI:repaint()
check(not LockScreen.isLocked() and powerd.is_fl_on == false, "no sleep screen: unlocked, light stays off")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "the page is drawn once before the sleep")
Device.screen_saver_mode = false
UI.event_handlers.Suspend = saved_suspend

-- 13. Headphones or speaker gone while locked (the R76 pause): 5 minutes.
reset()
powerPress()
ms.state = "paused"
connected = false
PS.noteConnection(false)
advance(299)
check(LockScreen.isLocked() and counts.sleeps == 0, "output dropped: still locked")
advance(2)
check(counts.sleeps == 1 and not LockScreen.isLocked(), "5 min without output: real sleep, lock ended")
resumeHandler()

-- 14. The sleep timer: pausing keeps the lock; "suspend device" ends it quietly.
reset()
powerPress()
p:updateSleepTimer(60, true)
UI:repaint()
ms.state = "paused"                        -- the chip's timer ran out and paused
PS.notePlayState(false)
p:updateSleepTimer(0, false)
check(LockScreen.isLocked() and PS.isActive(), "the sleep timer paused: still locked, timers run")
UI:suspend()                               -- its "suspend device" choice
advance(0)
check(counts.sleeps == 1 and not LockScreen.isLocked(), "a sleep by another path ends the lock")
check(not PS.wokeFromTimeout(), "not marked as the timer's wake")
resumeHandler()
sent, painted = UI:repaint()
check(painted[1] == reader, "the wake shows the book page")

-- 15. End of book: the bar stays (stopped) -> locked; the bar goes -> unlock.
reset()
powerPress()
UI:repaint()
ms.state = "stopped"
PS.notePlayState(false)
check(LockScreen.isLocked(), "end of book, bar kept: still locked")
advance(901)
check(counts.sleeps == 1 and not LockScreen.isLocked(), "and the 15 minutes apply")
resumeHandler()
reset()
powerPress()
UI:repaint()
ms.state = "stopped"
p:hide()
ms.playback_bar = nil
advance(0)
sent, painted = UI:repaint()
checkReleased("bar gone", true)
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "the bar gone: one full refresh to the page")
p.visible = true
-- A chapter end while locked: the title row repaints, nothing else.
reset()
powerPress()
UI:repaint()
p:updateChapterTitle("9. Chapter Nine")
UI:setDirty("all", "ui") -- the page relayout of the new chapter
sent = UI:repaint()
check(#sent == 1 and sent[1].region.y == H - 416 + L.r1.y and sent[1].region.h == L.r1.h,
    "chapter end: the title row only")
check(LockScreen.isLocked(), "still locked")

-- 16. Rotation while locked: one full refresh, laid out again, still locked.
UI:repaint()
W, H, rotation = 1680, 1264, 1
p.width, p.height = W, H
p:_doRebuild(W, H)
UI:onRotation()
check(LockScreen.isLocked() and win ~= nil, "rotated: still locked")
win = lockWindow()
local last = screen_log[#screen_log]
check(last and last.mode == "full" and last.region.w == W, "rotation: one full refresh")
check(win.dimen.w == 1680 and win.cover_rect and win.cover_rect.h <= 1264 - 416 - 120 - 104 + 1,
    "the cover fits the landscape room")
checkSquareBorder(win)
gesture("tap", 632, 52)
check(not powerd.is_fl_on, "portrait light target is gone")
gesture("tap", 840, 52)
check(powerd.is_fl_on, "the light is centered in landscape")
UI:setDirty(reader, "partial")
check(#UI:repaint() == 0, "and the page stays covered after it")
W, H, rotation = 1264, 1680, 0
p.width, p.height = W, H
p:_doRebuild(W, H)
UI:onRotation()
checkSquareBorder(win)
LockScreen.unlock("test")
UI:repaint()

-- 17. A charger while locked: charging only, no USB-storage popup.
reset()
powerPress()
UI:repaint()
powerd.charging = true
UI.event_handlers.UsbPlugIn()
check(counts.mass_storage == 0 and counts.charging == 1, "plugged in while locked: no storage popup")
check(Device.screen_saver_lock == false, "the flag is back")
sent = UI:repaint()
check(#sent == 1 and sent[1].mode == "ui" and sent[1].region.y == win.battery_rect.y, "the battery shows it")
check(LockScreen.isLocked() and counts.sleeps == 0, "still locked, awake")
LockScreen.unlock("test")
UI.event_handlers.UsbPlugIn()
check(counts.mass_storage == 1, "unlocked: the plug behaves as before")

-- 18. The book closes while locked (main.lua's CloseDocument).
reset()
powerPress()
UI:repaint()
LockScreen.uninstall(plugin)
sent = UI:repaint()
checkReleased("book closed", true)
check(#sent <= 1, "no extra refresh of its own")
check(UI.event_handlers.PowerRelease and not LockScreen.isLocked(), "power hook removed with the last owner")
powerPress()
check(counts.sleeps == 1, "after the close the press is stock")
resumeHandler()

-- 19. The window closed by someone else (KOReader tearing down).
reset()
powerPress()
UI:repaint()
UI:close(lockWindow())
checkReleased("window closed", true)

-- 20. A failed lock leaves nothing held, and a sheet as it was.
reset()
local kept = Widget:new{ name = "kept" }
UI:show(kept)
local orig_mode = p.setLockScreenMode
p.setLockScreenMode = function(self, on) if on then error("boom") end return orig_mode(self, on) end
powerPress()
p.setLockScreenMode = orig_mode
check(counts.sleeps == 1, "a failed lock falls back to the stock sleep")
check(inStack(kept), "a failed lock leaves the sheet open")
resumeHandler()
checkReleased("failed lock", true)

-- 21. A sheet open over the book: the lock screen covers it, and the unlock
-- shows the page (the sheet closes). What is on screen: the windows from
-- the topmost full-screen one up.
local function onScreen()
    local stack, start = UI._window_stack, 1
    for i = #stack, 1, -1 do if stack[i].widget.covers_fullscreen then start = i; break end end
    local t = {}
    for i = start, #stack do
        local w = stack[i].widget
        t[#t + 1] = w.name or (w == p and "player") or "?"
    end
    return table.concat(t, ",")
end
reset()
local sheet = Widget:new{ name = "sheet", covers_fullscreen = false }
function sheet:onCloseWidget() self.closed = true end
UI:show(sheet)
UI:repaint()
powerPress()
check(onScreen() == "audiobook_lock_screen,player", "locked: the lock screen and the bar: " .. onScreen())
UI:repaint()
powerPress()
sent, painted = UI:repaint()
check(onScreen() == "reader,player", "unlocked: the page and the player on screen: " .. onScreen())
check(sheet.closed and not inStack(sheet), "the sheet closed")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "one full refresh, the page painted")
-- The chapter list closes through MediaSync's own closer.
reset()
local menu = Widget:new{ name = "chapters" }
ms._chapter_menu_window = menu
ms._closeModalMenu = function(self)
    local w = self._chapter_menu_window
    self._chapter_menu_window = nil
    UI:close(w)
end
UI:show(menu)
powerPress()
UI:repaint()
powerPress()
UI:repaint()
check(ms._chapter_menu_window == nil and onScreen() == "reader,player", "the chapter list closed by its owner: " .. onScreen())
ms._closeModalMenu = nil
-- Opened from the lock screen (the bar's title row), then unlocked.
reset()
powerPress()
UI:repaint()
local sheet2 = Widget:new{ name = "sheet2" }
UI:show(sheet2)
check(onScreen() == "audiobook_lock_screen,player,sheet2", "a sheet from the lock screen: " .. onScreen())
UI:repaint()
powerPress()
sent, painted = UI:repaint()
check(onScreen() == "reader,player" and #sent == 1 and sent[1].mode == "full", "unlocked: the page: " .. onScreen())
-- A real sleep while locked: the wake shows the page, not the sheet.
reset()
local sheet3 = Widget:new{ name = "sheet3" }
UI:show(sheet3)
powerPress()
UI:repaint()
UI:suspend()
advance(0)
check(not LockScreen.isLocked() and not inStack(sheet3), "the sleep closed the sheet under the sleep screen")
check(#UI:repaint() == 0, "and drew nothing")
resumeHandler()
UI:repaint()
check(onScreen() == "reader,player", "the wake shows the page: " .. onScreen())
-- A dialog holding typed text stays, with its keyboard.
reset()
local note = Widget:new{ name = "note", _input_widget = {} }
local kb = Widget:new{ name = "VirtualKeyboard" }
UI:show(note)
UI:show(kb)
powerPress()
UI:repaint()
powerPress()
UI:repaint()
check(onScreen() == "reader,player,note,VirtualKeyboard", "typed text kept: " .. onScreen())
UI:close(kb)
UI:close(note)

-- 21b. No player (R79): nothing on screen while narration plays; the lock
-- screen still shows the bar, and the unlock gives nothing back, with the
-- page keys working throughout.
reset()
p._tiny, p._tall, p._none = false, true, true
p:_applyMinimizedGeometry()
UI:repaint()
check(p:isNoPlayer() and not p:isExpanded() and PageButtons.player() == p, "No player: page keys drive narration")
powerPress()
check(LockScreen.isLocked() and stackNames() == "reader,audiobook_lock_screen,player",
    "No player: a short press locks: " .. stackNames())
check(p:isLockScreenMode() and p:isExpanded() and not p:isNoPlayer(), "the lock screen shows the bar")
sent, painted = UI:repaint()
check(#sent == 1 and sent[1].mode == "full" and painted[2] == p, "one full refresh; the bar is painted")
x, y = at(bar.L.play)
check(gesture("tap", x, y) and ms.state == "paused", "its play pill pauses")
gesture("tap", x, y)
powerPress()
sent, painted = UI:repaint()
check(not LockScreen.isLocked() and p:isNoPlayer() and not p:isExpanded(), "unlocked: No player again")
check(#sent == 1 and sent[1].mode == "full" and painted[1] == reader, "one full refresh to the page")
check(PageButtons.player() == p, "page keys still drive narration")
check(settings_writes == 0, "nothing saved")

-- 22. Nothing is persisted: no settings were written by any lock or unlock.
check(settings_writes == 0, "no settings written: " .. settings_writes)

-- 23. Pinned Kobo power code, including the Libra Colour's delayed ramps.
-- Only the lamp, clock and suspend notifications are simulated.
local frontend = assert(arg[2] or os.getenv("KOREADER_STOCK")) .. "/frontend/"
package.loaded["ui/time"] = { s = function(t) return t end }
package.loaded["optmath"], package.loaded["device/kobo/nickel_conf"] = {}, {}
package.loaded["device/sysfs_light"], package.loaded["ffi/rtc"] = {}, { HCToSys = noop }
package.loaded["device/generic/powerd"] = dofile(frontend .. "device/generic/powerd.lua")
local KoboPowerD = dofile(frontend .. "device/kobo/powerd.lua")
local lamp
Device.frontlight_settings = { ramp_delay = 0.025, ramp_off_delay = 0, delay_ramp_start = true }
Device.hasNaturalLightMixer = function() return true end
Device._beforeSuspend = function() UI:broadcastEvent{ handler = "onSuspend", args = {} } end
Device._afterResume = function() UI:broadcastEvent{ handler = "onResume", args = {} } end
local function lockWithLamp(level, on)
    reset()
    lamp = on and level or 0
    powerd = setmetatable({
        device = Device, fl = { setBrightness = function(_, n) lamp = n end },
        is_fl_on = on, fl_was_on = on, fl_intensity = level, fl_warmth = 64, hw_intensity = lamp,
        getCapacity = powerd.getCapacity, isCharging = powerd.isCharging,
    }, { __index = KoboPowerD })
    powerd:UIManagerReadyHW(UI)
    powerPress()
    UI:repaint()
    advance(1)
    check(LockScreen.isLocked() and lamp == 0, "entered with light off")
end
lockWithLamp(37, true)
gesture("tap", 632, 52)
advance(1)
check(lamp == 37, "sun restores the saved brightness")
UI.event_handlers.SleepCoverClosed()
gesture("tap", 632, 52)
advance(120)
check(LockScreen.isLocked() and lamp == 0, "cover closed over the sun turns the lamp off")
UI.event_handlers.SleepCoverOpened()
advance(1)
check(lamp == 37 and not LockScreen.isLocked(), "opening restores the original light")

for _, unlock in ipairs{ false, true } do
    lockWithLamp(1, false)
    gesture("tap", 632, 52)
    advance(0) -- the first ramp step would still be queued at 1%
    if unlock then LockScreen.unlock("immediate") else gesture("tap", 632, 52) end
    advance(1)
    check(lamp == 0, unlock and "immediate unlock at 1%" or "second tap at 1%")
end

-- A stock ramp queued before Suspend has no running flag until the next tick.
lockWithLamp(1, false)
powerd:turnOnFrontlight()
powerd:beforeSuspend()
advance(1)
check(lamp == 0, "a queued ramp cannot light the sleeping screen")

for _, on in ipairs{ false, true } do
    lockWithLamp(37, on)
    gesture("tap", 632, 52)
    advance(1)
    -- Exercise both the second tap and an already running stock ramp.
    if on then powerd:turnOffFrontlight() else gesture("tap", 632, 52) end
    advance(0.03)
    if on then check(lamp == 20, "stock fade in progress at suspend") end
    powerd:beforeSuspend()
    advance(1)
    check(lamp == 0 and not LockScreen.isLocked(), "sleep during fade leaves no light: " .. lamp)
    powerd:afterResume()
    advance(1)
    check(lamp == (on and 37 or 0) and powerd.fl_was_on == on, "wake restores the pre-lock light: " .. lamp)
    check(powerd.fl_intensity == 37 and powerd.fl_warmth == 64 and settings_writes == 0, "saved levels kept")
end

-- The shared Hardcover painter fits wide and narrow artwork in either orientation.
local dataStorage = package.loaded.datastorage
local renderImage = package.loaded["ui/renderimage"]
local originalScale = renderImage.scaleBlitBuffer
local function coverBuffer(w, h)
    return {
        frees = 0,
        getWidth = function(self) assert(self.frees == 0); return w end,
        getHeight = function(self) assert(self.frees == 0); return h end,
        free = function(self) self.frees = self.frees + 1 end,
    }
end
local barStub = { getTallBar = function() return { getSize = function() return { h = 416 } end } end }
local standalonePatches = dataStorage.getPatchesDir
dataStorage.getPatchesDir = function() return assert(arg[3]) .. "/patches" end
for _, dimensions in ipairs{ { 1264, 1680 }, { 1680, 1264 } } do
    W, H = unpack(dimensions)
    for _, size in ipairs{ { 930, 600 }, { 440, 1000 } } do
        local cw, ch = unpack(size)
        local window = LockScreen.LockWindow.new{ player = barStub, cover_bb = coverBuffer(cw, ch) }
        local box, r = window.cover_box, window.cover_rect
        check(r.dx > 0 and r.dy > 0 and r.edge == 0, "the shared Hardcover painter supplies the binding")
        local left = r.x - box.x
        local right = box.x + box.w - (r.x + r.w + r.dx)
        check(left >= 0 and right >= 0 and math.abs(left - right) <= 1, "the full binding is centered")
        check(r.y - r.dy == box.y and r.y + r.h <= box.y + box.h, "the binding fits above the bottom player")
        check(math.abs(r.w - r.h * cw / ch) <= 1, "the artwork keeps its aspect ratio")
        for _, night in ipairs{ false, true } do
            Screen.night_mode = night
            local bb = canvas()
            window:paintTo(bb, 0, 0)
            local back, face, front
            for i, call in ipairs(bb.calls) do
                if call[1] == "paintRectRGB32" and call[2] == r.x + r.w and not back then
                    back = i
                    check(call[6] == (night and BB.COLOR_WHITE or BB.COLOR_BLACK), "the board follows Night mode")
                elseif call[1] == "blitFrom" and call[2] == window._scaled then
                    face = i
                elseif call[1] == (night and "lightenRect" or "darkenRect")
                        and call[2] == r.x and call[3] == r.y then
                    front = i
                end
            end
            check(back and face and front and back < face and face < front, "paint the binding around the cover face")
        end
        window:free()
    end
end
W, H = 1264, 1680
Screen.night_mode = false
hardcover_enabled = false
local flat = LockScreen.LockWindow.new{ player = barStub, cover_bb = coverBuffer(600, 900) }
checkSquareBorder(flat)
flat:free()
hardcover_enabled = true
dataStorage.getPatchesDir = standalonePatches

-- KOReader can lend back the source in portrait and allocate a new buffer in landscape.
local source = coverBuffer(691, 1036)
local allocated
renderImage.scaleBlitBuffer = function(_, input, w, h, free_orig)
    check(free_orig == false and input.frees == 0, "the scaler borrows a live source buffer")
    if input:getWidth() == w and input:getHeight() == h then return input end
    allocated = coverBuffer(w, h)
    return allocated
end
local window = LockScreen.LockWindow.new{ player = barStub, cover_bb = source }
check(window._scaled == source, "a matching source is reused")
W, H = 1680, 1264
window:layout()
check(source.frees == 0 and window._scaled == allocated and allocated.frees == 0,
    "rotating retains the source and takes ownership of the resized copy")
W, H = 1264, 1680
window:layout()
check(source.frees == 0 and window._scaled == source and allocated.frees == 1, "relayout releases the resized copy")
renderImage.scaleBlitBuffer = function() error("scaling unavailable") end
window:layout()
check(not window._scaled and not window.cover_rect and source.frees == 0, "failed scaling leaves a live source")
renderImage.scaleBlitBuffer = originalScale
window:free()
window:free()
check(source.frees == 1 and allocated.frees == 1, "each cover buffer is freed once")

if failures > 0 then
    io.stderr:write(failures .. " failure(s)\n")
    os.exit(1)
end
print("kobo-lock-screen: all checks passed")
