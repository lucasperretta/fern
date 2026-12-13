-- run-host: {fork}
-- R79: "Player opens as" (Bottom player / Minified player / No player / Last
-- used) and the corner player's open button, with the real
-- audiobookplayer.lua, playerbar.lua and pagebuttons.lua on a stubbed
-- KOReader at the Kobo's scale (1264 x 1680):
--   * the form narration starts in, for each setting, and Last used;
--   * open, close, expand and minimize in each form, what is saved;
--   * No player: nothing drawn, no refresh, every touch goes to the page, page
--     keys still reach the player, ⌄ of the bar opened on demand goes back to
--     nothing, the lock screen shows the bar and gives No player back;
--   * the open button: left of the pill, a circle drawn like play/pause
--     (R85: outlined, ink chevron, see-through at the corner's opacity), a tap or a hold
--     opens the bottom player; the play button's hold still does;
--   * the setting changed while narration runs (applyOpenForm).
-- Usage: luajit tests/kobo-player-forms.lua <audiobook.koplugin>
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

-- ── The setting ──
local opts = {}
local writes = {}
local plugin = {
    getSetting = function(_, k, default) if opts[k] == nil then return default end return opts[k] end,
    setSetting = function(_, k, v) opts[k] = v; writes[#writes + 1] = k end,
}
check(Player.openSetting(plugin) == "bottom" and Player.openForm(plugin) == "bottom", "default: Bottom player")
opts.player_opens_as = "sideways"
check(Player.openForm(plugin) == "bottom", "an unknown value counts as Bottom player")
for _, mode in ipairs{ "bottom", "minified", "none" } do
    opts.player_opens_as = mode
    check(Player.openForm(plugin) == mode, mode .. " opens as " .. mode)
end
opts.player_opens_as = "last"
opts.corner_audio_player = true
check(Player.openForm(plugin) == "minified", "Last used: the corner it was left in")
opts.corner_audio_player = false
check(Player.openForm(plugin) == "bottom", "Last used: the bar it was left in")
opts.corner_audio_player = nil
check(Player.openForm(plugin) == "bottom", "Last used with nothing remembered: Bottom player")

-- ── A narration player in a book, as MediaSync builds it ──
local calls = {}
local function log(what) calls[#calls + 1] = what end
local behind = {}
local ms = { state = "playing", overlay_mode = true }
plugin.media_sync = ms
local function newPlayer(mode, extra)
    opts.player_opens_as = mode
    local o = {
        plugin = plugin, start_minimized = true, title = "Book", chapter_title = "8. Chapter Eight",
        is_playing = true, volume_pct = 60, playback_speed = 1.0,
        on_play_pause = function() log("play") end,
        on_skip_back = function(s) log("back " .. s) end,
        on_skip_forward = function(s) log("forward " .. s) end,
        on_close = function() log("close"); ms.state = "stopped" end,
        on_refocus = function() log("refocus") end,
        on_chapter_list = function() log("chapters") end,
        on_volume = function() end,
        chapter_position = function() return 8, 31 end,
    }
    for k, v in pairs(extra or {}) do o[k] = v end
    local p = Player:new(o)
    p._dispatchGestureBelow = function(_, e) behind[#behind + 1] = e.args[1].ges; return true end
    p._isEink = function() return true end
    ms.playback_bar, ms.state = p, "playing"
    UI._window_stack = { { widget = { name = "reader" } } }
    p:show()
    return p
end
local function gesture(p, kind, x, y)
    return p:handleEvent{ handler = "onGesture", args = { { ges = kind, pos = { x = x, y = y } } } }
end
local function mark() return #dirty, #writes end
local function since(n) local t = {} for i = n + 1, #dirty do t[#t + 1] = dirty[i] end return t end

-- 1. Bottom player (the default): the taller bar from the start.
local p = newPlayer("bottom")
check(p:isExpanded() and not p:isNoPlayer() and p.dimen.h == 416 and p.dimen.y == H - 416,
    "Bottom player: the taller bar at the bottom")
check(shows[#shows].mode == "ui", "shown with its own refresh")
-- ⌄ minimizes to the corner, saved as the last form; the hold opens it again.
local n, wn = mark()
check(p:collapse() and p._tiny and not p:isExpanded(), "⌄: the corner")
check(opts.corner_audio_player == true, "the corner is remembered")
local d = since(n)
check(#d == 1 and d[1].obj == "all" and d[1].mode == "ui" and d[1].region.h == 416,
    "one ui refresh of the old bar and the corner")
local cx = p:_cornerButtonX() + 10
check(gesture(p, "hold", cx, p.dimen.y + 10) and p:isExpanded(), "the play button's hold still opens the bottom player")
gesture(p, "hold_release", cx, p.dimen.y + 10)
check(opts.corner_audio_player == false, "the bar is remembered")
-- ✕ closes (stops narration) as before.
calls = {}
p:onClose()
check(calls[1] == "close", "✕ stops narration")
p:hide()
check(dirty[#dirty].mode == "full", "closing a shown player clears it with one full refresh, as before")

-- 2. Minified player: the corner with its open button.
p = newPlayer("minified")
check(p._tiny and not p:isExpanded() and not p:isNoPlayer(), "Minified player: the corner")
local layout = p:_cornerLayout()
local size = p._corner_open_size
check(size and size == p._corner_button.width and layout.open_w == size, "the bubble is as large as the play circle")
check(layout.pill_x == size + p._corner_gap and layout.pill_x > 0, "the pill starts after the bubble and a gap")
check(layout.play_x == layout.pill_x + layout.pill_w + p._corner_gap, "the play circle keeps its place after the pill")
check(p.dimen.w == layout.w and p.dimen.x + p.dimen.w == W - Screen:scaleBySize(6),
    "the corner grows leftward; play/pause keeps its coordinates")
local y = p.dimen.y + math.floor(p.dimen.h / 2)
check(p:_cornerHit(p.dimen.x + 2) == "open" and p:_cornerHit(p.dimen.x + size - 1) == "open", "the bubble's hit box")
check(p:_cornerHit(p.dimen.x + size + 1) == nil, "the gap after it is the page's")
check(p:_cornerHit(p.dimen.x + layout.pill_x + 2) == "back", "then the pill: skip back")
check(p:_cornerHit(p.dimen.x + layout.play_x + 2) == "play", "then play/pause")
-- The rest of the corner works as before.
calls, behind = {}, {}
check(gesture(p, "tap", p.dimen.x + layout.play_x + 10, y) and calls[1] == "play", "tap play: play/pause")
check(gesture(p, "tap", p.dimen.x + layout.pill_x + 10, y) and calls[2] == "back 15", "tap the pill: skip")
check(gesture(p, "tap", p.dimen.x + size + 2, y) and behind[1] == "tap", "a tap in the gap reaches the page")
check(gesture(p, "tap", 100, 100) and behind[2] == "tap", "a tap on the page reaches it")
-- Its painting (R85): drawn exactly like the play/pause circle (the same
-- outline, theme background, ink glyph and size), and blended with the rest
-- of the corner at its opacity, never painted opaque over it.
local open, play = p._corner_open, p._corner_button
check(open and open.symbol == "expand_less", "an up chevron (lucide-fine expand_less)")
check(open and open[1][1].file:match("/icons/lucide%-fine/expand_less%.svg$"), "from the controls' own icon set")
local f = io.open(root .. "/icons/lucide-fine/expand_less.svg")
local svg = f and f:read("*a") or ""
if f then f:close() end
check(svg:find('stroke="#000"', 1, true) and svg:find('stroke-width="1.6"', 1, true)
    and svg:find('fill="none"', 1, true), "an ink glyph at the controls' stroke, not a white one")
check(open and open.width == play.width and open.height == play.height and open.circle and play.circle,
    "a circle the play button's size")
check(open and open.bordersize == play.bordersize and open.bordersize > 0, "the play circle's thin outline")
check(open and open.background == play.background and open.color == play.color,
    "the play circle's background and outline colour (no accent fill)")
check(open and open.icon_size == play.icon_size and open.image_size == play.image_size, "the play glyph's size")
local layers = {}
local function paintCorner(alpha)
    p.alpha = alpha
    layers = {}
    local new = BB.new
    BB.new = function(...) local l = new(...); layers[#layers + 1] = l; return l end
    local bb = canvas()
    p:paintTo(bb, 0, 0)
    BB.new = new
    return bb
end
-- The rows a circle at [x0, x0 + size) paints, relative to x0.
local function rows(calls, x0)
    local out = {}
    for _, c in ipairs(calls) do
        if (c[1] == "paintRect" or c[1] == "paintRoundedRect") and c[2] >= x0 and c[2] < x0 + size then
            out[#out + 1] = table.concat({ c[1], c[2] - x0, c[3], c[4], c[5], tostring(c[6]) }, " ")
        end
    end
    return out
end
local function same(a, b)
    if #a ~= #b or #a == 0 then return false end
    for i = 1, #a do if a[i] ~= b[i] then return false end end
    return true
end
local function noAccent(calls)
    for _, c in ipairs(calls) do if c[1] == "paintRoundedRect" then return false end end
    return true
end
local bb = paintCorner(nil)
check(same(rows(bb.calls, p.dimen.x), rows(bb.calls, p.dimen.x + layout.play_x)),
    "opaque corner: the open circle paints the same rows as the play circle")
check(noAccent(bb.calls), "no filled accent bubble")
bb = paintCorner(0.4)
local blend
for _, c in ipairs(bb.calls) do
    check(c[1] ~= "paintRect" and c[1] ~= "paintRoundedRect", "40%: nothing painted opaque over the blend")
    if c[1] == "addblitFrom" then blend = c end
end
check(blend and blend[9] == 0.4 and #layers == 1, "40%: the corner is blended once, at its opacity")
local layer = layers[1]
check(layer and same(rows(layer.calls, 0), rows(layer.calls, layout.play_x)),
    "40%: the open circle is in the blended layer, drawn as the play circle")
check(layer and noAccent(layer.calls), "40%: no accent bubble in it")
Screen.night_mode = true
bb = paintCorner(nil)
check(same(rows(bb.calls, p.dimen.x), rows(bb.calls, p.dimen.x + layout.play_x)) and noAccent(bb.calls),
    "night mode: still drawn as the play circle (the glyph inverts with it)")
Screen.night_mode = nil
p.alpha = nil
p:refreshCornerOpacity()
-- A tap on the bubble opens the bottom player: one ui refresh, remembered.
n = mark()
check(gesture(p, "tap", p.dimen.x + 10, y) and p:isExpanded(), "the bubble's tap opens the bottom player")
d = since(n)
check(#d == 1 and d[1].mode == "ui" and d[1].region.y == H - 416, "one ui refresh, no flash")
check(opts.corner_audio_player == false, "Last used: the bar")
p:collapse()
-- A hold on the bubble opens it too, and its lift is the bar's own.
local bx, by = p.dimen.x + 10, p.dimen.y + 10
check(gesture(p, "hold", bx, by) and p:isExpanded(), "the bubble's hold opens the bottom player")
behind = {}
check(gesture(p, "hold_release", bx, by) and #behind == 0, "its lift does not reach the page")
p:collapse()
-- Without the taller bar (playerbar.lua missing) there is no bubble.
local tall = p._tall_bar
p._tall_bar = nil
check(p:_cornerOpenWidth() == 0 and p:_cornerLayout().pill_x == 0, "no bar to open: no bubble")
p._tall_bar = tall
p:hide()

-- 3. Last used: the form the previous session was left in.
opts.corner_audio_player = true
p = newPlayer("last")
check(p._tiny and not p:isExpanded(), "Last used: the corner")
p:expand()
p:hide()
p = newPlayer("last")
check(p:isExpanded(), "Last used: the bar it was left in")
p:hide()

-- 4. No player.
writes = {}
local shows_before = #shows
p = newPlayer("none")
check(p:isNoPlayer() and not p:isExpanded() and not p._tiny, "No player: no form on screen")
check(shows[shows_before + 1].w == p and shows[shows_before + 1].mode == nil, "shown without a refresh")
check(UI._window_stack[#UI._window_stack].widget == p and p.visible, "still the player window (page keys, lock screen)")
check(p.dimen.w == 0 and p.dimen.h == 0 and not p.covers_footer and not p.alpha, "an empty rectangle")
-- Nothing drawn.
painted_icons = {}
local bb = canvas()
p._mini_bar.last_paint = nil
p:paintTo(bb, 0, 0)
check(#bb.calls == 0 and #painted_icons == 0 and not p._mini_bar.last_paint, "paints nothing")
-- No refresh from anything narration does.
n = mark()
p:setPlaying(false); p:setPlaying(true)
p:updateTimeDisplay(10, 600, true, "chapter")
p:updateTimeDisplay(11, 600, true, "chapter")
p:updateProgress(40, true)
p:updateChapterTitle("9. Chapter Nine")
p:updateOutputName("Other")
p:setReturnHint(true); p:setReturnHint(false)
p:updateSpeed(1.25)
p:setLoadingText("Loading 2 / 8", 2, 8)
p:setLoadingText(nil)
p:refreshCornerSpeed()
p:onFooterChanged()
p.keep_reader_status_bars = true
p.ui_widget = { view = { footer_visible = true, footer = { getHeight = function() return 60 end } } }
p:onFooterChanged()
check(p.dimen.y == H - 60 and p.dimen.w == 0, "a status bar shown: the empty rectangle moves above it")
p.keep_reader_status_bars, p.ui_widget = nil, nil
p:onFooterChanged()
check(#since(n) == 0, "no refresh while nothing is on screen: " .. #since(n))
check(loading[#loading - 1][1] == "set" and loading[#loading][1] == "stop", "the loading bar still shows loading")
-- Every touch is the page's, the bottom-right corner included.
behind = {}
for _, g in ipairs{ { "tap", W - 5, H - 5 }, { "hold", W - 30, H - 30 }, { "swipe", 600, 900 }, { "tap", 10, H - 10 } } do
    gesture(p, g[1], g[2], g[3])
end
check(#behind == 4, "every touch reaches the page: " .. #behind)
-- Page keys still control narration.
check(PageButtons.player() == p, "page keys find the player")
-- The menu's Open the player: the bottom player on demand, not saved.
n = mark()
check(p:expand() and p:isExpanded() and not p:isNoPlayer(), "expand: the bottom player")
d = since(n)
check(#d == 1 and d[1].mode == "ui" and d[1].region.y == H - 416 and d[1].region.h == 416,
    "one ui refresh of the bar's rectangle")
check(PageButtons.player() == p, "page keys still find it")
-- ⌄ closes it: back to no player.
n = mark()
check(p:collapse() and p:isNoPlayer() and not p._tiny, "⌄: back to No player, not the corner")
d = since(n)
check(#d == 1 and d[1].mode == "ui" and d[1].region.h == 416, "one ui refresh clears the bar")
-- Through the classic path too (the corner action of a bar without playerbar).
p:expand()
p:_setTiny(true)
check(p:isNoPlayer(), "minimizing the bar opened from No player gives No player")
check(#writes == 0, "No player saves nothing: " .. table.concat(writes, ","))
-- ✕ on the bar opened on demand stops narration.
p:expand()
calls = {}
p:onClose()
check(calls[1] == "close", "✕ on it stops narration")
p:hide()
-- A stop with nothing on screen needs no flash.
p = newPlayer("none")
n = mark()
p:hide()
check(#since(n) == 0, "closing No player draws nothing")
-- Rotation: still nothing, no refresh.
p = newPlayer("none")
n = mark()
p:onSetDimensions({ w = H, h = W })
check(p:isNoPlayer() and #since(n) == 0 and shows[#shows].mode == nil, "rotation keeps No player, no refresh")
p:onSetDimensions({ w = W, h = H })

-- 5. The lock screen shows the bottom player; the unlock gives No player back.
n = mark()
p:setLockScreenMode(true)
check(p:isExpanded() and p:isLockScreenMode() and not p.getTallBar(p).L.collapse, "locked: the bar, without ⌄")
check(not p:collapse(), "it cannot collapse there")
p:setLockScreenMode(false)
check(p:isNoPlayer() and not p:isExpanded(), "unlocked: No player again")
-- Opened on demand, then locked: the unlock gives the bar back, whose ⌄ gives nothing.
p:expand()
p:setLockScreenMode(true)
p:setLockScreenMode(false)
check(p:isExpanded() and p:collapse() and p:isNoPlayer(), "locked over the bar opened on demand: back to it")
check(#writes == 0, "locking saves nothing")

-- 6. The setting changed while narration runs (applyOpenForm).
check(p:applyOpenForm("minified") and p._tiny and not p:isNoPlayer(), "No player -> Minified player")
local corner_rect = p.dimen:copy()
n = mark()
check(p:applyOpenForm("none") and p:isNoPlayer(), "Minified -> No player")
d = since(n)
check(#d == 1 and d[1].region.x == corner_rect.x and d[1].region.y == corner_rect.y
    and d[1].region.w == corner_rect.w and d[1].region.h == corner_rect.h,
    "only the corner's rectangle refreshes (the empty one adds nothing)")
p:applyOpenForm("minified")
check(p:applyOpenForm("bottom") and p:isExpanded(), "Minified -> Bottom player")
check(p:applyOpenForm("none") and p:isNoPlayer(), "Bottom -> No player")
check(p:applyOpenForm("bottom") and p:isExpanded() and p:collapse() and p._tiny,
    "Bottom from No player: its ⌄ gives the corner (no longer on demand)")
check(#writes == 0 or writes[#writes] == "corner_audio_player", "only the form left is remembered")
p:setLockScreenMode(true)
check(not p:applyOpenForm("none") and p:isExpanded(), "never while locked")
p:setLockScreenMode(false)
p:hide()

-- 8. Closing the book never changes "Player opens as"; Last used remembers
-- only which view was open (corner_audio_player), and only when the user
-- switched views, never at the close (Kobo 12:54: a close after the bar
-- was opened left the old single setting off).
local function closeBook(p, locked)
    if locked then p:setLockScreenMode(true) end
    local before = #writes
    if locked then p:setLockScreenMode(false) end     -- LockScreen.uninstall at CloseDocument
    p:hide()                                          -- MediaSync:stop(drop_chrome)
    UI:close(p)                                       -- the window leaves (onCloseWidget)
    return #writes - before
end
for _, mode in ipairs{ "bottom", "minified", "none", "last" } do
    for _, view in ipairs{ "bottom", "minified", "none", "on demand" } do
        for _, locked in ipairs{ false, true } do
            writes = {}
            opts.corner_audio_player = nil
            p = newPlayer(mode)
            if view == "bottom" then p:applyOpenForm("bottom")
            elseif view == "minified" then p:applyOpenForm("minified")
            elseif view == "none" then p:applyOpenForm("none")
            else p:applyOpenForm("none"); p:expand() end
            local remembered = opts.corner_audio_player
            local what = mode .. ", " .. view .. (locked and ", locked" or "")
            check(closeBook(p, locked) == 0, "closing the book writes nothing (" .. what .. ")")
            check(opts.player_opens_as == mode, "Player opens as unchanged (" .. what .. ")")
            check(opts.corner_audio_player == remembered, "Last used memory unchanged by the close (" .. what .. ")")
        end
    end
end
-- The Kobo case: Minified player, the bottom player opened, the book closed:
-- the next book starts minified again.
writes = {}
p = newPlayer("minified")
check(gesture(p, "tap", p.dimen.x + 10, p.dimen.y + 10) and p:isExpanded(), "the bubble opens the bottom player")
closeBook(p)
p = newPlayer("minified")
check(p._tiny and not p:isExpanded() and opts.player_opens_as == "minified", "the next start is minified again")
check(#writes == 1 and writes[1] == "corner_audio_player", "only the view memory was written, at the switch")
p:hide()
-- Last used: the view open when the book closed is the next start.
p = newPlayer("last")
p:collapse()
closeBook(p)
p = newPlayer("last")
check(p._tiny, "Last used: closed with the corner open -> the corner")
p:expand()
closeBook(p, true)
p = newPlayer("last")
check(p:isExpanded(), "Last used: closed (locked) with the bar open -> the bar")
p:hide()

-- 7. Text-to-speech and playback outside a book ignore the setting.
opts.player_opens_as = "none"
local tts = Player:new{ plugin = plugin, start_minimized = true, tts_mode = true, title = "Book" }
check(not tts:isNoPlayer() and not tts._tiny, "text-to-speech keeps its bar")
local standalone = Player:new{ plugin = plugin, title = "Song" }
check(not standalone:isNoPlayer() and standalone:isExpanded(), "playback outside a book opens the bar")

if failures > 0 then
    io.stderr:write(failures .. " failure(s)\n")
    os.exit(1)
end
print("kobo-player-forms: all checks passed")
