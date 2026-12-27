-- run-host:
-- covers: patches/FernWindow.lua patches/KoboTheme.lua forks/audiobook.koplugin/volumeindicator.lua
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/tests/support/player.lua
-- covers: forks/audiobook.koplugin/miniicon.lua
-- tier: read-along
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local S = dofile(T.plugin() .. "/tests/support/player.lua")(T){}
local Theme = T.patch("KoboTheme")
local tint
Theme.tintedIcon = function(file, size, color)
    tint = color
    return S.ImageWidget:new{ file = file, width = size, height = size }
end
local W = T.patch("FernWindow")
local Player = S.load("audiobookplayer.lua")
local V = Player.speedModule("volumeindicator")
local m = W.metrics("volume")
local p = setmetatable({ width = 1264, height = 1680, visible = true, _minimized = true,
    dimen = S.Geom:new{ x = 700, y = 1590, w = 552, h = 80 }, _tiny = true,
    volume_pct = 0, current_time_str = "12:04", on_volume = function() error("unexpected write") end,
    _isEink = function() return true end }, Player)
local canvas = S.canvas()
local hud, width, stale
for _, level in ipairs{0, 50, 100, 100} do
    p.volume_pct = level
    T.check(p:showVolumeIndicator())
    if stale then stale() end
    local r = p._volume_hud_rect
    hud = hud or p._volume_hud
    T.eq(p._volume_hud, hud)
    T.eq(hud.text.text, level.."%")
    T.check(not hud.track and not V.fillWidth)
    T.eq(r.h, m.pillHeight)
    width = width or r.w
    T.check(r.w == width and width >= m.width and width < 400)
    T.eq(r.y, p.dimen.y - r.h - S.Screen:scaleBySize(12))
    T.eq(#S.timers(2), 1)
    stale = S.timers(2)[1]
    hud:paintTo(canvas, r.x, r.y)
    T.eq(tint, W.colors().accent)
    T.eq(p.volume_pct, level)
    T.eq(p.current_time_str, "12:04")
end
Theme.set("palette", "rose")
hud:paintTo(canvas, 0, 0)
T.eq(tint, W.colors().accent)
T.eq(#S.shows, 0)
local old = p._volume_hud_rect
S.fire(2)
T.check(not p:isVolumeIndicatorShown())
T.eq(S.dirty[#S.dirty].region, old)
p._tiny, p._none, p.dimen.y = false, true, 1680
T.check(p:showVolumeIndicator())
T.eq(p._volume_hud_rect.y, 1680 - m.pillHeight - S.Screen:scaleBySize(12))
p:hideVolumeIndicator(true)
p._none, p._tall, p._tall_bar = false, true, {}
T.check(not p:showVolumeIndicator())
p._tall, p._tall_bar, p.dimen.y = false, nil, 1540
T.check(p:showVolumeIndicator())
T.eq(p._volume_hud_rect.y, 1540 - m.pillHeight - S.Screen:scaleBySize(12))
T.eq(V.label(-7), "0%")
T.eq(V.label(140), "100%")
T.eq(V.symbol(0), "volume_mute")
T.eq(V.symbol(50), "volume_down")
T.eq(V.symbol(100), "volume_up")
-- The classic bar keeps its own timer and lets further taps through.
p._mini_height = 140
p:_showSyncOverlay(100)
local offset, region = p._sync_overlay, p._sync_overlay_rect
T.check(offset.toast and not offset.modal)
T.eq(offset.radius, m.radius)
T.eq(offset.bordersize, m.edge)
T.eq(offset[1].dimen.h + 2*offset.bordersize, m.pillHeight)
T.eq(region.y, p:_miniBarY() - region.h - S.Screen:scaleBySize(12))
T.eq(p._sync_overlay_text.text, "Sync +0.1 s")
T.eq(S.shows[#S.shows].mode, "fast")
p:_showSyncOverlay(-102400)
T.eq(p._sync_overlay, offset)
T.eq(p._sync_overlay_text.text, "Sync -102.4 s")
T.eq(S.dirty[#S.dirty].region, region)
T.eq(S.dirty[#S.dirty].mode, "fast")
T.eq(#S.timers(2.5), 1)
S.fire(2.5)
T.check(not p._sync_overlay and not S.UI:isWidgetShown(offset))
T.finish()
