-- run-host:
-- covers: forks/audiobook.koplugin/lockscreen.lua forks/audiobook.koplugin/playerbar.lua
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/miniicon.lua
-- tier: read-along
-- The listening lock screen without a cover is black behind its controls and text: in Light mode every pixel is
-- the one Night mode shows, in every state of the bottom player, upright and turned, after each partial repaint too.
-- The visible buffer never holds a light ground while they are painted, only the picture before and the one after.
-- With a cover, and for the bottom player over a book page, not one pixel differs from the plain painting.
-- Real pixel buffers; text and icons are bars in their own ink.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local S = T.use("player"){ bb = "stock" }
local check, eq, ffi, BB, Screen, Widget = T.check, T.eq, require("ffi"), S.BB, S.Screen, S.Widget
local W, H = 1264, 1680
function Screen.getWidth() return W end
function Screen.getHeight() return H end
function Screen.isColorEnabled() return true end
function S.TextWidget:paintTo(bb, x, y)
    local size = self:getSize()
    bb:paintRect(x, y, size.w, size.h, self.fgcolor or BB.COLOR_BLACK)
end
function S.ImageWidget:paintTo(bb, x, y)
    bb:paintRect(x, y, self.width, self.height, (self.file or ""):find("white", 1, true) and BB.COLOR_WHITE or BB.COLOR_BLACK)
end
S.Device.hasFrontlight = function() return true end
local power = { getCapacity = function() return 72 end, isCharging = function() return false end }
S.Device.getPowerDevice = function() return power end
T.module("ui/widget/iconwidget", S.ImageWidget)
T.module("ui/renderimage", { scaleBlitBuffer = function(_, _bb, w, h)
    local scaled = BB.new(w, h, BB.TYPE_BBRGB32)
    scaled:fill(BB.Color8(120))
    return scaled
end })

local LockScreen = S.load("lockscreen.lua")
LockScreen.deps.clockText = function() return "9:41" end
local Player = S.load("audiobookplayer.lua")
local PlayerBar = assert(Player.speedModule("playerbar"), "playerbar.lua loads")

local function player(o)
    local p = setmetatable({
        width = W, height = H, visible = true, is_playing = true, volume_pct = 60, progress = 30,
        current_time_str = "12:04 / 41:10", chapter_title = "8. Chapter Eight", chapter_position = function() return 8, 31 end,
        _speedText = function() return "1×" end, plugin = S.settings({}), VOLUME_STEP = 10,
    }, { __index = Player })
    for name, value in pairs(o or {}) do p[name] = value end
    local bar = PlayerBar:new{ player = p, width = W, lock_screen = o.lock_screen ~= false }
    bar._fill = o.fill or 0
    p.getTallBar = function() return bar end
    return p, bar
end
local function screen()
    local bb = BB.new(W, H, BB.TYPE_BBRGB32)
    bb:fill(BB.Color8(77)) -- a page: what the lock window covers and the bar doesn't
    return bb
end
local function pixels(bb) return ffi.string(bb.data, bb.stride * bb.h) end
--- What the reader sees: Night mode shows the buffer inverted.
local function seen(bb, night)
    if night then bb:invertRect(0, 0, W, H) end
    return bb
end
local function draw(o, night, cover)
    Screen.night_mode = night
    local p, bar = player(o)
    local win = LockScreen.LockWindow.new{ player = p,
        cover_bb = cover and BB.new(600, 900, BB.TYPE_BBRGB32) or nil }
    local bb = screen()
    win:paintTo(bb, 0, 0)
    bar:paintTo(bb, 0, H - bar:getSize().h)
    return seen(bb, night), win, bar, p
end
local function level(bb, x, y) return bb:getPixel(x, y):getColor8().a end

local states = {
    playing = {}, paused = { is_playing = false }, locked = { _controls_locked = true },
    ["hold to unlock"] = { _controls_locked = true, fill = 0.5 },
    ["sleep timer"] = { _sleep_timer_active = true, _sleep_timer_remaining = 1680 },
    loading = { _loading_text = "Loading…" }, ["return to narration"] = { _return_hint_active = true },
}
for _, turned in ipairs{ false, true } do
    W, H = turned and 1680 or 1264, turned and 1264 or 1680
    for name, state in pairs(states) do
        local where = name .. (turned and ", turned" or "")
        local light, win, bar = draw(state, false)
        local dark = draw(state, true)
        check(pixels(light) == pixels(dark), where .. ": Light mode shows what Night mode shows")
        for _, at in ipairs{ { 0, 0 }, { W - 1, 0 }, { 0, H - 1 }, { W - 1, H - 1 }, { math.floor(W / 2), math.floor(H / 2) },
                { 4, H - 200 } } do
            eq(level(light, at[1], at[2]), 0, where .. (": black at %d,%d"):format(at[1], at[2]))
        end
        check(level(light, win.clock_rect.x + 5, win.clock_rect.y + math.floor(win.clock_rect.h / 2)) > 150, where .. ": the clock is light")
        if not state._loading_text then
            check(level(light, bar.L.time_left.x + 4, H - bar.L.h + bar.L.r2.y + math.floor(bar.L.r2.h / 2)) > 200, where .. ": the times are light")
        end
        -- The mode is Light again after the paint, and a paint that fails leaves it so.
        Screen.night_mode = false
        bar:paintTo(screen(), 0, 0)
        eq(Screen.night_mode, false, where .. ": Light mode after a paint")
        -- One window repainted alone (a clock tick, the knob, a tap) gives the same screen.
        local again = light
        win:paintTo(again, 0, 0); bar:paintTo(again, 0, H - bar.L.h)
        check(pixels(again) == pixels(dark), where .. ": painted twice, the same")
        bar:paintTo(again, 0, H - bar.L.h)
        check(pixels(again) == pixels(dark), where .. ": the bar painted alone, the same")
        win:free()
    end
end
W, H = 1264, 1680

-- Any page color: the black look stays black, pixel for pixel, in both modes. The paper with a cover keeps the page's.
local function paged(color, state)
    local o = { plugin = S.settings({}) }
    for name, value in pairs(state or {}) do o[name] = value end
    o.plugin.ui = { view = { page_bgcolor = color } }
    return o
end
for _, night in ipairs{ false, true } do
    for name, state in pairs(states) do
        local plain = draw(paged(BB.COLOR_WHITE, state), night)
        for _, shade in ipairs{ 0xDD, 0x88, 0 } do
            check(pixels(draw(paged(BB.Color8(shade), state), night)) == pixels(plain),
                ("%s, %s mode, page color %d: the same black look"):format(name, night and "Night" or "Light", shade))
        end
    end
end
local sepia, _, paper_bar = draw(paged(BB.Color8(0xDD)), false, true)
eq(level(sepia, 0, 0) .. " " .. level(sepia, 4, H - paper_bar.L.h + 200), "221 221", "a cover: the paper is the page's color")

-- Turned while it is open, and changed to Night mode and back: what a listening lock screen opened that way shows.
Screen.night_mode = false
local _, open_win, open_bar, open_player = draw(states.playing, false)
local function shown(night)
    Screen.night_mode = night
    if open_bar.width ~= W then -- the player builds a new bar for a turned screen
        open_bar = PlayerBar:new{ player = open_player, width = W, lock_screen = true }
    end
    local bb = screen()
    open_win:paintTo(bb, 0, 0)
    open_bar:paintTo(bb, 0, H - open_bar:getSize().h)
    return pixels(seen(bb, night))
end
for _, step in ipairs{ { "changed to Night mode", 1264, 1680, true }, { "turned in Night mode", 1680, 1264, true },
        { "changed back to Light mode", 1680, 1264, false }, { "turned back", 1264, 1680, false },
        { "turned in Light mode", 1680, 1264, false } } do
    W, H = step[2], step[3]
    local got = shown(step[4])
    check(got == pixels(draw(states.playing, true)), step[1] .. " while open: the same black look")
end
W, H, Screen.night_mode = 1264, 1680, false
open_win:free()

-- What the panel could show in the middle of a paint: after every call on the visible buffer, each pixel looked at is
-- the one from before the paint or the one after it. Upright, turned, and on a buffer that is turned itself (the Kobo's).
local function watched(bb, step)
    return setmetatable({}, { __index = function(_, name)
        local value = bb[name]
        if type(value) ~= "function" then return value end
        return function(_, ...)
            local result = value(bb, ...)
            step(name)
            return result
        end
    end })
end
local function sample(bb, y0)
    local got = {}
    for y = y0, H - 1, 13 do
        for x = 0, W - 1, 17 do got[#got + 1] = level(bb, x, y) end
    end
    return got
end
local function between(widget, bb, y)
    local before, steps = sample(bb, y), {}
    widget:paintTo(watched(bb, function(name)
        if not name:match("^get") then steps[#steps + 1] = { name, sample(bb, y) } end
    end), 0, y)
    local after = sample(bb, y)
    check(#steps > 0, "the paint was watched")
    for _, step in ipairs(steps) do
        local strange = 0
        for i, now in ipairs(step[2]) do
            if now ~= before[i] and now ~= after[i] then strange = strange + 1 end
        end
        if strange > 0 then return ("%d pixels of neither picture after %s"):format(strange, step[1]) end
    end
    return "none"
end
Screen.night_mode = false
for _, turn in ipairs{ { "upright", 1264, 1680, 0 }, { "turned", 1680, 1264, 0 }, { "a turned buffer", 1680, 1264, 1 } } do
    W, H = turn[2], turn[3]
    for _, name in ipairs{ "playing", "hold to unlock", "sleep timer", "loading" } do
        local where = name .. ", " .. turn[1]
        local p, bar = player(states[name])
        local win = LockScreen.LockWindow.new{ player = p }
        local bb = turn[4] == 0 and screen() or BB.new(H, W, BB.TYPE_BBRGB32)
        if turn[4] ~= 0 then bb:fill(BB.Color8(77)); bb:setRotation(turn[4]) end
        local opened
        bar._openRefresh = function(self) opened = self.dimen:copy() end
        local made, new = {}, BB.new
        BB.new = function(...) local b = new(...); made[#made + 1] = b; return b end
        local y = H - bar:getSize().h
        eq(between(win, bb, 0), "none", where .. ": the first picture")
        eq(between(bar, bb, y), "none", where .. ": the bottom player's first paint")
        p.current_time_str, p.progress = "12:05 / 41:10", 31
        eq(between(bar, bb, y), "none", where .. ": a second later")
        eq(between(win, bb, 0), "none", where .. ": the clock's minute")
        eq(between(bar, bb, y), "none", where .. ": the bottom player after it")
        BB.new = new
        local kept = 0
        for _, b in ipairs(made) do kept = kept + b:getAllocated() end
        eq(kept, 0, where .. ": no buffer is kept")
        for _, d in ipairs{ opened, bar.dimen } do
            eq(("%d,%d %dx%d"):format(d.x, d.y, d.w, d.h), ("0,%d %dx%d"):format(y, W, bar.L.h), where .. ": taps and refreshes know the place")
        end
        if turn[4] ~= 0 then
            local upright = screen()
            win:paintTo(upright, 0, 0); bar:paintTo(upright, 0, y)
            local flat = screen()
            flat:blitFrom(bb, 0, 0, 0, 0, W, H)
            check(pixels(flat) == pixels(upright), where .. ": the same picture")
        end
        win:free()
    end
end
W, H = 1264, 1680

-- A paint that fails doesn't leave Fern in Night mode, nor half a picture on the screen.
Screen.night_mode = false
local untouched = screen()
local ok, err = pcall(PlayerBar.paintDark, untouched, 0, 0, 10, 10, function(layer)
    layer:fill(BB.COLOR_WHITE)
    error("no paint", 0)
end)
check(not ok and err == "no paint" and Screen.night_mode == false, "a failed paint is told, and the mode is back")
check(pixels(untouched) == pixels(screen()), "a failed paint leaves the picture before it")

-- With a cover: the painting itself, in both modes. A cover that can't be scaled counts as none.
for _, night in ipairs{ false, true } do
    local dark = PlayerBar.paintDark
    PlayerBar.paintDark = function() error("the dark painting ran with a cover") end
    local with, win, _, p = draw(states.playing, night, true)
    check(win.cover_rect and not win.dark and not p.lock_screen_dark, "a cover: the look it has")
    eq(level(with, 0, 0), night and 0 or 255, "a cover: the paper follows the mode")
    PlayerBar.paintDark = dark
end
local scale = package.loaded["ui/renderimage"].scaleBlitBuffer
package.loaded["ui/renderimage"].scaleBlitBuffer = function() error("scaling unavailable") end
eq(level((draw(states.playing, false, true)), 0, 0), 0, "a cover that can't be shown: black")
package.loaded["ui/renderimage"].scaleBlitBuffer = scale

-- Over a book page the bottom player keeps its paper, also after a lock without a cover.
Screen.night_mode = false
local _, win, bar, p = draw(states.playing, false)
check(p.lock_screen_dark, "the bar is told")
win:free()
eq(p.lock_screen_dark, nil, "and told again when the listening lock screen closes")
p.lock_screen_dark = true
bar.lock_screen = false
local page = screen()
bar:paintTo(page, 0, 0)
eq(level(page, 4, 200), 255, "over a book page the bar is white")

T.finish()
