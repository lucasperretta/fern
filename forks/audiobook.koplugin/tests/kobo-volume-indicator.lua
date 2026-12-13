-- The volume indicator and the volume entry point (AudiobookPlayer:_applyVolume):
-- every change shows the indicator, also at 0 % and at the maximum where the
-- level does not move; quick presses restart the audio once (the debounce
-- really cancels); levels stay on the 10 % grid; the indicator refreshes only
-- its own box (fast on e-ink), hides by itself with one flashing refresh (in a
-- book, the whole page; elsewhere its box) and never flashes between changes,
-- is painted by the player (no window, so the page buttons still reach the
-- player), and follows the player's shape.
-- Usage: luajit tests/kobo-volume-indicator.lua <audiobook.koplugin>
local root = assert(arg[1], "pass the plugin dir")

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
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:combine(b)
    local x, y = math.min(self.x, b.x), math.min(self.y, b.y)
    return Geom:new{ x = x, y = y, w = math.max(self.x + self.w, b.x + b.w) - x,
        h = math.max(self.y + self.h, b.y + b.h) - y }
end

-- Inert KOReader widgets: a text is 8 px per character, 20 high.
local Widget = class()
function Widget:free() self.freed = true end
function Widget:setText(text) self.text = text end
function Widget:getSize()
    if self.text then return Geom:new{ w = 8 * #self.text, h = 20 } end
    return Geom:new{ w = self.width or 0, h = self.height or 0 }
end
function Widget:paintTo(bb, x, y) self.last_paint = { x, y, bb } end

local dirty, scheduled, delays, shown = {}, {}, {}, {}
local UI = { _window_stack = {} }
function UI:topdown_widgets_iter()
    local i = #self._window_stack + 1
    return function()
        i = i - 1
        if i > 0 then return self._window_stack[i].widget end
    end
end
function UI:setDirty(obj, cb)
    local m, r
    if type(cb) == "function" then m, r = cb() else m = cb end
    dirty[#dirty + 1] = { mode = m, region = r, obj = obj }
end
function UI:scheduleIn(delay, fn) scheduled[#scheduled + 1] = fn; delays[fn] = delay end
function UI:unschedule(fn)
    for i = #scheduled, 1, -1 do if scheduled[i] == fn then table.remove(scheduled, i) end end
end
function UI:show(w) shown[#shown + 1] = w end
function UI:close() end
local function timers(delay)
    local list = {}
    for _, fn in ipairs(scheduled) do if delays[fn] == delay then list[#list + 1] = fn end end
    return list
end
local function fire(delay)
    local list = timers(delay)
    for _, fn in ipairs(list) do UI:unschedule(fn); fn() end
    return #list
end

local Device = { screen = { scaleBySize = function(_, n) return n end } }
package.loaded["logger"] = setmetatable({}, { __index = function() return function() end end })
package.loaded["device"] = Device
package.loaded["ui/geometry"] = Geom
package.loaded["ui/size"] = { border = { thin = 1, thick = 2 }, padding = { large = 10 }, line = { thin = 1 }, span = {} }
package.loaded["ui/font"] = { getFace = function() return {} end }
package.loaded["ui/uimanager"] = UI
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s) return s end }
package.loaded["ffi/blitbuffer"] = { COLOR_WHITE = 255, COLOR_GRAY = 128, COLOR_DARK_GRAY = 64, COLOR_BLACK = 0,
    new = function() return { setInverse = function() end, blitFrom = function() end,
        addblitFrom = function() end, free = function() end, layer = true } end }
table.insert(package.loaders, function(name)
    if name:match("^ui/") then return function() return class(Widget) end end
end)

local Player = dofile(root .. "/audiobookplayer.lua")
local V = assert(Player.speedModule("volumeindicator"), "volumeindicator.lua loads")

-- ── The indicator's pieces ──
assert(V.symbol(0) == "volume_mute" and V.symbol(10) == "volume_down" and V.symbol(50) == "volume_down"
    and V.symbol(60) == "volume_up" and V.symbol(100) == "volume_up", "speaker icon per level")
assert(V.label(0) == "vol 0%" and V.label(50) == "vol 50%" and V.label(100) == "vol 100%" and V.label(120) == "vol 100%",
    "level text in the one volume format, vol 100% at the maximum")
assert(V.fillWidth(0, 132, 10) == 0 and V.fillWidth(10, 132, 10) == 13 and V.fillWidth(1, 132, 10) == 10
    and V.fillWidth(100, 132, 10) == 132 and V.fillWidth(150, 132, 10) == 132, "fill width")
for _, name in ipairs{ "volume_mute", "volume_down", "volume_up" } do
    local f = assert(io.open(root .. "/icons/lucide-fine/" .. name .. ".svg"), name .. ".svg ships")
    assert(f:read("*a"):find("<path"))
    f:close()
end
local probe = V:new(50)
local size = probe:getSize()
assert(size.h == V.HEIGHT and size.w > V.TRACK_WIDTH, "a capsule wider than its track")
assert(probe.frame.radius == math.floor(V.HEIGHT / 2) and probe.frame.background == 255 and probe.frame.bordersize == 1,
    "rounded ends, white, the pill's thin outline")
assert(probe.icon_size == V.ICON and probe.text_box.dimen.w == 64, "label box fits the widest label shown (vol 100%)")
-- "vol " comes out of the track: the capsule is as wide as with the bare
-- "100%" (32 px in this stub), so it covers no more of the page.
assert(probe.track.width == V.TRACK_WIDTH - (64 - 32), "the track gives up the width of \"vol \"")
assert(size.w == V.ICON + 2 * V.GAP + V.TRACK_WIDTH + 32 + 2 * V.SIDE_PADDING + 2, "capsule width as with the bare 100%")
assert(probe:setLevel(60) and probe.track.pct == 60 and probe.text.text == "vol 60%")
assert(not probe:setLevel(60), "same level: nothing to redraw")
local before_icon = probe.icon
probe:setLevel(0); assert(probe.icon ~= before_icon and before_icon.freed and probe.icon.file:match("volume_mute%.svg$"))
probe:setLevel(100); assert(probe.text.text == "vol 100%" and probe.getSize(probe).w == size.w, "fixed width")
-- The empty bar keeps a sturdy outline: thicker than the capsule's thin one.
local borders = {}
probe:setLevel(0)
probe.track:paintTo({ paintRoundedRect = function() end,
    paintBorder = function(_, _x, _y, _w, _h, bw) borders[#borders + 1] = bw end }, 0, 0)
assert(#borders == 1 and borders[1] == 2 and probe.track.height == V.TRACK_HEIGHT and V.TRACK_HEIGHT == 12,
    "the track's outline is the thick border")
probe:free()

-- ── A narration player in the corner ──
local applied = {}
local opts = {}
local plugin = {
    getSetting = function(_, k, default) if opts[k] == nil then return default end return opts[k] end,
    setSetting = function(_, k, v) opts[k] = v end,
}
local p = setmetatable({
    width = 600, height = 800, dimen = Geom:new{ x = 456, y = 764, w = 138, h = 30 },
    visible = true, _minimized = true, _tiny = true, start_minimized = true,
    is_playing = true, volume_pct = 50, plugin = plugin,
    _corner_button = Widget:new{ width = 30, height = 30 },
    on_volume = function(pct) applied[#applied + 1] = pct end,
    on_play_pause = function() end,
    _isEink = function() return true end,
    _getThemeBackground = function() return 255 end,
    volume_widget = Widget:new{ text = "vol 50%" },
}, Player)

local function last() return dirty[#dirty] end

-- A press shows the indicator at once; the apply waits.
local n = #dirty
assert(p:_applyVolume(10) == 60 and p.volume_pct == 60)
assert(p:isVolumeIndicatorShown() and p._volume_hud.pct == 60 and p._volume_hud.text.text == "vol 60%")
local rect = p._volume_hud_rect
local hud_w = p._volume_hud:getSize().w
assert(rect.x == math.floor((600 - hud_w) / 2) and rect.y == 764 - V.HEIGHT - 12 and rect.h == V.HEIGHT,
    "centered, just above the corner player")
assert(#dirty == n + 1 and last().obj == p and last().mode == "fast" and last().region == rect,
    "only the indicator's box, fast, painted by the player")
assert(#applied == 0 and #timers(0.6) == 1 and #timers(2) == 1, "apply waits; hide timer runs")
assert(#shown == 0, "no window")

-- Debounce: quick presses restart the audio once, at the last level.
local first_apply = timers(0.6)[1]
p:_applyVolume(10); p:_applyVolume(10); p:_applyVolume(10)
assert(p.volume_pct == 90 and p._volume_hud.pct == 90)
assert(#timers(0.6) == 1 and #timers(2) == 1, "one apply and one hide timer, however many presses")
assert(fire(0.6) == 1 and #applied == 1 and applied[1] == 90, "one restart, at 90")
first_apply()
assert(#applied == 1, "a stale apply does nothing")

-- MediaSync:setVolume echoes the level back: no second show.
n = #dirty
p:updateVolume(90)
assert(#dirty == n, "the player's own apply does not show it twice")

-- At the maximum: the indicator shows 100% on every press, nothing restarts.
p:_applyVolume(10)
assert(fire(0.6) == 1 and applied[#applied] == 100)
n = #dirty
local na = #applied
assert(p:_applyVolume(10) == 100 and p._volume_hud.text.text == "vol 100%" and p._volume_hud.track.pct == 100)
assert(#dirty == n + 1 and last().mode == "fast" and last().region == p._volume_hud_rect, "shown at the limit")
assert(#timers(0.6) == 0 and #applied == na, "no restart at the limit")
p:_applyVolume(10)
assert(#dirty == n + 2 and #timers(0.6) == 0 and #timers(2) == 1, "each press at the limit shows it again")

-- Down to 0 % and below.
p.volume_pct = 10
p:_applyVolume(-10)
assert(p.volume_pct == 0 and p._volume_hud.icon.file:match("volume_mute%.svg$") and p._volume_hud.text.text == "vol 0%")
fire(0.6)
assert(applied[#applied] == 0)
n = #dirty
assert(p:_applyVolume(-10) == 0 and #dirty == n + 1 and #timers(0.6) == 0, "shown at 0 % too, no restart")

-- Ten even steps from 0 to the maximum.
local levels = {}
for _i = 1, 10 do levels[#levels + 1] = p:_applyVolume(10) end
assert(table.concat(levels, ",") == "10,20,30,40,50,60,70,80,90,100")
fire(0.6)

-- A level saved off the grid moves to the next grid value in the pressed direction.
p.volume_pct = 94; assert(p:_applyVolume(-10) == 90)
p.volume_pct = 94; assert(p:_applyVolume(10) == 100)
p.volume_pct = 5; assert(p:_applyVolume(-10) == 0)
fire(0.6)

-- The player paints it over itself, opaque even on a translucent corner.
local canvas = { getType = function() return 0 end, getInverse = function() return 0 end,
    addblitFrom = function() end }
p.alpha = 0.4
p._corner_pill, p._corner_divider = nil, nil
p:paintTo(canvas, 0, 0)
local painted = p._volume_hud.frame.last_paint
assert(painted and painted[1] == p._volume_hud_rect.x and painted[2] == p._volume_hud_rect.y and painted[3] == canvas,
    "on the screen, not in the corner's blended layer")
assert(p._corner_button.last_paint[3].layer, "the corner itself still blends")
p.alpha = nil

local function fulls(from)
    local count = 0
    for i = from + 1, #dirty do if dirty[i].mode == "full" then count = count + 1 end end
    return count
end

-- Auto-hide, no book under the corner (Home): its box flashes once.
rect = p._volume_hud_rect
n = #dirty
assert(fire(2) == 1 and not p:isVolumeIndicatorShown())
assert(#dirty == n + 1 and last().obj == "all" and last().mode == "full" and last().region == rect,
    "a flashing refresh of the box, repainted from the windows below")
p._volume_hud.frame.last_paint = nil
p:paintTo(canvas, 0, 0)
assert(not p._volume_hud.frame.last_paint, "hidden: not painted")

-- Keys still reach the player: the indicator is no window.
local PageButtons = dofile(root .. "/pagebuttons.lua")
local reader = { name = "ReaderUI", covers_fullscreen = true, document = {} }
UI._window_stack = { { widget = reader }, { widget = p } }
plugin.media_sync = { playback_bar = p, state = "playing" }
p:_applyVolume(-10)
assert(#UI._window_stack == 2 and #shown == 0, "nothing added to the window stack")
assert(PageButtons.player() == p, "the page buttons still drive the player while it shows")
fire(0.6)

-- In a book: a burst of changes keeps its fast box refreshes and never
-- flashes; the hide gives the whole page one full refresh, in the frame
-- that repaints the book (as after a menu closes over it).
n = #dirty
for _i = 1, 4 do
    p:_applyVolume(10)
    assert(last().mode == "fast" and last().region == p._volume_hud_rect, "each change: fast, its box only")
    assert(#timers(2) == 1, "a new change restarts the one pending hide")
end
assert(fulls(n) == 0, "no flash while it shows")
fire(0.6)
n = #dirty
assert(fire(2) == 1 and not p:isVolumeIndicatorShown())
assert(#dirty == n + 1 and fulls(n) == 1, "the hide: one refresh, full")
assert(last().obj == reader and last().region == nil, "the whole page, with the book repainted under the player")
assert(fire(2) == 0 and #dirty == n + 1, "nothing more after the hide")

-- A change before the hide cancels the pending hide: no flash at the old time.
p:_applyVolume(-10)
local pending_hide = timers(2)[1]
n = #dirty
p:_applyVolume(-10)
assert(timers(2)[1] ~= pending_hide and #timers(2) == 1, "the earlier hide is cancelled")
pending_hide()
assert(p:isVolumeIndicatorShown() and fulls(n) == 0, "a stale hide does nothing")
fire(0.6)
assert(fire(2) == 1 and fulls(n) == 1, "one flash, after the last change")

-- A dialog over the book still flashes the whole page; a full-screen window
-- over the book (or a book closing) gets only the box flash.
local dialog = { name = "Dialog" }
UI._window_stack = { { widget = reader }, { widget = dialog }, { widget = p } }
p:showVolumeIndicator(); fire(2)
assert(last().obj == reader and last().mode == "full" and last().region == nil)
local other = { name = "FileManager", covers_fullscreen = true }
UI._window_stack = { { widget = reader }, { widget = other }, { widget = p } }
p:showVolumeIndicator(); rect = p._volume_hud_rect; fire(2)
assert(last().obj == "all" and last().mode == "full" and last().region == rect, "Home over the book: the box")
UI._window_stack = { { widget = reader }, { widget = p } }
reader.tearing_down = true
p:showVolumeIndicator(); rect = p._volume_hud_rect; fire(2)
assert(last().obj == "all" and last().region == rect, "a closing book: the box")
reader.tearing_down = nil

-- Power within the hide delay: the sleep screen covers the indicator, so it
-- goes quietly. No flash on the sleep screen, no pending hide, and the event
-- still passes on.
local saver = { name = "ScreenSaver", covers_fullscreen = true }
UI._window_stack = { { widget = reader }, { widget = p }, { widget = saver } }
p:_applyVolume(-10)
assert(p:isVolumeIndicatorShown() and #timers(2) == 1)
n = #dirty
assert(p:handleEvent({ handler = "onSuspend", args = {} }) == false, "the event is not swallowed")
assert(not p:isVolumeIndicatorShown() and #timers(2) == 0, "dropped with its hide timer")
assert(fire(2) == 0 and #dirty == n and fulls(n) == 0, "nothing refreshes over the sleep screen")
fire(0.6)
UI._window_stack = { { widget = reader }, { widget = p } }

-- A volume set elsewhere (another control) shows it too.
n = #dirty
p:updateVolume(30)
assert(p:isVolumeIndicatorShown() and p._volume_hud.pct == 30 and #dirty == n + 1)
fire(2)

-- A caller that confirms the level itself updates it quietly.
n = #dirty
p:updateVolume(40, true)
assert(p.volume_pct == 40 and not p:isVolumeIndicatorShown() and #dirty == n and #timers(2) == 0,
    "quiet update: no indicator")
p.volume_pct = 30

-- Hidden or suppressed player: the level changes, nothing shows.
p.visible = false
n = #dirty
p:_applyVolume(10)
assert(p.volume_pct == 40 and not p:isVolumeIndicatorShown() and #dirty == n)
p.visible, p.suppressed = true, true
p:_applyVolume(10)
assert(p.volume_pct == 50 and not p:isVolumeIndicatorShown() and #dirty == n)
p.suppressed = false
fire(0.6)

-- The taller bar (R75): its volume chip shows the level, so a press there
-- shows no indicator box and refreshes only the chip.
local chip = {}
p._mini_height = 44
p._tall_bar = { refresh = function(_, part) chip[#chip + 1] = part end,
    cancelHold = function() end, getSize = function() return Geom:new{ w = 600, h = 416 } end }
p._tiny, p._tall = false, true
p:_applyMinimizedGeometry()
assert(p:isExpanded() and p.dimen.y == 800 - 416)
n = #dirty
p:_applyVolume(10)
assert(p.volume_pct == 60 and not p:isVolumeIndicatorShown() and chip[#chip] == "volume" and #dirty == n,
    "the chip shows the level; no box")
assert(fire(0.6) == 1 and applied[#applied] == 60)
-- The small bar: the indicator sits just above it.
p._tall_bar, p._tall = nil, nil
p:_applyMinimizedGeometry()
p:showVolumeIndicator()
rect = p._volume_hud_rect
assert(rect.y == 800 - 44 - V.HEIGHT - 12)
-- The player shrinks to the corner while it shows: the old box is uncovered.
p._tiny = true
p:_applyMinimizedGeometry()
n = #dirty
p:_applyVolume(10)
assert(dirty[n + 1].obj == "all" and dirty[n + 1].region == rect, "old place repainted")
assert(last().region == p._volume_hud_rect and p._volume_hud_rect.y == 764 - V.HEIGHT - 12)

-- Closing the player takes the indicator along; a waiting level still applies.
rect = p._volume_hud_rect
n = #dirty
local hud = p._volume_hud
p:onCloseWidget()
assert(not p:isVolumeIndicatorShown() and #timers(2) == 0)
assert(hud.frame == nil and p._volume_hud == nil, "the indicator is freed with the player")
assert(dirty[n + 1].obj == "all" and dirty[n + 1].mode == "ui" and dirty[n + 1].region == rect,
    "regional repaint: the player's close owns the screen's refresh")
assert(fire(0.6) == 1 and applied[#applied] == 70, "the waiting level applies")

-- A display without e-ink refreshes it, and its hide, with "ui".
p._isEink = function() return false end
p:_applyVolume(-10)
assert(last().mode == "ui")
fire(0.6); fire(2)
assert(last().mode == "ui" and last().obj == "all", "no flash without e-ink")
assert(#scheduled == 0, "no timers left")

-- Device volume (volume_live): every press applies at once, no delay timer,
-- and the indicator shows once per press. A level the device reports shows
-- it when it differs (a headset change), and an unchanged one does nothing.
p._isEink = function() return true end
p._minimized, p._tiny, p.visible = true, true, true
p.volume_live = function() return true end
p.volume_pct = 50
local shows = 0
local show = p.showVolumeIndicator
p.showVolumeIndicator = function(self, ...) shows = shows + 1; return show(self, ...) end
na = #applied
p:_applyVolume(10); p:_applyVolume(10); p:_applyVolume(10)
assert(#applied == na + 3 and applied[na + 1] == 60 and applied[na + 3] == 80, "each press applies at once")
assert(#timers(0.6) == 0, "no apply delay")
assert(shows == 3, "the indicator shows once per press")
p:updateVolume(80)
assert(shows == 3, "the device confirming the level shows nothing more")
n = #dirty
p:updateVolume(80)
assert(#dirty == n, "an unchanged level: no refresh")
p:updateVolume(35)
assert(shows == 4 and p._volume_hud.pct == 35, "a headset change shows the indicator")
p:updateVolume(45, true)
assert(shows == 4 and p.volume_pct == 45, "the start read is quiet")
p.showVolumeIndicator = show
fire(2)
print("Volume indicator: shown on every change and at both limits, one restart per burst, 10 even steps, off-grid levels, regional fast refresh, flashing hide once after a burst (whole page in a book), quiet drop on sleep, no window, page buttons, hidden and full-screen player, close, device volume: passed.")
