-- run-host:
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/miniicon.lua
-- covers: forks/audiobook.koplugin/playerbar.lua forks/audiobook.koplugin/speedprefs.lua
-- tier: read-along
-- The classic bar, the strip ⌄ shows for an audio file without a book: its height, its buttons in order with and
-- without Back and Skip, and where a tap counts. What was saved for the removed Large player bar changes none of it.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local S = T.use("player")()
local Player = S.load("audiobookplayer.lua")

local calls = {}
local function log(what) return function(value) calls[#calls + 1] = value and what .. " " .. value or what end end
-- The bar as MediaSync builds it for an audio file, after ⌄ on the bottom player.
local function build(opts, large)
    calls = {}
    local p = Player:new{
        plugin = S.settings(opts), large_mini_bar = large, title = "Audiobook", output_name = "A file.mp3",
        is_playing = true, volume_pct = 60, playback_speed = 1.0, current_time_str = "12:04 / 41:10",
        on_play_pause = log("play"), on_skip_back = log("back"), on_skip_forward = log("forward"),
        on_close = log("close"), on_chapter_list = log("chapters"), on_volume = log("volume"),
        on_speed = log("speed"),
    }
    p.visible, p._isEink = true, function() return true end
    p._dispatchGestureBelow = function() return true end
    T.check(p:isExpanded(), "the bottom player opens first")
    p:collapse()
    T.check(not p:isExpanded() and not p._tiny, "⌄ shows the classic bar")
    return p
end
-- The row from left to right: icons by name, the title and clock, the Speed button.
local function row(p)
    local names = {}
    for _, w in ipairs(p._mini_bar[1][1]) do
        if w == p._mini_speed then names[#names + 1] = "speed " .. w.width
        elseif w.symbol then names[#names + 1] = w.symbol .. " " .. w.width
        elseif w.dimen then names[#names + 1] = "title " .. w.dimen.w end
    end
    return table.concat(names, " | ")
end

local PLAIN = "pause 73 | playlist_play 73 | volume_down 73 | volume_up 73 | title 709 | speed 110 | close 73"
local SKIPS = "pause 73 | playlist_play 73 | seek-back-15 73 | seek-forward-15 73 | volume_down 73 | volume_up 73 "
    .. "| title 543 | speed 110 | close 73"
local saved = { large_mini_bar = true, bar_button_order = { "vol_up", "title", "play", "chapters" } }
for _, case in ipairs{ { "nothing saved", {} }, { "the Large player bar saved", saved, true } } do
    local what, opts, large = case[1], case[2], case[3]
    local p = build(opts, large)
    T.eq(p.dimen.h, 93, what .. ": the bar's height")
    T.eq(p.dimen.y, 1680 - 93, what .. ": at the bottom")
    T.eq(row(p), PLAIN, what .. ": the buttons")
    -- A tap counts on the button itself, not above it or in the gap beside it.
    local play = p._mini_play_pause
    play.dimen = S.Geom:new{ x = 20, y = 1597, w = 73, h = 73 }
    S.gesture(p, "tap", 54, 1636)
    T.eq(table.concat(calls, " "), "play", what .. ": a tap on Play")
    S.gesture(p, "tap", 54, 1591)
    S.gesture(p, "tap", 97, 1636)
    T.eq(table.concat(calls, " "), "play", what .. ": above it and beside it")
    -- A new title keeps the bar.
    local bar = p._mini_bar
    p.output_name = "x"
    p:updateOutputName("Another file with a much longer name than the first one.mp3")
    T.check(p._mini_bar == bar and p._mini_title.text == p.output_name, what .. ": a new title on the same bar")

    opts.classic_player_skips = true
    p = build(opts, large)
    T.eq(row(p), SKIPS, what .. ": Back and Skip on the classic bar")
    T.eq(p.dimen.h, 93, what .. ": the same height with them")
end
T.finish()
