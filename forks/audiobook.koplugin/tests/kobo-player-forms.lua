-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua
-- covers: forks/audiobook.koplugin/icons/lucide-fine/expand_less.svg forks/audiobook.koplugin/miniicon.lua
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/pagebuttons.lua
-- covers: forks/audiobook.koplugin/playerbar.lua
-- tier: read-along
-- R79: "Player opens as" (Bottom player / Minified player / No player / Last
-- used) and the minified player's up-chevron button, with the real
-- audiobookplayer.lua, playerbar.lua and pagebuttons.lua on a stubbed
-- KOReader at the Kobo's scale (1264 x 1680):
--   * the form narration starts in, for each setting, and Last used;
--   * open, close, expand and minimize in each form, what is saved;
--   * No player: nothing drawn, no refresh, every touch goes to the page, page
--     keys still reach the player, ⌄ of the bar opened on demand goes back to
--     nothing, the listening lock screen shows the bar and gives No player back;
--   * the up-chevron button: left of the pill, a circle drawn like play/pause
--     (R85: outlined, ink chevron, see-through at the corner's opacity), a tap or a hold
--     opens the bottom player; the play button's hold still does;
--   * the setting changed while narration runs (applyOpenForm).
-- Then the R79 safety rule: narration is never playing with no way to stop it
-- from the screen. With main.lua's Open the player too (_narrationPlayer,
-- openNarrationPlayer, _applyPlayerOpensAs), every combination of
--   * Player opens as: Bottom, Minified, No player, Last used (bar / corner);
--   * the listening lock screen: up or not;
--   * the bar's controls: locked or not;
--   * what happens next: nothing; "Player opens as" changed while playing
--     (each value to each other); ✕;
-- ends with narration stopped, or a control on screen that pauses it, or one
-- step to one: a hold on the Lock button (locked controls), or the reader
-- menu's Open the player (No player). Each way is exercised: the tap or hold
-- lands on the real bar or corner and narration must end up paused.
-- (Closing the book while it plays, in main.lua and mediasync.lua:
-- kobo-player-space.lua 7.)
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local S = T.use("player")()
local W, H, Screen, BB, canvas, UI = 1264, 1680, S.Screen, S.BB, S.canvas, S.UI
local dirty, shows = S.dirty, S.shows
-- The loading bar (R72) records what it is told.
local loading = {}
package.loaded.fern_loading_bar = {
    set = function(id, v) loading[#loading + 1] = { "set", id, v } end,
    stop = function(id) loading[#loading + 1] = { "stop", id } end,
}

local Player = S.load("audiobookplayer.lua")
local PlayerBar = assert(Player.speedModule("playerbar"), "playerbar.lua loads")
local PageButtons = S.load("pagebuttons.lua")

-- ── The setting ──
local opts = {}
local writes = S.writes
local plugin = S.settings(opts)
local function forgetWrites() while #writes > 0 do table.remove(writes) end end
T.check(Player.openSetting(plugin) == "bottom" and Player.openForm(plugin) == "bottom", "default: Bottom player")
opts.player_opens_as = "sideways"
T.check(Player.openForm(plugin) == "bottom", "an unknown value counts as Bottom player")
for _, mode in ipairs{ "bottom", "minified", "none" } do
    opts.player_opens_as = mode
    T.check(Player.openForm(plugin) == mode, mode .. " opens as " .. mode)
end
opts.player_opens_as = "last"
opts.corner_audio_player = true
T.check(Player.openForm(plugin) == "minified", "Last used: the corner it was left in")
opts.corner_audio_player = false
T.check(Player.openForm(plugin) == "bottom", "Last used: the bar it was left in")
opts.corner_audio_player = nil
T.check(Player.openForm(plugin) == "bottom", "Last used with nothing remembered: Bottom player")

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
    return S.gesture(p, kind, x, y)
end
local function mark() return #dirty, #writes end
local function since(n) local t = {} for i = n + 1, #dirty do t[#t + 1] = dirty[i] end return t end

-- 1. Bottom player (the default): the taller bar from the start.
local p = newPlayer("bottom")
T.check(p:isExpanded() and not p:isNoPlayer() and p.dimen.h == 416 and p.dimen.y == H - 416,
    "Bottom player: the taller bar at the bottom")
T.check(shows[#shows].mode == "ui", "shown with its own refresh")
-- ⌄ minimizes to the corner, saved as the last form; the hold opens it again.
local n, wn = mark()
T.check(p:collapse() and p._tiny and not p:isExpanded(), "⌄: the corner")
T.check(opts.corner_audio_player == true, "the corner is remembered")
local d = since(n)
T.check(#d == 1 and d[1].obj == "all" and d[1].mode == "ui" and d[1].region.h == 416,
    "one ui refresh of the old bar and the corner")
local cx = p:_cornerButtonX() + 10
T.check(gesture(p, "hold", cx, p.dimen.y + 10) and p:isExpanded(), "the play button's hold still opens the bottom player")
gesture(p, "hold_release", cx, p.dimen.y + 10)
T.check(opts.corner_audio_player == false, "the bar is remembered")
-- ✕ closes (stops narration) as before.
calls = {}
p:onClose()
T.check(calls[1] == "close", "✕ stops narration")
p:hide()
T.check(dirty[#dirty].mode == "full", "closing a shown player clears it with one full refresh, as before")

-- 2. Minified player: the corner with its up-chevron button.
p = newPlayer("minified")
T.check(p._tiny and not p:isExpanded() and not p:isNoPlayer(), "Minified player: the corner")
local layout = p:_cornerLayout()
local size = p._corner_open_size
T.check(size and size == p._corner_button.width and layout.open_w == size, "the bubble is as large as the play circle")
T.check(layout.pill_x == size + p._corner_gap and layout.pill_x > 0, "the pill starts after the bubble and a gap")
T.check(layout.play_x == layout.pill_x + layout.pill_w + p._corner_gap, "the play circle keeps its place after the pill")
T.check(p.dimen.w == layout.w and p.dimen.x + p.dimen.w == W - Screen:scaleBySize(6),
    "the corner grows leftward; play/pause keeps its coordinates")
local y = p.dimen.y + math.floor(p.dimen.h / 2)
T.check(p:_cornerHit(p.dimen.x + 2) == "open" and p:_cornerHit(p.dimen.x + size - 1) == "open", "the bubble's hit box")
T.check(p:_cornerHit(p.dimen.x + size + 1) == nil, "the gap after it is the page's")
T.check(p:_cornerHit(p.dimen.x + layout.pill_x + 2) == "back", "then the pill: skip back")
T.check(p:_cornerHit(p.dimen.x + layout.play_x + 2) == "play", "then play/pause")
-- The rest of the corner works as before.
calls, behind = {}, {}
T.check(gesture(p, "tap", p.dimen.x + layout.play_x + 10, y) and calls[1] == "play", "tap play: play/pause")
T.check(gesture(p, "tap", p.dimen.x + layout.pill_x + 10, y) and calls[2] == "back 15", "tap the pill: skip")
T.check(gesture(p, "tap", p.dimen.x + size + 2, y) and behind[1] == "tap", "a tap in the gap reaches the page")
T.check(gesture(p, "tap", 100, 100) and behind[2] == "tap", "a tap on the page reaches it")
-- Its painting (R85): drawn exactly like the play/pause circle (the same
-- outline, theme background, ink glyph and size), and blended with the rest
-- of the corner at its opacity, never painted opaque over it.
local open, play = p._corner_open, p._corner_button
T.check(open and open.symbol == "expand_less", "an up chevron (lucide-fine expand_less)")
T.check(open and open[1][1].file:match("/icons/lucide%-fine/expand_less%.svg$"), "from the controls' own icon set")
local f = io.open(T.plugin() .. "/icons/lucide-fine/expand_less.svg")
local svg = f and f:read("*a") or ""
if f then f:close() end
T.check(svg:find('stroke="#000"', 1, true) and svg:find('stroke-width="1.6"', 1, true)
    and svg:find('fill="none"', 1, true), "an ink glyph at the controls' stroke, not a white one")
T.check(open and open.width == play.width and open.height == play.height and open.circle and play.circle,
    "a circle the play button's size")
T.check(open and open.bordersize == play.bordersize and open.bordersize > 0, "the play circle's thin outline")
T.check(open and open.background == play.background and open.color == play.color,
    "the play circle's background and outline colour (no accent fill)")
T.check(open and open.icon_size == play.icon_size and open.image_size == play.image_size, "the play glyph's size")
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
T.check(same(rows(bb.calls, p.dimen.x), rows(bb.calls, p.dimen.x + layout.play_x)),
    "opaque corner: the open circle paints the same rows as the play circle")
T.check(noAccent(bb.calls), "no filled accent bubble")
bb = paintCorner(0.4)
local blend
for _, c in ipairs(bb.calls) do
    T.check(c[1] ~= "paintRect" and c[1] ~= "paintRoundedRect", "40%: nothing painted opaque over the blend")
    if c[1] == "addblitFrom" then blend = c end
end
T.check(blend and blend[9] == 0.4 and #layers == 1, "40%: the corner is blended once, at its opacity")
local layer = layers[1]
T.check(layer and same(rows(layer.calls, 0), rows(layer.calls, layout.play_x)),
    "40%: the open circle is in the blended layer, drawn as the play circle")
T.check(layer and noAccent(layer.calls), "40%: no accent bubble in it")
Screen.night_mode = true
bb = paintCorner(nil)
T.check(same(rows(bb.calls, p.dimen.x), rows(bb.calls, p.dimen.x + layout.play_x)) and noAccent(bb.calls),
    "night mode: still drawn as the play circle (the glyph inverts with it)")
Screen.night_mode = nil
p.alpha = nil
p:refreshCornerOpacity()
-- A tap on the bubble opens the bottom player: one ui refresh, remembered.
n = mark()
T.check(gesture(p, "tap", p.dimen.x + 10, y) and p:isExpanded(), "the bubble's tap opens the bottom player")
d = since(n)
T.check(#d == 1 and d[1].mode == "ui" and d[1].region.y == H - 416, "one ui refresh, no flash")
T.check(opts.corner_audio_player == false, "Last used: the bar")
p:collapse()
-- A hold on the bubble opens it too, and its lift is the bar's own.
local bx, by = p.dimen.x + 10, p.dimen.y + 10
T.check(gesture(p, "hold", bx, by) and p:isExpanded(), "the bubble's hold opens the bottom player")
behind = {}
T.check(gesture(p, "hold_release", bx, by) and #behind == 0, "its lift does not reach the page")
p:collapse()
-- Without the taller bar (playerbar.lua missing) there is no bubble.
local tall = p._tall_bar
p._tall_bar = nil
T.check(p:_cornerOpenWidth() == 0 and p:_cornerLayout().pill_x == 0, "no bar to open: no bubble")
p._tall_bar = tall
p:hide()

-- 3. Last used: the form the previous session was left in.
opts.corner_audio_player = true
p = newPlayer("last")
T.check(p._tiny and not p:isExpanded(), "Last used: the corner")
p:expand()
p:hide()
p = newPlayer("last")
T.check(p:isExpanded(), "Last used: the bar it was left in")
p:hide()

-- 4. No player.
forgetWrites()
local shows_before = #shows
p = newPlayer("none")
T.check(p:isNoPlayer() and not p:isExpanded() and not p._tiny, "No player: no form on screen")
T.check(shows[shows_before + 1].w == p and shows[shows_before + 1].mode == nil, "shown without a refresh")
T.check(UI._window_stack[#UI._window_stack].widget == p and p.visible, "still the player window (page keys, lock screen)")
T.check(p.dimen.w == 0 and p.dimen.h == 0 and not p.covers_footer and not p.alpha, "an empty rectangle")
-- Nothing drawn.
local images = #S.icons
local bb = canvas()
p._mini_bar.last_paint = nil
p:paintTo(bb, 0, 0)
T.check(#bb.calls == 0 and #S.icons == images and not p._mini_bar.last_paint, "paints nothing")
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
T.check(p.dimen.y == H - 60 and p.dimen.w == 0, "a status bar shown: the empty rectangle moves above it")
p.keep_reader_status_bars, p.ui_widget = nil, nil
p:onFooterChanged()
T.check(#since(n) == 0, "no refresh while nothing is on screen: " .. #since(n))
T.check(loading[#loading - 1][1] == "set" and loading[#loading][1] == "stop", "the loading bar still shows loading")
-- Every touch is the page's, the bottom-right corner included.
behind = {}
for _, g in ipairs{ { "tap", W - 5, H - 5 }, { "hold", W - 30, H - 30 }, { "swipe", 600, 900 }, { "tap", 10, H - 10 } } do
    gesture(p, g[1], g[2], g[3])
end
T.check(#behind == 4, "every touch reaches the page: " .. #behind)
-- Page buttons still control narration.
T.check(PageButtons.player() == p, "page keys find the player")
-- The menu's Open the player: the bottom player on demand, not saved.
n = mark()
T.check(p:expand() and p:isExpanded() and not p:isNoPlayer(), "expand: the bottom player")
d = since(n)
T.check(#d == 1 and d[1].mode == "ui" and d[1].region.y == H - 416 and d[1].region.h == 416,
    "one ui refresh of the bar's rectangle")
T.check(PageButtons.player() == p, "page keys still find it")
-- ⌄ closes it: back to no player.
n = mark()
T.check(p:collapse() and p:isNoPlayer() and not p._tiny, "⌄: back to No player, not the corner")
d = since(n)
T.check(#d == 1 and d[1].mode == "ui" and d[1].region.h == 416, "one ui refresh clears the bar")
-- Through the classic path too (the corner action of a bar without playerbar).
p:expand()
p:_setTiny(true)
T.check(p:isNoPlayer(), "minimizing the bar opened from No player gives No player")
T.check(#writes == 0, "No player saves nothing: " .. table.concat(writes, ","))
-- ✕ on the bar opened on demand stops narration.
p:expand()
calls = {}
p:onClose()
T.check(calls[1] == "close", "✕ on it stops narration")
p:hide()
-- A stop with nothing on screen needs no flash.
p = newPlayer("none")
n = mark()
p:hide()
T.check(#since(n) == 0, "closing No player draws nothing")
-- Rotation: still nothing, no refresh.
p = newPlayer("none")
n = mark()
p:onSetDimensions({ w = H, h = W })
T.check(p:isNoPlayer() and #since(n) == 0 and shows[#shows].mode == nil, "rotation keeps No player, no refresh")
p:onSetDimensions({ w = W, h = H })

-- 5. The listening lock screen shows the bottom player; the unlock gives No player back.
n = mark()
p:setLockScreenMode(true)
T.check(p:isExpanded() and p:isLockScreenMode() and not p.getTallBar(p).L.collapse, "locked: the bar, without ⌄")
T.check(not p:collapse(), "it cannot collapse there")
p:setLockScreenMode(false)
T.check(p:isNoPlayer() and not p:isExpanded(), "unlocked: No player again")
-- Opened on demand, then locked: the unlock gives the bar back, whose ⌄ gives nothing.
p:expand()
p:setLockScreenMode(true)
p:setLockScreenMode(false)
T.check(p:isExpanded() and p:collapse() and p:isNoPlayer(), "locked over the bar opened on demand: back to it")
T.check(#writes == 0, "locking saves nothing")

-- 6. The setting changed while narration runs (applyOpenForm).
T.check(p:applyOpenForm("minified") and p._tiny and not p:isNoPlayer(), "No player -> Minified player")
local corner_rect = p.dimen:copy()
n = mark()
T.check(p:applyOpenForm("none") and p:isNoPlayer(), "Minified -> No player")
d = since(n)
T.check(#d == 1 and d[1].region.x == corner_rect.x and d[1].region.y == corner_rect.y
    and d[1].region.w == corner_rect.w and d[1].region.h == corner_rect.h,
    "only the corner's rectangle refreshes (the empty one adds nothing)")
p:applyOpenForm("minified")
T.check(p:applyOpenForm("bottom") and p:isExpanded(), "Minified -> Bottom player")
T.check(p:applyOpenForm("none") and p:isNoPlayer(), "Bottom -> No player")
T.check(p:applyOpenForm("bottom") and p:isExpanded() and p:collapse() and p._tiny,
    "Bottom from No player: its ⌄ gives the corner (no longer on demand)")
T.check(#writes == 0 or writes[#writes] == "corner_audio_player", "only the form left is remembered")
p:setLockScreenMode(true)
T.check(not p:applyOpenForm("none") and p:isExpanded(), "never while locked")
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
            forgetWrites()
            opts.corner_audio_player = nil
            p = newPlayer(mode)
            if view == "bottom" then p:applyOpenForm("bottom")
            elseif view == "minified" then p:applyOpenForm("minified")
            elseif view == "none" then p:applyOpenForm("none")
            else p:applyOpenForm("none"); p:expand() end
            local remembered = opts.corner_audio_player
            local what = mode .. ", " .. view .. (locked and ", locked" or "")
            T.check(closeBook(p, locked) == 0, "closing the book writes nothing (" .. what .. ")")
            T.check(opts.player_opens_as == mode, "Player opens as unchanged (" .. what .. ")")
            T.check(opts.corner_audio_player == remembered, "Last used memory unchanged by the close (" .. what .. ")")
        end
    end
end
-- The Kobo case: Minified player, the bottom player opened, the book closed:
-- the next book starts minified again.
forgetWrites()
p = newPlayer("minified")
T.check(gesture(p, "tap", p.dimen.x + 10, p.dimen.y + 10) and p:isExpanded(), "the bubble opens the bottom player")
closeBook(p)
p = newPlayer("minified")
T.check(p._tiny and not p:isExpanded() and opts.player_opens_as == "minified", "the next start is minified again")
T.check(#writes == 1 and writes[1] == "corner_audio_player", "only the view memory was written, at the switch")
p:hide()
-- Last used: the view open when the book closed is the next start.
p = newPlayer("last")
p:collapse()
closeBook(p)
p = newPlayer("last")
T.check(p._tiny, "Last used: closed with the corner open -> the corner")
p:expand()
closeBook(p, true)
p = newPlayer("last")
T.check(p:isExpanded(), "Last used: closed (locked) with the bar open -> the bar")
p:hide()

-- 7. Text-to-speech and playback outside a book ignore the setting.
opts.player_opens_as = "none"
local tts = Player:new{ plugin = plugin, start_minimized = true, tts_mode = true, title = "Book" }
T.check(not tts:isNoPlayer() and not tts._tiny, "text-to-speech keeps its bar")
local standalone = Player:new{ plugin = plugin, title = "Song" }
T.check(not standalone:isNoPlayer() and standalone:isExpanded(), "playback outside a book opens the bar")

-- 9. The safety rule: never playing with no way to stop it --------------------------
-- main.lua's Open the player and the setting's live switch, as the menu calls them.
local Audiobook = S.load("main.lua")
for _, fn in pairs(Audiobook) do
    if type(fn) == "function" then
        for i = 1, 200 do
            local name, value = debug.getupvalue(fn, i)
            if not name then break end
            if value == nil and name == "UIManager" then debug.setupvalue(fn, i, UI) end
            if value == nil and name == "Device" then debug.setupvalue(fn, i, S.Device) end
        end
    end
end

opts = {}
ms = { overlay_mode = true, state = "stopped", _reserveMiniBarSpace = function() end }
plugin = setmetatable({
    media_sync = ms, _init_ok = true,
    getSetting = function(_, k, default) if opts[k] == nil then return default end return opts[k] end,
    setSetting = function(_, k, v) opts[k] = v end,
}, { __index = Audiobook })

local function openAs(mode, last_corner)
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
        -- The bar's controls are locked: its Lock button shows; a hold unlocks.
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
local states = 0
local function record(label, p)
    local steps, why = waysToPause(p)
    local ok = steps == "stopped" or (type(steps) == "number" and steps <= 1)
    T.check(ok, label .. ": " .. tostring(steps) .. " " .. tostring(why or ""))
    states = states + 1
end
-- A cell: the form, then the listening lock screen and the controls lock.
local function cell(form, lockscreen, controls)
    local p = openAs(form[2], form[3])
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
            -- menu, under the listening lock screen too: refused there), then unlocked.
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
            -- the player, the corner's up-chevron button or the Lock button's hold).
            do
                local p = cell(form, lockscreen, controls)
                if p:isNoPlayer() then plugin:openNarrationPlayer() end
                if p._tiny and not p:isExpanded() then onCorner(p, "tap", "open") end
                if p:isControlsLocked() then onBar(p, "hold", "lock"); gesture(p, "hold_release", 0, 0) end
                local reached = p:isExpanded() and onBar(p, "tap", "close")
                T.check(reached, name(form, lockscreen, controls, "✕ reached"))
                T.check(ms.state == "stopped", name(form, lockscreen, controls, "✕ stops narration"))
                record(name(form, lockscreen, controls, "✕"), p)
            end
        end
    end
end

-- No player with the controls locked before the bar went: Open the player
-- shows the bar unlocked (one step to pause), and says so to the owner.
local told
p = openAs("bottom")
p.on_controls_lock = function(on) told = on end
T.check(onBar(p, "tap", "lock") and p:isControlsLocked(), "the Lock chip locks the bar's controls")
opts.player_opens_as = "none"
plugin:_applyPlayerOpensAs(false)
T.check(p:isNoPlayer() and plugin:openNarrationPlayer() and p:isExpanded() and not p:isControlsLocked()
    and told == false, "Open the player: the bar's controls unlocked")
T.check(onBar(p, "tap", "play") and ms.state == "paused", "and its play pauses")
-- Opened on demand, locked again: ✕ and ⌄ are locked, the chip's hold still unlocks.
ms.state = "playing"
T.check(onBar(p, "tap", "lock") and p:isControlsLocked(), "locked again")
T.check(onBar(p, "tap", "collapse") and p:isExpanded(), "a locked ⌄ does nothing")
T.check(onBar(p, "tap", "close") and ms.state == "playing", "a locked ✕ does nothing")
T.check(onBar(p, "hold", "lock") and not p:isControlsLocked(), "the chip's hold unlocks")
gesture(p, "hold_release", 0, 0)

-- Paused, with No player: Open the player still reaches the bar.
p = openAs("none")
ms.state = "paused"
T.check(plugin:_narrationPlayer() == p and plugin:openNarrationPlayer() and p:isExpanded(),
    "paused with No player: Open the player opens the bar")

T.eq(states, 140, "every state was tried")
T.finish()
