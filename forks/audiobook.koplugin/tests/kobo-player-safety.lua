-- run-host: {fork}
-- R79 safety rule: narration is never playing with no way to stop it from the
-- screen. With the real audiobookplayer.lua, playerbar.lua, pagebuttons.lua
-- and main.lua's Open the player (_narrationPlayer, openNarrationPlayer,
-- _applyPlayerOpensAs) on a stubbed KOReader at the Kobo's scale, every
-- combination of
--   * Player opens as: Bottom, Minified, No player, Last used (bar / corner);
--   * the listening lock screen: up or not;
--   * the bar's controls: locked or not;
--   * what happens next: nothing; "Player opens as" changed while playing
--     (each value to each other); ✕; the book closed while playing;
-- ends with narration stopped, or a control on screen that pauses it, or one
-- step to one: a hold on the Lock chip (locked controls), or the reader
-- menu's Open the player (No player). Each way is exercised: the tap or hold
-- lands on the real bar or corner and narration must end up paused.
-- (The real close path in main.lua and mediasync.lua: kobo-player-space.lua 7.)
-- Usage: luajit tests/kobo-player-safety.lua <audiobook.koplugin>
local root = assert(arg[1], "pass the plugin directory")

local failures = 0
local function check(ok, what)
    if not ok then
        failures = failures + 1
        io.stderr:write("FAIL: " .. what .. "\n" .. debug.traceback() .. "\n")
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

-- Stock Geom's combine (v2026.07.1 boundingBox): an empty rectangle counts
-- as its point, so a careless union with No player's rectangle would grow.
local Geom = class()
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:area() return (self.w or 0) * (self.h or 0) end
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

local W, H = 1264, 1680
local Screen = {
    getWidth = function() return W end, getHeight = function() return H end,
    getRotationMode = function() return 0 end,
    scaleBySize = function(_, n) return math.ceil(n * math.min(W, H) / 600) end,
}

local TextWidget = class(Widget)
function TextWidget:init()
    local px = self.face.size
    self.width = math.floor(#self.text * px * 0.55)
    if self.max_width and self.width > self.max_width then self.width = self.max_width end
    self.height = math.floor(px * 1.3)
end
local painted_icons = {}
local ImageWidget = class(Widget)
function ImageWidget:paintTo(_, x, y)
    self.last_paint = { x, y }
    painted_icons[#painted_icons + 1] = { file = self.file, x = x, y = y, w = self.width, h = self.height }
end
function ImageWidget:getSize() return Geom:new{ w = self.width, h = self.height } end

-- UIManager: a window stack, refresh requests, shows (with their refresh).
local dirty, scheduled, shows = {}, {}, {}
local UI = { _window_stack = {} }
function UI:setDirty(obj, cb)
    local m, r
    if type(cb) == "function" then m, r = cb() else m = cb end
    dirty[#dirty + 1] = { mode = m, region = r, obj = obj }
end
function UI:scheduleIn(delay, fn) scheduled[#scheduled + 1] = { delay = delay, fn = fn } end
function UI:unschedule(fn)
    for i = #scheduled, 1, -1 do if scheduled[i].fn == fn then table.remove(scheduled, i) end end
end
function UI:show(w, mode)
    shows[#shows + 1] = { w = w, mode = mode }
    for _, e in ipairs(self._window_stack) do if e.widget == w then return end end
    table.insert(self._window_stack, { widget = w })
end
function UI:close(w)
    for i = #self._window_stack, 1, -1 do
        if self._window_stack[i].widget == w then table.remove(self._window_stack, i) end
    end
    if type(w) == "table" and w.onCloseWidget then w:onCloseWidget() end
end
function UI:isWidgetShown(w)
    for _, e in ipairs(self._window_stack) do if e.widget == w then return true end end
    return false
end

local BB = { COLOR_WHITE = { a = 255 }, COLOR_BLACK = { a = 0 }, COLOR_DARK_GRAY = { a = 85 } }
function BB.Color8(v) return { a = v } end
function BB.ColorRGB32(r, g, b) return { r = r, g = g, b = b } end
local function canvas()
    local calls = {}
    local c = { calls = calls }
    for _, m in ipairs{ "paintRect", "paintRoundedRect", "paintBorder", "paintCircle", "lightenRect",
            "blitFrom", "addblitFrom", "free", "setInverse" } do
        c[m] = function(_, ...) calls[#calls + 1] = { m, ... } end
    end
    function c:getType() return 1 end
    function c:getInverse() return 0 end
    return c
end
BB.new = function() return canvas() end

local Device = { screen = Screen, hasEinkScreen = function() return true end,
    isAndroid = function() return false end }
package.loaded["logger"] = setmetatable({}, { __index = function() return function() end end })
package.loaded["device"] = Device
package.loaded["ui/geometry"] = Geom
package.loaded["ui/size"] = { border = { thin = 1 }, padding = { large = 10 }, line = {}, span = {} }
package.loaded["ui/font"] = { getFace = function(_, _name, size) return { size = Screen:scaleBySize(size) } end }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/widget/textwidget"] = TextWidget
package.loaded["ui/widget/imagewidget"] = ImageWidget
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s, a, b)
    return (s:gsub("%%1", tostring(a)):gsub("%%2", tostring(b))) end }
package.loaded["ffi/blitbuffer"] = BB
table.insert(package.loaders, function(name)
    if name:match("^ui/") then return function() return class(Widget) end end
end)
-- The loading bar (R72) records what it is told.
local loading = {}
package.loaded.fern_loading_bar = {
    set = function(id, v) loading[#loading + 1] = { "set", id, v } end,
    stop = function(id) loading[#loading + 1] = { "stop", id } end,
}

local Player = dofile(root .. "/audiobookplayer.lua")
local PlayerBar = assert(Player.speedModule("playerbar"), "playerbar.lua loads")
local PageButtons = dofile(root .. "/pagebuttons.lua")

-- main.lua's Open the player and the setting's live switch, as the menu calls them.
local Audiobook = dofile(root .. "/main.lua")
for _, fn in pairs(Audiobook) do
    if type(fn) == "function" then
        for i = 1, 200 do
            local name, value = debug.getupvalue(fn, i)
            if not name then break end
            if value == nil and name == "UIManager" then debug.setupvalue(fn, i, UI) end
            if value == nil and name == "Device" then debug.setupvalue(fn, i, Device) end
        end
    end
end

local opts = {}
local ms = { overlay_mode = true, state = "stopped", _reserveMiniBarSpace = function() end }
local plugin = setmetatable({
    media_sync = ms, _init_ok = true,
    getSetting = function(_, k, default) if opts[k] == nil then return default end return opts[k] end,
    setSetting = function(_, k, v) opts[k] = v end,
}, { __index = Audiobook })

local function newPlayer(mode, last_corner)
    opts = { player_opens_as = mode, corner_audio_player = last_corner }
    local p
    p = Player:new{
        plugin = plugin, start_minimized = true, title = "Book", chapter_title = "8. Chapter Eight",
        is_playing = true, volume_pct = 60, playback_speed = 1.0,
        -- MediaSync's own: pause while playing, resume while paused; ✕ stops.
        on_play_pause = function()
            if ms.state == "playing" then ms.state = "paused" elseif ms.state == "paused" then ms.state = "playing" end
            p:setPlaying(ms.state == "playing")
        end,
        on_close = function() ms.state = "stopped"; p:hide() end,
        on_skip_back = function() end, on_skip_forward = function() end,
        on_refocus = function() end, on_chapter_list = function() end, on_volume = function() end,
        chapter_position = function() return 8, 31 end,
    }
    p._dispatchGestureBelow = function() return true end
    p._isEink = function() return true end
    ms.playback_bar, ms.state = p, "playing"
    UI._window_stack = { { widget = { name = "reader" } } }
    p:show()
    return p
end

local function onScreen(p)
    return p.visible and not p.suppressed and UI:isWidgetShown(p)
end
local function paint(p) p:paintTo(canvas(), 0, 0) end
local function gesture(p, kind, x, y)
    return p:handleEvent{ handler = "onGesture", args = { { ges = kind, pos = { x = x, y = y } } } }
end
-- A gesture on a part of the taller bar, where it is drawn.
local function onBar(p, kind, part)
    paint(p)
    local bar = p:getTallBar()
    local r = bar.L[part]
    r = r.hit or r
    local x, y = bar.dimen.x + r.x + math.floor(r.w / 2), bar.dimen.y + r.y + math.floor(r.h / 2)
    if bar:hitAt(x - bar.dimen.x, y - bar.dimen.y) ~= part then return false end
    gesture(p, kind, x, y)
    return true
end
local function onCorner(p, kind, part)
    paint(p)
    local layout = p:_cornerLayout()
    local x = p.dimen.x + (part == "play" and layout.play_x or 0) + 10
    local y = p.dimen.y + math.floor(p.dimen.h / 2)
    if p:_cornerHit(x) ~= part then return false end
    gesture(p, kind, x, y)
    return true
end

--- How narration can be paused from the screen now: 0 = a pause control is
--- on screen, 1 = one step reaches one, nil = no way (or "stopped"). The way
--- is exercised: narration ends up paused, or the call says why not.
local function waysToPause(p)
    if ms.state ~= "playing" then return "stopped" end
    if not onScreen(p) then return nil, "the player window is gone while narration plays" end
    local steps = 0
    if p:isNoPlayer() then
        -- Nothing on screen: the reader menu's entry reads Open the player.
        if plugin:_narrationPlayer() ~= p then return nil, "the menu has no Open the player" end
        if not plugin:openNarrationPlayer() then return nil, "Open the player did nothing" end
        steps = steps + 1
    end
    if p._tiny and not p:isExpanded() then
        if not onCorner(p, "tap", "play") then return nil, "no play button in the corner" end
        return ms.state == "paused" and steps or nil, "the corner's play did not pause"
    end
    if not p:isExpanded() then return nil, "neither the bar nor the corner shows" end
    if p:isControlsLocked() then
        -- The bar's controls are locked: its Lock chip shows; a hold unlocks.
        if not onBar(p, "hold", "lock") or p:isControlsLocked() then return nil, "the Lock chip does not unlock" end
        gesture(p, "hold_release", 0, 0)
        steps = steps + 1
    end
    if not onBar(p, "tap", "play") then return nil, "no play button on the bar" end
    if ms.state ~= "paused" then return nil, "the bar's play did not pause" end
    return steps
end

local FORMS = {
    { "Bottom player", "bottom" }, { "Minified player", "minified" }, { "No player", "none" },
    { "Last used (the bar)", "last", false }, { "Last used (the corner)", "last", true },
}
local SETTINGS = { "bottom", "minified", "none", "last" }
local rows, gaps = {}, 0
local function record(label, p)
    local steps, why = waysToPause(p)
    local ok = steps == "stopped" or (type(steps) == "number" and steps <= 1)
    if not ok then gaps = gaps + 1 end
    check(ok, label .. ": " .. tostring(steps) .. " " .. tostring(why or ""))
    rows[#rows + 1] = label .. " -> " .. (steps == "stopped" and "stopped"
        or steps == 0 and "pause on screen" or steps == 1 and "one step"
        or type(steps) == "number" and (steps .. " steps") or ("no way: " .. tostring(why)))
end
-- A cell: the form, then the lock screen and the controls lock.
local function cell(form, lockscreen, controls)
    local p = newPlayer(form[2], form[3])
    if controls then p:setControlsLocked(true) end
    if lockscreen then p:setLockScreenMode(true) end
    return p
end
local function name(form, lockscreen, controls, event)
    return form[1] .. (lockscreen and ", lock screen" or "") .. (controls and ", controls locked" or "")
        .. ", " .. event
end

for _, form in ipairs(FORMS) do
    for _, lockscreen in ipairs{ false, true } do
        for _, controls in ipairs{ false, true } do
            -- As opened.
            record(name(form, lockscreen, controls, "as opened"), cell(form, lockscreen, controls))
            if lockscreen then
                -- Unlocked again: the form it had.
                local p = cell(form, lockscreen, controls)
                p:setLockScreenMode(false)
                record(name(form, lockscreen, controls, "unlocked"), p)
            end
            -- "Player opens as" changed while playing, to each value (the
            -- menu, under the lock screen too: refused there), then unlocked.
            for _, to in ipairs(SETTINGS) do
                if to ~= form[2] then
                    local p = cell(form, lockscreen, controls)
                    local kept = plugin:_keepsPlayerSpace()
                    opts.player_opens_as = to
                    plugin:_applyPlayerOpensAs(kept)
                    record(name(form, lockscreen, controls, "changed to " .. to), p)
                    if lockscreen then
                        p = cell(form, lockscreen, controls)
                        kept = plugin:_keepsPlayerSpace()
                        opts.player_opens_as = to
                        plugin:_applyPlayerOpensAs(kept)
                        p:setLockScreenMode(false)
                        record(name(form, lockscreen, controls, "changed to " .. to .. ", unlocked"), p)
                    end
                end
            end
            -- ✕: reached the way the screen offers (the bar's, after Open
            -- the player, the corner's open button or the Lock chip's hold).
            do
                local p = cell(form, lockscreen, controls)
                if p:isNoPlayer() then plugin:openNarrationPlayer() end
                if p._tiny and not p:isExpanded() then onCorner(p, "tap", "open") end
                if p:isControlsLocked() then onBar(p, "hold", "lock"); gesture(p, "hold_release", 0, 0) end
                local reached = p:isExpanded() and onBar(p, "tap", "close")
                check(reached, name(form, lockscreen, controls, "✕ reached"))
                check(ms.state == "stopped", name(form, lockscreen, controls, "✕ stops narration"))
                record(name(form, lockscreen, controls, "✕"), p)
            end
            -- The book closed while playing (main.lua's CloseDocument: the lock
            -- screen's uninstall, MediaSync's stop, the window closed).
            do
                local p = cell(form, lockscreen, controls)
                if p:isLockScreenMode() then p:setLockScreenMode(false) end
                ms.state = "stopped"
                p:hide()
                UI:close(p)
                record(name(form, lockscreen, controls, "book closed"), p)
            end
        end
    end
end

-- No player with the controls locked before the bar went: Open the player
-- shows the bar unlocked (one step to pause), and says so to the owner.
local told
local p = newPlayer("bottom")
p.on_controls_lock = function(on) told = on end
check(onBar(p, "tap", "lock") and p:isControlsLocked(), "the Lock chip locks the bar's controls")
opts.player_opens_as = "none"
plugin:_applyPlayerOpensAs(false)
check(p:isNoPlayer() and plugin:openNarrationPlayer() and p:isExpanded() and not p:isControlsLocked()
    and told == false, "Open the player: the bar's controls unlocked")
check(onBar(p, "tap", "play") and ms.state == "paused", "and its play pauses")
-- Opened on demand, locked again: ✕ and ⌄ are locked, the chip's hold still unlocks.
ms.state = "playing"
check(onBar(p, "tap", "lock") and p:isControlsLocked(), "locked again")
check(onBar(p, "tap", "collapse") and p:isExpanded(), "a locked ⌄ does nothing")
check(onBar(p, "tap", "close") and ms.state == "playing", "a locked ✕ does nothing")
check(onBar(p, "hold", "lock") and not p:isControlsLocked(), "the chip's hold unlocks")
gesture(p, "hold_release", 0, 0)

-- Paused, with No player: Open the player still reaches the bar.
p = newPlayer("none")
ms.state = "paused"
check(plugin:_narrationPlayer() == p and plugin:openNarrationPlayer() and p:isExpanded(),
    "paused with No player: Open the player opens the bar")

for _, row in ipairs(rows) do print(row) end
print(#rows .. " states, " .. gaps .. " without a way to stop narration")
if failures > 0 then
    io.stderr:write(failures .. " failure(s)\n")
    os.exit(1)
end
print("kobo-player-safety: all checks passed")
