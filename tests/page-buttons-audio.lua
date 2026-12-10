-- run-host: {fork} {patches}/2-physical-page-hold.lua {stock} {tmp}
-- Page buttons control narration audio (the audiobook plugin's pagebuttons.lua)
-- on top of the physical page-hold patch, with the real player volume, play/pause
-- and speed-button methods driving the real MediaSync and MediaEngine on the
-- read-along test world's virtual clock (tests/support/speed-world.lua).
--
-- Covers: routing in a session and outside it, short press vs hold (the patch's
-- 550 ms on hardware timestamps), the volume-up button in all four rotations with
-- and without inverted page-turn buttons (KOReader's own rotation map, read from
-- the stock tree: the upper button in portrait, the right one in landscape), the
-- 10-step volume grid and its limits, the setting off, a dialog or text-to-speech
-- in front, the volume being heard, speed cycling with wrap, no page turn for a
-- claimed press, and the sentence mode: a press steps to the next or previous
-- sentence (or highlighted group), across audio parts and while paused, and a
-- hold changes the volume, repeating while the button stays down; paused steps
-- with playback latency, an exact put-back of an off-grid level, and "previous"
-- into the part before landing on its last highlighted group. The sentence
-- mode cases use the older Sentence steps switch, so they also cover its
-- migration; the last cases set the press and hold selects directly: every
-- choice, the mixed pairs, the defaults, and saving a select.
-- Arguments: the plugin checkout, the page-hold patch, the stock KOReader tree and
-- an empty temporary directory.
local fork = assert(arg[1], "pass the audiobook plugin dir"):gsub("/?$", "/")
local hold_patch = assert(arg[2], "pass patches/2-physical-page-hold.lua")
local stock = assert(arg[3], "pass the stock KOReader tree")

local W = dofile(fork .. "tests/support/speed-world.lua").load(fork)
W.tmp = assert(arg[4], "pass an empty temporary directory")
local UI = W.UI
local function noop() end

-- KOReader's rotation map for page keys, from the stock frontend/device/input.lua.
local rotation_map = { [0] = {}, {}, {}, {} }
do
    local f = assert(io.open(stock .. "/frontend/device/input.lua"))
    local src = f:read("*a")
    f:close()
    local names = { DEVICE_ROTATED_UPRIGHT = 0, DEVICE_ROTATED_CLOCKWISE = 1,
        DEVICE_ROTATED_UPSIDE_DOWN = 2, DEVICE_ROTATED_COUNTER_CLOCKWISE = 3 }
    -- The first rotation_map block is the real one (a later one maps nothing).
    local block = assert(src:match("self%.rotation_map = (%b{})"), "stock rotation_map")
    local found = 0
    for name, body in block:gmatch("%[framebuffer%.(DEVICE_ROTATED_[%u_]+)%]%s*=%s*(%b{})") do
        local mode = assert(names[name], name)
        for from, to in body:gmatch("(%a+)%s*=%s*\"(%a+)\"") do rotation_map[mode][from] = to end
        found = found + 1
    end
    assert(found == 4, "four rotations in the stock rotation map")
    assert(rotation_map[1].RPgBack == "RPgFwd" and rotation_map[3].RPgBack == nil, "stock map as expected")
end

-- Settings (G_reader_settings) for the inversion flags.
local flags = {}
G_reader_settings = { isTrue = function(_, k) return flags[k] == true end, readSetting = function(_, k) return flags[k] end }

-- Device: the Libra Colour's input, as stock Kobo + Device:init + Input:handleKeyBoardEv.
local Device = package.loaded.device
local rotation = 0
Device.model = "Kobo_monza"
Device.screen_saver_mode = false -- the world's Device answers a function for unknown fields
Device.screen.getRotationMode = function() return rotation end
Device.input = {}
function Device.input:handleKeyBoardEv(raw)
    local name = ({ [193] = "RPgBack", [194] = "RPgFwd" })[raw.code]
    -- Device:invertButtons / invertButtonsRight swap the event map.
    local inverted = (flags.input_invert_page_turn_keys == true) ~= (flags.input_invert_right_page_turn_keys == true)
    if inverted then name = name == "RPgBack" and "RPgFwd" or "RPgBack" end
    name = rotation_map[rotation][name] or name
    return { handler = raw.handler, args = { { key = name, modifiers = raw.modifiers or {} } } }
end

-- UIManager pieces the patch and the module use.
local normal = {}
function UI:handleInputEvent(event)
    normal[#normal + 1] = event.handler .. ":" .. event.args[1].key
end
function UI:topdown_widgets_iter()
    local stack, i = self._window_stack, #self._window_stack + 1
    return function() i = i - 1; return stack[i] and stack[i].widget end
end
UI._window_stack = {}
package.loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return "/Books/" end }

dofile(hold_patch)
local PageButtons = dofile(fork .. "pagebuttons.lua")
assert(PageButtons.install() == true and PageButtons.install() == false, "installs once")

-- The real player class, its widgets stubbed.
local function class(base)
    local t = {}
    t.__index = t
    setmetatable(t, { __index = base })
    function t:extend(o) local c = class(self); for k, v in pairs(o or {}) do c[k] = v end; return c end
    function t:new(o) o = setmetatable(o or {}, self); if o.init then o:init() end; return o end
    return t
end
local Widget = class()
function Widget:getSize() return { w = 0, h = 0 } end
package.loaded["ui/size"] = { border = { thin = 1 }, padding = { large = 10 }, line = {}, span = {} }
package.loaded["ui/font"] = { getFace = function() return {} end }
package.loaded["ffi/blitbuffer"] = { COLOR_WHITE = 255, COLOR_GRAY = 128, COLOR_BLACK = 0 }
table.insert(package.loaders, function(name)
    if name:match("^ui/") then return function() return class(Widget) end end
end)
local Player = dofile(fork .. "audiobookplayer.lua")

local R = W.runner("page buttons audio")
local book = W.sampleBook()

-- A reader page (for the hold patch's stock jumps) under the narration bar.
local reader = { name = "ReaderUI", document = {} }
function reader:handleEvent(event) self.endpoint = event.name end

local function newSession(settings, at, part, opts)
    opts = opts or {}
    local s = W.session(book, { settings = settings or { media_volume_pct = 50 }, at = at, start = part,
        mode = opts.mode, latency = opts.latency })
    local ms = s.ms
    local shown = {}
    local bar = setmetatable({
        -- What MediaSync calls on its bar: as the world's stand-in.
        isVisible = function() return true end, setPlaying = noop, updateProgress = noop,
        updateTimeDisplay = noop, updateChapterTitle = noop, setReturnHint = noop, hide = noop,
        _fitMiniTime = function(_, text) shown[#shown + 1] = text end,
        _mini_time = {},
        width = 600, height = 800, visible = true, _minimized = true, _tiny = false,
        plugin = s.app, ui_widget = reader, volume_pct = ms:getVolume(), playback_speed = 1.0,
        on_volume = function(pct) ms:setVolume(pct) end,
        on_speed = function(v) ms:setSpeed(v) end,
        on_play_pause = function()
            if ms.state == ms.STATE.PLAYING then ms:pause() elseif ms.state == ms.STATE.PAUSED then ms:resume() end
        end,
    }, { __index = Player })
    s.bar_override = bar
    s.player, s.shown = bar, shown
    s:start()
    s.ms.playlist_files = nil
    assert(ms.playback_bar == bar and ms.state == "playing", "session playing with the real player")
    UI._window_stack = { { widget = reader }, { widget = bar } }
    reader.endpoint = nil
    normal = {}
    return s
end

-- Physical presses with hardware timestamps, as the Kobo delivers them.
local clock_us = 1000000
local function emit(code, handler, time_us, modifiers)
    local raw = { code = code, handler = handler, modifiers = modifiers }
    if time_us then raw.time = { sec = math.floor(time_us / 1000000), usec = time_us % 1000000 } end
    local event = Device.input:handleKeyBoardEv(raw)
    if event then UI:handleInputEvent(event) end
end
local function press(code, duration_us, opts)
    opts = opts or {}
    clock_us = clock_us + 2000000
    emit(code, "onKeyPress", not opts.untimed and clock_us or nil, opts.modifiers)
    if opts.repeats then emit(code, "onKeyRepeat", clock_us + 300000) end
    if opts.between then opts.between() end
    emit(code, "onKeyRelease", not opts.untimed and (clock_us + duration_us) or nil)
end
local SHORT, HOLD = 120000, 600000

local function audibleVolume(s)
    local st = s.engine._sim_stream
    if st and s.engine.is_playing and not s.engine.is_paused then return st.volume end
end
local function expectVolume(s, v, what)
    local waited = 0
    while waited <= 1.5 do
        local heard = audibleVolume(s)
        if heard and math.abs(heard - v) < 0.001 then return end
        s:run(0.05)
        waited = waited + 0.05
    end
    error(("%s: volume %s not heard (now %s)"):format(what, v, tostring(audibleVolume(s))))
end
local function noPageTurn(s, page, what)
    assert(#normal == 0, what .. ": no key reached the reader (" .. table.concat(normal, " ") .. ")")
    assert(reader.endpoint == nil, what .. ": no page jump (" .. tostring(reader.endpoint) .. ")")
    assert(s.gotos == 0 or s.page == page, what .. ": page unchanged")
end

-- Which hardware code is physically on top (left in landscape) per rotation:
-- 193 is the upper button in portrait (stock Kobo map: 193 RPgBack, PgBack on top).
local TOP = { [0] = 193, [1] = 194, [2] = 194, [3] = 193 }
local function other(code) return code == 193 and 194 or 193 end
-- The volume-up button as the reader sees it: the upper one in portrait
-- (upright or flipped), the right one in landscape (the other of the left one).
local UP = { [0] = TOP[0], [1] = other(TOP[1]), [2] = TOP[2], [3] = other(TOP[3]) }

R.case("1. outside a session: stock page turn and page-hold jumps", function()
    local s = newSession()
    s.ms:stop()
    assert(s.ms.state == "stopped")
    press(194, SHORT)
    assert(normal[1] == "onKeyPress:RPgFwd" and normal[2] == "onKeyRelease:RPgFwd", "short press turns a page")
    press(194, HOLD)
    assert(reader.endpoint == "GoToEnd", "hold jumps to the end (page-hold patch)")
    press(193, HOLD)
    assert(reader.endpoint == "GoToBeginning", "hold jumps to the beginning")
    assert(s.player.volume_pct == 50, "volume untouched")
    -- No player in the window stack at all.
    UI._window_stack = { { widget = reader } }
    normal = {}
    press(193, SHORT)
    assert(#normal == 2, "plain reader: stock")
end)

R.case("2. in a session: short press is volume, heard, and turns no page", function()
    local s = newSession()
    s:run(3)
    local page = s.page
    local restarts = #s.streams
    local shows = 0
    if s.player.showVolumeIndicator then
        -- The player's volume indicator shows every change.
        local show = s.player.showVolumeIndicator
        s.player.showVolumeIndicator = function(self, ...) shows = shows + 1; return show(self, ...) end
    end
    press(TOP[0], SHORT)
    assert(s.player.volume_pct == 60, "top: volume up one step (10 %)")
    assert(shows == 1 or s.shown[#s.shown] == "vol 60%", "the player shows the level")
    expectVolume(s, 0.6, "volume up")
    assert(#s.streams == restarts + 1, "one restart for the change")
    press(other(TOP[0]), SHORT)
    press(other(TOP[0]), SHORT, { repeats = true })
    assert(s.player.volume_pct == 40, "bottom: down twice")
    expectVolume(s, 0.4, "volume down")
    noPageTurn(s, page, "volume presses")
    s:run(5)
    s:assertSync("after volume presses")
end)

R.case("3. hold: top plays and pauses, no volume change, no page turn", function()
    local s = newSession()
    s:run(4)
    local page = s.page
    press(TOP[0], HOLD, { repeats = true })
    assert(s.ms.state == "paused", "hold top pauses")
    assert(s.player.volume_pct == 50, "a hold is not also a volume press")
    local mark = s:heard()
    s:run(2)
    assert(s:heard() == mark, "nothing plays while paused")
    -- Paused still counts as a session: volume works and is used on resume.
    press(TOP[0], SHORT)
    s:run(1) -- the player's 0.6 s apply delay
    assert(s.player.volume_pct == 60 and s.ms:getVolume() == 60, "volume while paused")
    assert(s:heard() == mark, "a volume change does not start playback")
    press(TOP[0], HOLD)
    assert(s.ms.state == "playing", "hold top resumes")
    expectVolume(s, 0.6, "volume set while paused, heard after resume")
    noPageTurn(s, page, "play/pause holds")
    s:run(5)
    s:assertSync("after play/pause holds")
end)

R.case("4. hold bottom: next quick speed, as a tap on the speed button, wrapping", function()
    local s = newSession()
    s:run(2)
    local page = s.page
    assert(s.player:_hasNarrationSpeed(), "narration bar has the speed button")
    press(other(TOP[0]), HOLD)
    assert(s.player.playback_speed == 1.1 and s.player._pending_speed == 1.1, "label at once, 1.1×")
    s:expectSpeed(1.1, 1.5, "1.1× applied")
    s.player:updateSpeed(2)
    s.ms:setSpeed(2)
    s:expectSpeed(2, 1.5, "at 2×")
    press(other(TOP[0]), HOLD)
    assert(s.player.playback_speed == 0.8, "past the fastest wraps to the slowest")
    s:expectSpeed(0.8, 1.5, "0.8× applied")
    assert(s.player.volume_pct == 50, "no volume change")
    noPageTurn(s, page, "speed holds")
    s:run(5)
    s:assertSync("after speed holds")
end)

R.case("5. the hold threshold matches the page-hold patch", function()
    local s = newSession()
    press(TOP[0], PageButtons.HOLD_US - 1)
    assert(s.player.volume_pct == 60 and s.ms.state == "playing", "549.999 ms is a press")
    press(TOP[0], PageButtons.HOLD_US)
    assert(s.player.volume_pct == 60 and s.ms.state == "paused", "550 ms is a hold")
end)

R.case("6. volume up in every rotation (upper in portrait, right in landscape), any inversion", function()
    local s = newSession({ media_volume_pct = 50 })
    s.ms:pause()
    assert(UP[0] == 193 and UP[1] == 193 and UP[2] == 194 and UP[3] == 194, "volume-up codes per rotation")
    for _, inversion in ipairs({ "none", "input_invert_page_turn_keys", "input_invert_right_page_turn_keys" }) do
        flags = {}
        if inversion ~= "none" then flags[inversion] = true end
        for mode = 0, 3 do
            rotation = mode
            local before = s.player.volume_pct
            press(UP[mode], SHORT)
            assert(s.player.volume_pct == before + 10,
                ("%s, rotation %d: button %d (%s) is volume up"):format(inversion, mode, UP[mode],
                    mode % 2 == 0 and "upper" or "right"))
            press(other(UP[mode]), SHORT)
            assert(s.player.volume_pct == before,
                ("%s, rotation %d: the other button is volume down"):format(inversion, mode))
            -- The volume-up button's hold is play/pause in every rotation.
            press(UP[mode], HOLD)
            assert(s.ms.state == "playing", ("%s, rotation %d: hold on volume up plays"):format(inversion, mode))
            press(UP[mode], HOLD)
            assert(s.ms.state == "paused", ("%s, rotation %d: and pauses"):format(inversion, mode))
        end
    end
    flags, rotation = {}, 1
    assert(PageButtons.isVolumeUp("RPgFwd") and not PageButtons.isVolumeUp("RPgBack"),
        "landscape, uninverted: Fwd (on the right) raises the volume")
    rotation = 0
    -- Both inversions at once cancel out, as Device:init applies them.
    flags = { input_invert_page_turn_keys = true, input_invert_right_page_turn_keys = true }
    rotation = 0
    press(193, SHORT)
    assert(s.player.volume_pct == 60, "double inversion: 193 is top again")
    flags, rotation = {}, 0
    assert(PageButtons.isTop("RPgBack") and not PageButtons.isTop("RPgFwd") and PageButtons.isTop("LPgBack"))
    flags = { input_invert_left_page_turn_keys = true }
    assert(not PageButtons.isTop("LPgBack") and PageButtons.isTop("RPgBack"), "left-side inversion: left keys only")
    flags = {}
    assert(#normal == 0, "nothing reached the reader")
end)

R.case("7. a release after a rotation still pairs with its press", function()
    local s = newSession()
    press(TOP[0], SHORT, { between = function() rotation = 1 end })
    rotation = 0
    assert(s.player.volume_pct == 60 and #normal == 0, "volume up, no stray key")
    assert(next(PageButtons._pending) == nil, "nothing left waiting")
end)

R.case("8. setting off: the buttons behave exactly as without the feature", function()
    local s = newSession({ media_volume_pct = 50, page_buttons_audio = false })
    press(194, SHORT)
    assert(normal[1] == "onKeyPress:RPgFwd" and normal[2] == "onKeyRelease:RPgFwd", "page turn")
    press(194, HOLD)
    assert(reader.endpoint == "GoToEnd", "page-hold jump")
    assert(s.player.volume_pct == 50 and s.ms.state == "playing", "no audio action")
    -- Turned back on (the panel and the plugin menu write the same key).
    s.settings.page_buttons_audio = true
    normal = {}
    press(194, SHORT)
    assert(s.player.volume_pct == 40 and #normal == 0, "on again")
end)

R.case("9. a dialog, the screensaver or text-to-speech in front: stock", function()
    local s = newSession()
    local dialog = { name = "dialog" }
    UI._window_stack = { { widget = reader }, { widget = s.player }, { widget = dialog } }
    press(193, SHORT)
    assert(#normal == 2 and s.player.volume_pct == 50, "dialog in front keeps the keys")
    -- A toast or the player's own sync box does not count.
    normal = {}
    s.player._sync_overlay = { name = "sync" }
    UI._window_stack = { { widget = reader }, { widget = s.player }, { widget = s.player._sync_overlay },
        { widget = { toast = true } } }
    press(193, SHORT)
    assert(#normal == 0 and s.player.volume_pct == 60, "toast and sync box: still the player")
    UI._window_stack = { { widget = reader }, { widget = s.player } }
    Device.screen_saver_mode = true
    press(193, SHORT)
    Device.screen_saver_mode = false
    assert(#normal == 2 and s.player.volume_pct == 60, "screensaver: stock")
    -- The text-to-speech bar (same widget class, tts_mode) is not driven.
    normal = {}
    local tts = setmetatable({ tts_mode = true, visible = true, plugin = s.app, on_volume = noop }, { __index = Player })
    UI._window_stack = { { widget = reader }, { widget = tts } }
    press(193, SHORT)
    assert(#normal == 2, "text-to-speech: stock")
    -- Keys with a modifier stay stock.
    UI._window_stack = { { widget = reader }, { widget = s.player } }
    normal = {}
    press(193, SHORT, { modifiers = { Shift = true } })
    assert(normal[1] == "onKeyPress:RPgBack" and s.player.volume_pct == 60, "modifier: stock")
end)

R.case("10. the session ends while a button is down: nothing happens", function()
    local s = newSession()
    press(TOP[0], HOLD, { between = function() s.ms:stop() end })
    assert(s.ms.state == "stopped" and s.player.volume_pct == 50, "no action after the stop")
    assert(#normal == 0 and reader.endpoint == nil, "the claimed press does not turn a page")
end)

R.case("11. a press from before the session completes as a page key", function()
    local s = newSession()
    s.ms:pause()
    local state = s.ms.state
    s.ms.state = "stopped"
    clock_us = clock_us + 2000000
    emit(194, "onKeyPress", clock_us)
    s.ms.state = state
    emit(194, "onKeyRelease", clock_us + SHORT)
    assert(normal[1] == "onKeyPress:RPgFwd" and normal[2] == "onKeyRelease:RPgFwd", "page turn")
    assert(s.player.volume_pct == 50)
end)

R.case("12. without the page-hold patch's timestamps: the dispatch time decides", function()
    local s = newSession()
    local now_us = 0
    local saved = package.loaded["ui/time"]
    package.loaded["ui/time"] = { now = function() return now_us end, to_us = function(t) return t end }
    local ok, err = pcall(function()
        emit(193, "onKeyPress"); now_us = now_us + SHORT; emit(193, "onKeyRelease")
        assert(s.player.volume_pct == 60, "short by the clock: volume")
        emit(193, "onKeyPress"); now_us = now_us + HOLD; emit(193, "onKeyRelease")
        assert(s.ms.state == "paused", "long by the clock: play/pause")
    end)
    package.loaded["ui/time"] = saved
    assert(ok, err)
end)

R.case("13. 10 even volume steps; volume up works from silent, below the top and at the top", function()
    assert(PageButtons.nextVolume(95, true) == 100 and PageButtons.nextVolume(95, false) == 90
        and PageButtons.nextVolume(5, true) == 10 and PageButtons.nextVolume(5, false) == 0
        and PageButtons.nextVolume(100, true) == 100 and PageButtons.nextVolume(0, false) == 0
        and PageButtons.nextVolume(40, true) == 50 and PageButtons.nextVolume(40, false) == 30, "the 10 % grid")
    local s = newSession({ media_volume_pct = 0 })
    s:run(1)
    local calls = 0
    local apply = s.player._applyVolume
    s.player._applyVolume = function(self, d) calls = calls + 1; return apply(self, d) end
    local levels = {}
    for i = 1, 10 do press(UP[0], SHORT); levels[i] = s.player.volume_pct end
    assert(table.concat(levels, ",") == "10,20,30,40,50,60,70,80,90,100", "up from silent: " .. table.concat(levels, ","))
    expectVolume(s, 1.0, "full after ten steps up")
    local restarts = #s.streams
    press(UP[0], SHORT)
    assert(s.player.volume_pct == 100 and calls == 11, "at the top the press still reaches the player's volume path")
    s:run(1)
    assert(#s.streams == restarts, "at the top: no restart")
    levels = {}
    for i = 1, 10 do press(other(UP[0]), SHORT); levels[i] = s.player.volume_pct end
    assert(table.concat(levels, ",") == "90,80,70,60,50,40,30,20,10,0", "down to silent: " .. table.concat(levels, ","))
    s:run(1)
    press(UP[0], SHORT)
    assert(s.player.volume_pct == 10, "up from silent")
    expectVolume(s, 0.1, "volume up heard from silent")
    -- Just below the top: the device's own case before the top press looked dead.
    s = newSession({ media_volume_pct = 90 })
    s:run(1)
    press(UP[0], SHORT)
    assert(s.player.volume_pct == 100, "90 → 100")
    expectVolume(s, 1.0, "volume up heard below the top")
    -- A level saved off the grid joins it in the pressed direction.
    s = newSession({ media_volume_pct = 95 })
    press(other(UP[0]), SHORT)
    assert(s.player.volume_pct == 90, "95 down → 90")
    s = newSession({ media_volume_pct = 5 })
    press(UP[0], SHORT)
    assert(s.player.volume_pct == 10, "5 up → 10")
    expectVolume(s, 0.1, "grid level heard")
end)

-- Saved by the older Sentence steps switch: press Sentence, hold Volume.
local function sentenceSession(volume, at, part, opts)
    return newSession({ media_volume_pct = volume or 50, page_buttons_sentences = true }, at, part, opts)
end
local function heardCue(s)
    local pos, cue = s:heard()
    return cue.fragment_id, pos, s.truth.file
end
local function startOf(id) return book.cue_by_id[id].start_time end
-- After a step: the audio restarts at the new sentence's start and it is heard.
local function expectHeard(s, id, what)
    local waited, got = 0, nil
    while waited <= 1.5 do
        s:run(0.05)
        waited = waited + 0.05
        got = heardCue(s)
        if got == id then break end
    end
    assert(got == id, ("%s: hearing %s, expected %s"):format(what, got, id))
    local st = s.streams[#s.streams]
    assert(math.abs(st.start - startOf(id)) < 0.05,
        ("%s: the audio restarted at %.2f, not at %s's start %.2f"):format(what, st.start, id, startOf(id)))
end
-- Check sync only from here (a step back replays on purpose).
local function syncFromHere(s)
    s.mark_from, s.paint_from = #s.streams, W.now()
    s.max = { drift = 0, wrong = 0, blank = 0, page = 0 }
end

R.case("14. sentence mode: a press steps to the next or previous sentence, no volume, no page key", function()
    local s = sentenceSession(50, startOf("a2") + 1.0)
    s:run(0.5)
    assert(heardCue(s) == "a2", "in a2")
    -- Portrait, uninverted: 194 is page forward (bottom), 193 page back (top).
    press(194, SHORT)
    expectHeard(s, "a3", "next")
    press(194, SHORT)
    expectHeard(s, "a4", "next again")
    press(193, SHORT)
    expectHeard(s, "a3", "previous")
    -- Two quick presses step two sentences (the second reads the seek target).
    press(193, SHORT)
    press(193, SHORT)
    expectHeard(s, "a1", "two quick presses back")
    press(193, SHORT)
    expectHeard(s, "a1", "before the first sentence: the first one again")
    assert(s.player.volume_pct == 50, "a press changes no volume")
    noPageTurn(s, s.page, "sentence presses")
    syncFromHere(s)
    s:run(5)
    s:assertSync("after sentence steps")
end)

R.case("15. sentence mode follows the page direction in every rotation and inversion", function()
    local s = sentenceSession(50, startOf("a5") + 0.5)
    s:run(0.3)
    for _, inversion in ipairs({ "none", "input_invert_page_turn_keys" }) do
        flags = {}
        if inversion ~= "none" then flags[inversion] = true end
        for mode = 0, 3 do
            rotation = mode
            -- The code KOReader names page forward here.
            local fwd = Device.input:handleKeyBoardEv({ code = 194, handler = "onKeyPress" }).args[1].key
            fwd = fwd:find("Fwd", 1, true) and 194 or 193
            local before = heardCue(s)
            local streams = #s.streams
            press(fwd, SHORT)
            s:run(1)
            assert(#s.streams == streams + 1, ("%s, rotation %d: one restart"):format(inversion, mode))
            local after = heardCue(s)
            assert(book.cue_by_id[after].order == book.cue_by_id[before].order + 1,
                ("%s, rotation %d: page forward steps on (%s → %s)"):format(inversion, mode, before, after))
            press(other(fwd), SHORT)
            s:run(1)
            assert(heardCue(s) == before, ("%s, rotation %d: page back steps back"):format(inversion, mode))
        end
    end
    flags, rotation = {}, 0
    assert(s.player.volume_pct == 50 and #normal == 0, "no volume, no page key")
end)

R.case("16. sentence mode: a hold steps the volume at the threshold and repeats while held", function()
    local s = sentenceSession(50)
    s:run(3)
    local cue = heardCue(s)
    local restarts = #s.streams
    clock_us = clock_us + 2000000
    emit(UP[0], "onKeyPress", clock_us)
    s:run(0.5)
    assert(s.player.volume_pct == 50, "nothing before the hold threshold")
    s:run(0.1)
    assert(s.player.volume_pct == 60, "first step at the threshold, while held")
    emit(UP[0], "onKeyRepeat", clock_us + 700000)
    s:run(0.4)
    assert(s.player.volume_pct == 70, "repeats while held")
    s:run(0.4)
    assert(s.player.volume_pct == 80, "and again")
    emit(UP[0], "onKeyRelease", clock_us + 1450000)
    s:run(1.2)
    assert(s.player.volume_pct == 80, "the release stops it and adds nothing")
    expectVolume(s, 0.8, "held volume heard")
    assert(#s.streams == restarts + 1, ("one audio restart for the whole hold, got %d"):format(#s.streams - restarts))
    local now = heardCue(s)
    assert(book.cue_by_id[now].order >= book.cue_by_id[cue].order, "a hold steps no sentence")
    noPageTurn(s, s.page, "volume hold")
    -- Down to silent: the repeat stops at the limit (one press shows it there).
    s = sentenceSession(20)
    local calls = 0
    local apply = s.player._applyVolume
    s.player._applyVolume = function(self, d) calls = calls + 1; return apply(self, d) end
    clock_us = clock_us + 2000000
    emit(other(UP[0]), "onKeyPress", clock_us)
    s:run(3)
    assert(s.player.volume_pct == 0 and calls == 3, ("hold down: 10, 0, then one press at the limit (calls %d)"):format(calls))
    emit(other(UP[0]), "onKeyRelease", clock_us + 3000000)
    s:run(1)
    assert(calls == 3 and next(PageButtons._pending) == nil, "nothing more after the release")
    s:run(1)
    s:assertSync("after volume holds")
end)

R.case("17. sentence mode: the release timestamps decide, whatever the timer did", function()
    -- A short press whose release reached the reader late: the timer already
    -- stepped the volume; it goes back and the press steps a sentence.
    local s = sentenceSession(50, startOf("a4") + 0.1)
    s:run(0.3)
    clock_us = clock_us + 2000000
    emit(194, "onKeyPress", clock_us)
    s:run(0.6)
    assert(s.player.volume_pct == 40, "the timer stepped (194 lowers the volume in portrait)")
    emit(194, "onKeyRelease", clock_us + SHORT)
    assert(s.player.volume_pct == 50, "a short press puts the volume back")
    expectHeard(s, "a5", "and steps to the next sentence")
    s:run(1)
    expectVolume(s, 0.5, "the volume heard is the one from before")
    -- A hold whose timer never ran (input lagged the other way): one step on release.
    press(UP[0], HOLD)
    assert(s.player.volume_pct == 60, "a hold released before the timer ran: one step")
    s:run(1)
    assert(s.player.volume_pct == 60, "and no late step after it")
end)

R.case("18. sentence mode across the book's audio parts, at its ends, and while paused", function()
    -- The last sentence of the first part: next is the first of the second part.
    local last = book.by_path["/b/one.mp4"].timing
    last = last[#last]
    local s = sentenceSession(50, last.start_time + 0.5)
    s.ms.playlist_files = s.playlist -- the book's parts, as the plugin starts them
    s:run(0.3)
    press(194, SHORT)
    s:run(1)
    local id, _, file = heardCue(s)
    assert(file == "/b/two.mp4" and id == book.by_path["/b/two.mp4"].timing[1].fragment_id,
        ("next crosses into the second part, got %s in %s"):format(id, tostring(file)))
    press(193, SHORT)
    s:run(1)
    id, _, file = heardCue(s)
    assert(file == "/b/one.mp4" and id == last.fragment_id, "previous crosses back, got " .. id)
    -- Paused: the mark moves, nothing plays, Play starts at the new sentence.
    s = sentenceSession(50, startOf("a2") + 0.5)
    s:run(0.5)
    s.ms:pause()
    s:run(0.3)
    local mark = s:heard()
    press(194, SHORT)
    s:run(1)
    assert(s.ms.state == "paused" and s:heard() == mark, "still paused, nothing heard")
    assert(s.ms._current_sentence_idx == book.cue_by_id.a3.idx, "the mark is on the next sentence")
    s.ms:resume()
    expectHeard(s, "a3", "Play after a paused step")
    -- The last sentence of the book: next does nothing.
    local final = book.by_path["/b/two.mp4"].timing
    final = final[#final]
    s = sentenceSession(50, final.start_time + 0.2, 2)
    s.ms.playlist_files = { s.playlist[1], s.playlist[2] } -- this book's parts only
    s:run(0.3)
    local streams = #s.streams
    press(194, SHORT)
    s:run(0.5)
    id, _, file = heardCue(s)
    assert(id == final.fragment_id and file == "/b/two.mp4" and #s.streams == streams, "book end: nothing happens")
    noPageTurn(s, s.page, "book end")
end)

R.case("19. sentence mode with e-ink cue grouping: one step per highlighted group", function()
    local s = sentenceSession(50, startOf("a1") + 0.5)
    -- a2 and a3 painted as one group, every other entry alone.
    local groups = {}
    for i = 1, #s.ms.timing_data do groups[i] = i <= 2 and i or (i == 3 and 2 or i - 1) end
    s.ms._entry_cue_group = groups
    s:run(0.3)
    press(194, SHORT)
    expectHeard(s, "a2", "next: the group's first sentence")
    press(194, SHORT)
    expectHeard(s, "a4", "next: past the whole group")
    press(193, SHORT)
    expectHeard(s, "a2", "previous: the group's first sentence")
    s:runTo(startOf("a3") + 0.5)
    press(193, SHORT)
    expectHeard(s, "a1", "previous from inside the group's second sentence: the group before")
    s.ms._entry_cue_group = nil
end)

R.case("20. sentence mode without sentence timing: Back and Skip as on the corner player", function()
    local s = sentenceSession(50)
    s:run(1)
    local skips = {}
    s.player.on_skip_forward = function(sec) skips[#skips + 1] = "forward " .. tostring(sec) end
    s.player.on_skip_back = function(sec) skips[#skips + 1] = "back " .. tostring(sec) end
    s.ms.overlay_mode = false
    s.settings.corner_skip_back = 30
    press(194, SHORT)
    press(193, SHORT)
    assert(table.concat(skips, ",") == "forward 15,back 30", "skips with the corner seconds: " .. table.concat(skips, ","))
    s.ms.overlay_mode = true
end)

R.case("21. sentence mode needs the main switch; the volume mode is unchanged by it", function()
    local s = newSession({ media_volume_pct = 50, page_buttons_audio = false, page_buttons_sentences = true })
    press(194, SHORT)
    assert(normal[1] == "onKeyPress:RPgFwd" and normal[2] == "onKeyRelease:RPgFwd", "switch off: page turn")
    press(194, HOLD)
    assert(reader.endpoint == "GoToEnd", "switch off: page-hold jump")
    assert(s.player.volume_pct == 50, "no audio action")
    s.settings.page_buttons_audio = true
    s.settings.page_buttons_sentences = false
    normal = {}
    local cue = heardCue(s)
    press(194, SHORT)
    assert(s.player.volume_pct == 40 and heardCue(s) == cue, "sentence mode off: a press is volume again")
end)

R.case("22. sentence mode: paused steps with playback latency, an exact put-back, and groups across parts", function()
    -- A backend with audio in flight (2.7 s): paused, the held position is
    -- already the audible one, so the steps count from the mark.
    local s = sentenceSession(50, startOf("a3") - 0.5, nil, { mode = "wall", latency = 2.7 })
    local waited = 0
    while heardCue(s) ~= "a3" and waited < 10 do s:run(0.05); waited = waited + 0.05 end
    s:run(0.3)
    assert(heardCue(s) == "a3", "hearing a3 before the pause")
    s.ms:pause()
    s:run(0.3)
    assert(s.ms.state == "paused" and s.engine.position_latency_s == 2.7, "paused with latency")
    press(194, SHORT)
    s:run(1)
    assert(s.ms._current_sentence_idx == book.cue_by_id.a4.idx,
        "paused next: the mark moves on to a4, got " .. tostring(s.ms._current_sentence_idx))
    press(194, SHORT)
    s:run(1)
    assert(s.ms._current_sentence_idx == book.cue_by_id.a5.idx, "paused next again: a5")
    press(193, SHORT)
    s:run(1)
    assert(s.ms._current_sentence_idx == book.cue_by_id.a4.idx, "paused previous: back to a4, not two back")
    assert(s.ms.state == "paused", "still paused")

    -- A level saved off the grid comes back exactly after a late timer.
    s = sentenceSession(25, startOf("a4") + 0.1)
    s:run(0.3)
    expectVolume(s, 0.25, "off-grid level heard")
    clock_us = clock_us + 2000000
    emit(UP[0], "onKeyPress", clock_us)
    s:run(0.6)
    assert(s.player.volume_pct == 30, "the timer stepped onto the grid")
    emit(UP[0], "onKeyRelease", clock_us + SHORT)
    assert(s.player.volume_pct == 25, "a short press puts back 25, got " .. tostring(s.player.volume_pct))
    -- The volume-up button is the page-back one in portrait.
    expectHeard(s, "a3", "and steps to the previous sentence")
    s:run(1)
    assert(s.player.volume_pct == 25 and s.settings.media_volume_pct == 25, "25 kept and saved")
    expectVolume(s, 0.25, "25 heard")

    -- Previous into the part before, with e-ink cue grouping: the start of
    -- that part's last highlighted group, as MediaSync groups it on load.
    local Utils = dofile(fork .. "utils.lua")
    local two = book.by_path["/b/two.mp4"].timing
    s = sentenceSession(50, two[1].start_time + 0.5, 2)
    s.ms.playlist_files = s.playlist
    s.settings.highlight_group_cues = true
    s.ms.CUE_GROUP_MIN_S = 4 -- this book's cues are long: group them in pairs
    s:run(0.3)
    local one = book.by_path["/b/one.mp4"].timing
    local groups = Utils.buildCueGroups(one, 4)
    local last = groups[#groups]
    assert(last.last > last.first, "the first part ends in a group of several cues")
    press(193, SHORT)
    s:run(1)
    local id, _, file = heardCue(s)
    assert(file == "/b/one.mp4" and id == one[last.first].fragment_id,
        ("previous lands on the last group's first cue %s, got %s in %s"):format(one[last.first].fragment_id, id, tostring(file)))
    -- And the next step back is the group before it.
    press(193, SHORT)
    s:run(1)
    local before = groups[#groups - 1]
    assert(heardCue(s) == one[before.first].fragment_id, "then the group before, got " .. heardCue(s))
end)

R.case("23. the selects: defaults, a stale or unknown id, the older switch, and saving one", function()
    local store = { settings = {} }
    function store:getSetting(k, d) if self.settings[k] == nil then return d end return self.settings[k] end
    function store:setSetting(k, v) self.settings[k] = v end
    local press_select, hold_select = PageButtons.selects.press, PageButtons.selects.hold
    assert(press_select.choices[1].id == "volume" and hold_select.choices[1].id == "play_speed",
        "the first choice is the original behavior")
    assert(PageButtons.choice(store, "press").id == "volume" and PageButtons.choice(store, "hold").id == "play_speed",
        "nothing saved: the defaults")
    for _, select in pairs(PageButtons.selects) do
        for _, choice in ipairs(select.choices) do
            assert(type(choice.text) == "string" and type(choice.caption) == "string" and type(choice.run) == "function",
                "every choice has a name, a caption and an action: " .. choice.id)
        end
    end
    store.settings.page_buttons_press = "gone"
    assert(PageButtons.choice(store, "press").id == "volume", "an id that no longer exists reads as the default")
    -- The older switch on: press Sentence, hold Volume, until a select is saved.
    store.settings = { page_buttons_sentences = true }
    assert(PageButtons.choice(store, "press").id == "sentence" and PageButtons.choice(store, "hold").id == "volume",
        "the older switch keeps its meaning")
    store.settings.page_buttons_sentences = false
    assert(PageButtons.choice(store, "press").id == "volume" and PageButtons.choice(store, "hold").id == "play_speed",
        "the older switch off: the defaults")
    store.settings.page_buttons_sentences = true
    assert(PageButtons.setChoice(store, "hold", "play_speed") == true, "saving a choice")
    assert(store.settings.page_buttons_press == "sentence" and store.settings.page_buttons_hold == "play_speed"
        and store.settings.page_buttons_sentences == nil,
        "saving one select keeps the other's choice and drops the older switch")
    assert(PageButtons.choice(store, "press").id == "sentence", "still Sentence after the switch is gone")
    -- A saved select wins over the older switch.
    store.settings = { page_buttons_sentences = true, page_buttons_press = "volume" }
    assert(PageButtons.choice(store, "press").id == "volume" and PageButtons.choice(store, "hold").id == "volume",
        "a saved select wins; the unsaved one still follows the switch")
    assert(PageButtons.setChoice(store, "press", "nope") == false and PageButtons.setChoice(store, "nope", "volume") == false
        and store.settings.page_buttons_sentences == true, "an unknown select or choice saves nothing")
end)

R.case("24. every choice pair: press Sentence with the original holds, press Volume with the volume hold", function()
    -- Press Sentence, hold Play/pause, speed.
    local s = newSession({ media_volume_pct = 50, page_buttons_press = "sentence", page_buttons_hold = "play_speed" },
        startOf("a2") + 1.0)
    s:run(0.5)
    assert(heardCue(s) == "a2", "in a2")
    clock_us = clock_us + 2000000
    emit(194, "onKeyPress", clock_us)
    s:run(0.8)
    assert(s.player.volume_pct == 50, "no repeating volume while held: this hold is not Volume")
    emit(194, "onKeyRelease", clock_us + SHORT)
    expectHeard(s, "a3", "a press steps a sentence")
    press(UP[0], HOLD)
    assert(s.ms.state == "paused" and s.player.volume_pct == 50, "a hold on the volume-up button pauses")
    press(UP[0], HOLD)
    assert(s.ms.state == "playing", "and plays")
    press(other(UP[0]), HOLD)
    assert(s.player.playback_speed == 1.1, "a hold on the other button: next quick speed")
    noPageTurn(s, s.page, "sentence press with play/pause holds")

    -- Press Volume, hold Volume.
    s = newSession({ media_volume_pct = 50, page_buttons_press = "volume", page_buttons_hold = "volume" })
    s:run(2)
    local cue = heardCue(s)
    press(UP[0], SHORT)
    assert(s.player.volume_pct == 60, "a press is one volume step")
    clock_us = clock_us + 2000000
    emit(UP[0], "onKeyPress", clock_us)
    s:run(0.6)
    assert(s.player.volume_pct == 70, "a hold steps at the threshold")
    s:run(0.4)
    assert(s.player.volume_pct == 80, "and repeats while held")
    emit(UP[0], "onKeyRelease", clock_us + 1100000)
    s:run(1)
    assert(s.player.volume_pct == 80 and s.ms.state == "playing", "the release adds nothing and does not pause")
    -- A short press the timer reached late: the hold's step goes back, then the press's own step.
    clock_us = clock_us + 2000000
    emit(other(UP[0]), "onKeyPress", clock_us)
    s:run(0.6)
    assert(s.player.volume_pct == 70, "the late timer stepped down")
    emit(other(UP[0]), "onKeyRelease", clock_us + SHORT)
    assert(s.player.volume_pct == 70, "put back to 80, then one press step down: 70, got " .. s.player.volume_pct)
    local now = heardCue(s)
    assert(book.cue_by_id[now].order >= book.cue_by_id[cue].order, "no sentence step")
    noPageTurn(s, s.page, "volume press with the volume hold")

    -- A select changed while narration runs applies to the next press.
    s.settings.page_buttons_press = "sentence"
    press(194, SHORT)
    assert(s.player.volume_pct == 70, "now a press is a sentence step, not volume")
end)

R.finish()
