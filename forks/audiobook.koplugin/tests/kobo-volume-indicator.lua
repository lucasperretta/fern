-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua
-- covers: forks/audiobook.koplugin/icons/lucide-fine/volume_down.svg
-- covers: forks/audiobook.koplugin/icons/lucide-fine/volume_mute.svg
-- covers: forks/audiobook.koplugin/icons/lucide-fine/volume_up.svg forks/audiobook.koplugin/miniicon.lua
-- covers: forks/audiobook.koplugin/pagebuttons.lua forks/audiobook.koplugin/volumeindicator.lua
-- tier: read-along
-- The volume indicator and the volume entry point (AudiobookPlayer:_applyVolume):
-- every change shows the indicator, also at 0 % and at the maximum where the
-- level does not move; quick presses restart the audio once (the debounce
-- really cancels); levels stay on the 10 % grid; the indicator refreshes only
-- its own box (fast on e-ink), hides by itself with one flashing refresh (in a
-- book, the whole page; elsewhere its box) and never flashes between changes,
-- is painted by the player (no window, so the page buttons still reach the
-- player), and follows the player's shape.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
-- A text is 8 px per character, 20 high.
local S = T.use("player"){ width = 600, height = 800, scale = function(n) return n end,
    text = function(widget) return 8 * #widget.text, 20 end }
local Geom, Widget, UI, dirty, scheduled, shown = S.Geom, S.Widget, S.UI, S.dirty, S.scheduled, S.shows
local timers, fire, WHITE = S.timers, S.fire, S.BB.COLOR_WHITE
local newBuffer = S.BB.new
function S.BB.new() local bb = newBuffer(); bb.layer = true; return bb end

local Player = S.load("audiobookplayer.lua")
local V = assert(Player.speedModule("volumeindicator"), "volumeindicator.lua loads")

-- ── The indicator's pieces ──
T.check(V.symbol(0) == "volume_mute" and V.symbol(10) == "volume_down" and V.symbol(50) == "volume_down"
    and V.symbol(60) == "volume_up" and V.symbol(100) == "volume_up", "speaker icon per level")
T.check(V.label(0) == "0%" and V.label(50) == "50%" and V.label(100) == "100%" and V.label(120) == "100%",
    "only the numeric percentage")
for _, name in ipairs{ "volume_mute", "volume_down", "volume_up" } do
    local f = assert(io.open(T.plugin() .. "/icons/lucide-fine/" .. name .. ".svg"), name .. ".svg ships")
    T.check(f:read("*a"):find("<path"))
    f:close()
end
local probe = V:new(50)
local size = probe:getSize()
T.check(size.h == 60 and size.w == 160, "fixed fallback size when the plugin runs alone")
T.check(probe.frame.radius == size.h / 2 and probe.frame.background == WHITE and probe.frame.bordersize == 2,
    "round ends with the Cifra outline")
T.check(probe.icon_size == 36 and not probe.track and not V.fillWidth, "no meter")
T.check(probe:setLevel(60) and probe.pct == 60 and probe.text.text == "60%")
T.check(not probe:setLevel(60), "same level: nothing to redraw")
local before_icon = probe.icon
probe:setLevel(0); T.check(probe.icon ~= before_icon and before_icon.freed and probe.icon.file:match("volume_mute%.svg$"))
probe:setLevel(100); T.check(probe.text.text == "100%" and probe:getSize().w == size.w, "fixed width")
probe:free()

-- ── A narration player in the corner ──
local applied = {}
local opts = {}
local plugin = S.settings(opts)
local p = setmetatable({
    width = 600, height = 800, dimen = Geom:new{ x = 456, y = 764, w = 138, h = 30 },
    visible = true, _minimized = true, _tiny = true, start_minimized = true,
    is_playing = true, volume_pct = 50, plugin = plugin,
    _corner_button = Widget:new{ width = 30, height = 30 },
    on_volume = function(pct) applied[#applied + 1] = pct end,
    on_play_pause = function() end,
    _isEink = function() return true end,
    _getThemeBackground = function() return WHITE end,
    volume_widget = Widget:new{ text = "vol 50%" },
}, Player)

local function last() return dirty[#dirty] end

-- A press shows the indicator at once; the apply waits.
local n = #dirty
T.check(p:_applyVolume(10) == 60 and p.volume_pct == 60)
T.check(p:isVolumeIndicatorShown() and p._volume_hud.pct == 60 and p._volume_hud.text.text == "60%")
local rect = p._volume_hud_rect
local hud_w = p._volume_hud:getSize().w
T.check(rect.x == math.floor((600 - hud_w) / 2) and rect.y == 764 - size.h - 12 and rect.h == size.h,
    "centered, just above the corner player")
T.check(#dirty == n + 1 and last().obj == p and last().mode == "fast" and last().region == rect,
    "only the indicator's box, fast, painted by the player")
T.check(#applied == 0 and #timers(0.6) == 1 and #timers(2) == 1, "apply waits; hide timer runs")
T.check(#shown == 0, "no window")

-- Debounce: quick presses restart the audio once, at the last level.
local first_apply = timers(0.6)[1]
p:_applyVolume(10); p:_applyVolume(10); p:_applyVolume(10)
T.check(p.volume_pct == 90 and p._volume_hud.pct == 90)
T.check(#timers(0.6) == 1 and #timers(2) == 1, "one apply and one hide timer, however many presses")
T.check(fire(0.6) == 1 and #applied == 1 and applied[1] == 90, "one restart, at 90")
first_apply()
T.check(#applied == 1, "a stale apply does nothing")

-- MediaSync:setVolume echoes the level back: no second show.
n = #dirty
p:updateVolume(90)
T.check(#dirty == n, "the player's own apply does not show it twice")

-- At the maximum: the indicator shows 100% on every press, nothing restarts.
p:_applyVolume(10)
T.check(fire(0.6) == 1 and applied[#applied] == 100)
n = #dirty
local na = #applied
T.check(p:_applyVolume(10) == 100 and p._volume_hud.text.text == "100%" and p._volume_hud.pct == 100)
T.check(#dirty == n + 1 and last().mode == "fast" and last().region == p._volume_hud_rect, "shown at the limit")
T.check(#timers(0.6) == 0 and #applied == na, "no restart at the limit")
p:_applyVolume(10)
T.check(#dirty == n + 2 and #timers(0.6) == 0 and #timers(2) == 1, "each press at the limit shows it again")

-- Down to 0 % and below.
p.volume_pct = 10
p:_applyVolume(-10)
T.check(p.volume_pct == 0 and p._volume_hud.icon.file:match("volume_mute%.svg$") and p._volume_hud.text.text == "0%")
fire(0.6)
T.check(applied[#applied] == 0)
n = #dirty
T.check(p:_applyVolume(-10) == 0 and #dirty == n + 1 and #timers(0.6) == 0, "shown at 0 % too, no restart")

-- Ten even steps from 0 to the maximum.
local levels = {}
for _i = 1, 10 do levels[#levels + 1] = p:_applyVolume(10) end
T.check(table.concat(levels, ",") == "10,20,30,40,50,60,70,80,90,100")
fire(0.6)

-- A level saved off the grid moves to the next grid value in the pressed direction.
p.volume_pct = 94; T.check(p:_applyVolume(-10) == 90)
p.volume_pct = 94; T.check(p:_applyVolume(10) == 100)
p.volume_pct = 5; T.check(p:_applyVolume(-10) == 0)
fire(0.6)

-- The player paints it over itself, opaque even on a translucent corner.
local canvas = { getType = function() return 0 end, getInverse = function() return 0 end,
    addblitFrom = function() end }
p.alpha = 0.4
p._corner_pill, p._corner_divider = nil, nil
p:paintTo(canvas, 0, 0)
local painted = p._volume_hud.frame.last_paint
T.check(painted and painted[1] == p._volume_hud_rect.x and painted[2] == p._volume_hud_rect.y and painted[3] == canvas,
    "on the screen, not in the corner's blended layer")
T.check(p._corner_button.last_paint[3].layer, "the corner itself still blends")
p.alpha = nil

local function fulls(from)
    local count = 0
    for i = from + 1, #dirty do if dirty[i].mode == "full" then count = count + 1 end end
    return count
end

-- Auto-hide, no book under the corner (Home): its box flashes once.
rect = p._volume_hud_rect
n = #dirty
T.check(fire(2) == 1 and not p:isVolumeIndicatorShown())
T.check(#dirty == n + 1 and last().obj == "all" and last().mode == "full" and last().region == rect,
    "a flashing refresh of the box, repainted from the windows below")
p._volume_hud.frame.last_paint = nil
p:paintTo(canvas, 0, 0)
T.check(not p._volume_hud.frame.last_paint, "hidden: not painted")

-- Keys still reach the player: the indicator is no window.
local PageButtons = S.load("pagebuttons.lua")
local reader = { name = "ReaderUI", covers_fullscreen = true, document = {} }
UI._window_stack = { { widget = reader }, { widget = p } }
plugin.media_sync = { playback_bar = p, state = "playing" }
p:_applyVolume(-10)
T.check(#UI._window_stack == 2 and #shown == 0, "nothing added to the window stack")
T.check(PageButtons.player() == p, "the page buttons still drive the player while it shows")
fire(0.6)

-- In a book: a burst of changes keeps its fast box refreshes and never
-- flashes; the hide gives the whole page one full refresh, in the frame
-- that repaints the book (as after a menu closes over it).
n = #dirty
for _i = 1, 4 do
    p:_applyVolume(10)
    T.check(last().mode == "fast" and last().region == p._volume_hud_rect, "each change: fast, its box only")
    T.check(#timers(2) == 1, "a new change restarts the one pending hide")
end
T.check(fulls(n) == 0, "no flash while it shows")
fire(0.6)
n = #dirty
T.check(fire(2) == 1 and not p:isVolumeIndicatorShown())
T.check(#dirty == n + 1 and fulls(n) == 1, "the hide: one refresh, full")
T.check(last().obj == reader and last().region == nil, "the whole page, with the book repainted under the player")
T.check(fire(2) == 0 and #dirty == n + 1, "nothing more after the hide")

-- A change before the hide cancels the pending hide: no flash at the old time.
p:_applyVolume(-10)
local pending_hide = timers(2)[1]
n = #dirty
p:_applyVolume(-10)
T.check(timers(2)[1] ~= pending_hide and #timers(2) == 1, "the earlier hide is cancelled")
pending_hide()
T.check(p:isVolumeIndicatorShown() and fulls(n) == 0, "a stale hide does nothing")
fire(0.6)
T.check(fire(2) == 1 and fulls(n) == 1, "one flash, after the last change")

-- A dialog over the book still flashes the whole page; a full-screen window
-- over the book (or a book closing) gets only the box flash.
local dialog = { name = "Dialog" }
UI._window_stack = { { widget = reader }, { widget = dialog }, { widget = p } }
p:showVolumeIndicator(); fire(2)
T.check(last().obj == reader and last().mode == "full" and last().region == nil)
local other = { name = "FileManager", covers_fullscreen = true }
UI._window_stack = { { widget = reader }, { widget = other }, { widget = p } }
p:showVolumeIndicator(); rect = p._volume_hud_rect; fire(2)
T.check(last().obj == "all" and last().mode == "full" and last().region == rect, "Home over the book: the box")
UI._window_stack = { { widget = reader }, { widget = p } }
reader.tearing_down = true
p:showVolumeIndicator(); rect = p._volume_hud_rect; fire(2)
T.check(last().obj == "all" and last().region == rect, "a closing book: the box")
reader.tearing_down = nil

-- Power within the hide delay: the sleep screen covers the indicator, so it
-- goes quietly. No flash on the sleep screen, no pending hide, and the event
-- still passes on.
local saver = { name = "ScreenSaver", covers_fullscreen = true }
UI._window_stack = { { widget = reader }, { widget = p }, { widget = saver } }
p:_applyVolume(-10)
T.check(p:isVolumeIndicatorShown() and #timers(2) == 1)
n = #dirty
T.check(p:handleEvent({ handler = "onSuspend", args = {} }) == false, "the event is not swallowed")
T.check(not p:isVolumeIndicatorShown() and #timers(2) == 0, "dropped with its hide timer")
T.check(fire(2) == 0 and #dirty == n and fulls(n) == 0, "nothing refreshes over the sleep screen")
fire(0.6)
UI._window_stack = { { widget = reader }, { widget = p } }

-- A volume set elsewhere (another control) shows it too.
n = #dirty
p:updateVolume(30)
T.check(p:isVolumeIndicatorShown() and p._volume_hud.pct == 30 and #dirty == n + 1)
fire(2)

-- A caller that confirms the level itself updates it quietly.
n = #dirty
p:updateVolume(40, true)
T.check(p.volume_pct == 40 and not p:isVolumeIndicatorShown() and #dirty == n and #timers(2) == 0,
    "quiet update: no indicator")
p.volume_pct = 30

-- Hidden or suppressed player: the level changes, nothing shows.
p.visible = false
n = #dirty
p:_applyVolume(10)
T.check(p.volume_pct == 40 and not p:isVolumeIndicatorShown() and #dirty == n)
p.visible, p.suppressed = true, true
p:_applyVolume(10)
T.check(p.volume_pct == 50 and not p:isVolumeIndicatorShown() and #dirty == n)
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
T.check(p:isExpanded() and p.dimen.y == 800 - 416)
n = #dirty
p:_applyVolume(10)
T.check(p.volume_pct == 60 and not p:isVolumeIndicatorShown() and chip[#chip] == "volume" and #dirty == n,
    "the chip shows the level; no box")
T.check(fire(0.6) == 1 and applied[#applied] == 60)
-- The classic bar: the indicator sits just above it.
p._tall_bar, p._tall = nil, nil
p:_applyMinimizedGeometry()
p:showVolumeIndicator()
rect = p._volume_hud_rect
T.check(rect.y == 800 - 44 - size.h - 12)
-- The player shrinks to the corner while it shows: the old box is uncovered.
p._tiny = true
p:_applyMinimizedGeometry()
n = #dirty
p:_applyVolume(10)
T.check(dirty[n + 1].obj == "all" and dirty[n + 1].region == rect, "old place repainted")
T.check(last().region == p._volume_hud_rect and p._volume_hud_rect.y == 764 - size.h - 12)

-- Closing the player takes the indicator along; a waiting level still applies.
rect = p._volume_hud_rect
n = #dirty
local hud = p._volume_hud
p:onCloseWidget()
T.check(not p:isVolumeIndicatorShown() and #timers(2) == 0)
T.check(hud.frame == nil and p._volume_hud == nil, "the indicator is freed with the player")
T.check(dirty[n + 1].obj == "all" and dirty[n + 1].mode == "ui" and dirty[n + 1].region == rect,
    "regional repaint: the player's close owns the screen's refresh")
T.check(fire(0.6) == 1 and applied[#applied] == 70, "the waiting level applies")

-- A display without e-ink refreshes it, and its hide, with "ui".
p._isEink = function() return false end
p:_applyVolume(-10)
T.check(last().mode == "ui")
fire(0.6); fire(2)
T.check(last().mode == "ui" and last().obj == "all", "no flash without e-ink")
T.check(#scheduled == 0, "no timers left")

-- Volume on the device (volume_live): every press applies at once, no delay timer,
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
T.check(#applied == na + 3 and applied[na + 1] == 60 and applied[na + 3] == 80, "each press applies at once")
T.check(#timers(0.6) == 0, "no apply delay")
T.check(shows == 3, "the indicator shows once per press")
p:updateVolume(80)
T.check(shows == 3, "the device confirming the level shows nothing more")
n = #dirty
p:updateVolume(80)
T.check(#dirty == n, "an unchanged level: no refresh")
p:updateVolume(35)
T.check(shows == 4 and p._volume_hud.pct == 35, "a headset change shows the indicator")
p:updateVolume(45, true)
T.check(shows == 4 and p.volume_pct == 45, "the start read is quiet")
p.showVolumeIndicator = show
fire(2)
T.finish()
