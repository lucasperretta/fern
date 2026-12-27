-- run-host:
-- covers: patches/2-physical-page-hold.lua forks/audiobook.koplugin/audiobookplayer.lua
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/miniicon.lua forks/audiobook.koplugin/pagebuttons.lua
-- covers: forks/audiobook.koplugin/speedprefs.lua forks/audiobook.koplugin/utils.lua
-- covers: forks/audiobook.koplugin/volumeindicator.lua forks/audiobook.koplugin/tests/support/speed-world.lua
-- covers: forks/audiobook.koplugin/ferntimer.lua
-- tier: everyday
-- Page buttons control audio (pagebuttons.lua on top of the page-hold patch): what a press and a hold do
-- while narration plays, and when the page buttons keep turning pages. Cases 1 to 29 have Act on button down
-- off, the later ones have it on, the default: a press acts as the button goes down, a hold does nothing. The player, MediaSync and MediaEngine
-- are the real ones, on the virtual clock of the plugin's read-along world. A case stops at its first failed check.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
-- The world replaces LuaJIT's ffi, so everything from the library is taken before it loads.
local fork, stock = T.plugin() .. "/", T.stock()
local W = dofile(fork .. "tests/support/speed-world.lua")(T)
local UI, assert, case = W.UI, W.check, W.case
local function noop() end

-- KOReader's rotation map for the page buttons, from the stock frontend/device/input.lua.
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
local plugin_settings -- the session's, which the page-hold patch reads from the saved settings
G_reader_settings = { isTrue = function(_, k) return flags[k] == true end, readSetting = function(_, k)
    if k == "audiobook_settings" then return plugin_settings end
    return flags[k]
end, hasNot = function(_, k) return flags[k] == nil end, makeTrue = function(_, k) flags[k] = true end }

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
    if self._on_stock then self._on_stock(event) end
end
function UI:topdown_widgets_iter()
    local stack, i = self._window_stack, #self._window_stack + 1
    return function() i = i - 1; return stack[i] and stack[i].widget end
end
UI._window_stack = {}
package.loaded["apps/filemanager/filemanagerutil"] = { getHomeFolder = function() return "/Books/" end }

T.patch("2-physical-page-hold")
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
table.insert(package.loaders, 2, function(name) -- before the stock tree
    if name:match("^ui/") then return function() return class(Widget) end end
end)
local Player = dofile(fork .. "audiobookplayer.lua")

local book = W.sampleBook()

-- A reader page (for the hold patch's stock jumps) under the narration bar.
local reader = { name = "ReaderUI", document = {} }
function reader:handleEvent(event) self.endpoint = event.name end

local function newSession(settings, at, part, opts)
    opts = opts or {}
    settings = settings or { media_volume_pct = 50 }
    if not opts.on_down then settings.page_buttons_on_down = false end
    if not opts.defaults then
        -- The earlier defaults, saved.
        if settings.page_buttons_press == nil then settings.page_buttons_press = "volume" end
        if settings.page_buttons_hold == nil then settings.page_buttons_hold = "play_speed" end
    end
    local s = W.session(book, { settings = settings, at = at, start = part,
        mode = opts.mode, latency = opts.latency })
    plugin_settings = s.settings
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
        volume_live = function() return ms:isVolumeLive() end,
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
-- `page`: where the reader was before the press, for a press that leaves the narration where it is.
local function noPageTurn(s, what, page)
    assert(#normal == 0, what .. ": no key reached the reader (" .. table.concat(normal, " ") .. ")")
    assert(reader.endpoint == nil, what .. ": no page jump (" .. tostring(reader.endpoint) .. ")")
    if page then assert(s.page == page, what .. ": page unchanged") end
end

-- Which hardware code is physically on top (left in landscape) per rotation:
-- 193 is the upper button in portrait (stock Kobo map: 193 RPgBack, PgBack on top).
local TOP = { [0] = 193, [1] = 194, [2] = 194, [3] = 193 }
local function other(code) return code == 193 and 194 or 193 end
-- The volume-up button as the reader sees it: the upper one in portrait
-- (upright or flipped), the right one in landscape (the other of the left one).
local UP = { [0] = TOP[0], [1] = other(TOP[1]), [2] = TOP[2], [3] = other(TOP[3]) }

case("1. outside a session: stock page turn and page-hold jumps", function()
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

case("2. in a session: short press is volume, heard, and turns no page", function()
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
    noPageTurn(s, "volume presses", page)
    s:run(5)
    s:assertSync("after volume presses")
end)

case("3. hold: top plays and pauses, no volume change, no page turn", function()
    local s = newSession()
    s:run(4)
    local page = s.page
    press(TOP[0], HOLD, { repeats = true })
    assert(s.ms.state == "paused", "hold top pauses")
    assert(s.player.volume_pct == 50, "a hold is not also a volume press")
    local mark = s:heard()
    s:run(2)
    assert(s:heard() == mark, "nothing plays while paused")
    press(TOP[0], SHORT)
    assert(normal[1] == "onKeyPress:RPgBack" and normal[2] == "onKeyRelease:RPgBack",
        "a short press while paused uses reader navigation")
    assert(s.player.volume_pct == 50 and s:heard() == mark, "the press leaves narration paused at the mark")
    normal = {}
    press(TOP[0], HOLD)
    assert(s.ms.state == "playing", "hold top resumes")
    expectVolume(s, 0.5, "same volume after resume")
    noPageTurn(s, "play/pause holds", page)
    s:run(5)
    s:assertSync("after play/pause holds")
end)

case("4. hold bottom: next quick speed, as a tap on the speed button, wrapping", function()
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
    noPageTurn(s, "speed holds", page)
    s:run(5)
    s:assertSync("after speed holds")
end)

case("5. the hold threshold matches the page-hold patch", function()
    local s = newSession()
    press(TOP[0], PageButtons.HOLD_US - 1)
    assert(s.player.volume_pct == 60 and s.ms.state == "playing", "549.999 ms is a press")
    press(TOP[0], PageButtons.HOLD_US)
    assert(s.player.volume_pct == 60 and s.ms.state == "paused", "550 ms is a hold")
end)

case("6. volume up in every rotation (upper in portrait, right in landscape), any inversion", function()
    local s = newSession({ media_volume_pct = 50 })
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
            assert(s.ms.state == "paused", ("%s, rotation %d: hold on volume up pauses"):format(inversion, mode))
            press(UP[mode], HOLD)
            assert(s.ms.state == "playing", ("%s, rotation %d: and resumes"):format(inversion, mode))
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

case("7. a release after a rotation still pairs with its press", function()
    local s = newSession()
    press(TOP[0], SHORT, { between = function() rotation = 1 end })
    rotation = 0
    assert(s.player.volume_pct == 60 and #normal == 0, "volume up, no stray key")
    assert(next(PageButtons._pending) == nil, "nothing left waiting")
end)

case("8. setting off: the buttons behave exactly as without the feature", function()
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

case("9. a dialog, the Sleep screen or text-to-speech in front: stock", function()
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
    assert(#normal == 2 and s.player.volume_pct == 60, "Sleep screen: stock")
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

case("10. the session ends while a button is down: nothing happens", function()
    local s = newSession()
    press(TOP[0], HOLD, { between = function() s.ms:stop() end })
    assert(s.ms.state == "stopped" and s.player.volume_pct == 50, "no action after the stop")
    assert(#normal == 0 and reader.endpoint == nil, "the claimed press does not turn a page")
end)

case("11. a press from before the session completes as a page key", function()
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

case("12. without the page-hold patch's timestamps: the dispatch time decides", function()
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

case("13. 10 even volume steps; volume up works from silent, below the top and at the top", function()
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

-- Press Sentence, hold Volume.
local function sentenceSession(volume, at, part, opts)
    return newSession({ media_volume_pct = volume or 50, page_buttons_press = "sentence", page_buttons_hold = "volume" },
        at, part, opts)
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

case("headphones: step to a nearby cue, pause, step back and resume", function()
    local s = sentenceSession(50, startOf("a3") - 0.45)
    local step = PageButtons.choice(s.app, "headphones").run
    s:run(0.1)
    assert(heardCue(s) == "a2")
    step(s.app, true)
    expectHeard(s, "a3", "next sentence just before its start")
    s.ms:pause()
    local mark = s:heard()
    step(s.app, false)
    s:run(0.3)
    assert(s.ms.state == "paused" and s:heard() == mark, "no audio after a paused step")
    s.ms:resume()
    expectHeard(s, "a2", "resume at previous sentence")
end)

case("headphones: restart after three seconds, then step again in the restart gap", function()
    local s = sentenceSession(50, startOf("a5") + 3.1)
    local step = PageButtons.choice(s.app, "headphones").run
    s:run(0.1)
    assert(heardCue(s) == "a5")
    step(s.app, false)
    assert(math.abs(s.engine:getPosition() - startOf("a5")) < 0.05, "restart the current sentence")
    step(s.app, false)
    expectHeard(s, "a4", "another press before the highlight catches up")
end)

case("14. sentence mode: a press steps to the next or previous sentence, no volume, no page key", function()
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
    noPageTurn(s, "sentence presses")
    syncFromHere(s)
    s:run(5)
    s:assertSync("after sentence steps")
end)

case("15. sentence mode follows the page direction in every rotation and inversion", function()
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

case("16. sentence mode: a hold steps the volume at the threshold and repeats while held", function()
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
    noPageTurn(s, "volume hold")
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

case("17. sentence mode: the release timestamps decide, whatever the timer did", function()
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
    -- The UI was busy (a page render) past the threshold while the release
    -- waited in the input queue: the late timer waits for input once more, so
    -- the volume never steps.
    clock_us = clock_us + 2000000
    emit(194, "onKeyPress", clock_us)
    local held
    for _, p in pairs(PageButtons._pending) do held = p end
    for _, t in ipairs(W.timers()) do
        if t.fn == held.timer then t.due = t.due + 400 end
    end
    s:run(0.96)
    assert(s.player.volume_pct == 60 and held.steps == 0, "a timer 0.4 s late does not step at once")
    emit(194, "onKeyRelease", clock_us + SHORT)
    s:run(0.5)
    assert(s.player.volume_pct == 60 and held.steps == 0, "the queued release came first: no step, nothing to undo")
    assert(next(PageButtons._pending) == nil, "the press is done")
end)

case("18. sentence mode across the book's audio parts, at its ends, and while paused", function()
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
    s.settings.page_buttons_hold = "sentence"
    press(194, HOLD)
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
    local streams, page = #s.streams, s.page
    press(194, SHORT)
    s:run(0.5)
    id, _, file = heardCue(s)
    assert(id == final.fragment_id and file == "/b/two.mp4" and #s.streams == streams, "book end: nothing happens")
    noPageTurn(s, "book end", page)
end)

case("19. sentence mode with e-ink cue grouping: one step per highlighted group", function()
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

case("20. sentence mode without sentence timing: Back and Skip as on the minified player", function()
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

case("21. sentence mode needs the main switch; the volume mode is unchanged by it", function()
    local s = newSession({ media_volume_pct = 50, page_buttons_audio = false,
        page_buttons_press = "sentence", page_buttons_hold = "volume" })
    press(194, SHORT)
    assert(normal[1] == "onKeyPress:RPgFwd" and normal[2] == "onKeyRelease:RPgFwd", "switch off: page turn")
    press(194, HOLD)
    assert(reader.endpoint == "GoToEnd", "switch off: page-hold jump")
    normal = {}
    s.player._minimized = false
    local collapsed = 0
    s.player.onMinimize = function(self, no_flash)
        assert(no_flash)
        self._minimized = true
        collapsed = collapsed + 1
    end
    press(194, SHORT)
    assert(collapsed == 1 and #normal == 2, "a page press collapses the bottom player and turns one page")
    assert(s.player.volume_pct == 50, "no audio action")
    s.settings.page_buttons_audio = true
    s.settings.page_buttons_press = "volume"
    normal = {}
    local cue = heardCue(s)
    press(194, SHORT)
    assert(s.player.volume_pct == 40 and heardCue(s) == cue, "sentence mode off: a press is volume again")
end)

case("22. sentence mode: paused steps with playback latency, an exact put-back, and groups across parts", function()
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
    s.settings.page_buttons_hold = "sentence"
    press(194, HOLD)
    s:run(1)
    assert(s.ms._current_sentence_idx == book.cue_by_id.a4.idx,
        "paused next: the mark moves on to a4, got " .. tostring(s.ms._current_sentence_idx))
    press(194, HOLD)
    s:run(1)
    assert(s.ms._current_sentence_idx == book.cue_by_id.a5.idx, "paused next again: a5")
    press(193, HOLD)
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

case("23. the selects: defaults, a stale or unknown id, and saving one", function()
    local store = { settings = {} }
    function store:getSetting(k, d) if self.settings[k] == nil then return d end return self.settings[k] end
    function store:setSetting(k, v) self.settings[k] = v end
    local press_select, hold_select = PageButtons.selects.press, PageButtons.selects.hold
    assert(press_select.choices[1].id == "sentence" and hold_select.choices[1].id == "volume",
        "the first choice is the default: press Sentence, hold Volume")
    assert(PageButtons.choice(store, "press").id == "sentence" and PageButtons.choice(store, "hold").id == "volume",
        "nothing saved: the defaults")
    local ids = {}
    for name, select in pairs(PageButtons.selects) do
        ids[name] = {}
        for _, choice in ipairs(select.choices) do
            assert(type(choice.text) == "string" and type(choice.run) == "function"
                and (choice.caption == nil or type(choice.caption) == "string"),
                "every choice has a name and an action: " .. choice.id)
            assert(not ids[name][choice.id], "ids are unique in a select: " .. choice.id)
            ids[name][choice.id] = true
        end
    end
    -- The earlier ids still read back (saved choices are kept), and both
    -- selects offer the shared actions.
    assert(ids.press.volume and ids.press.sentence and ids.hold.play_speed and ids.hold.volume, "earlier ids kept")
    for _, id in ipairs{ "skip15", "skip30", "chapter", "play_pause", "speed", "sleep_timer", "bookmark", "narration" } do
        assert(ids.press[id] and ids.hold[id], "both selects offer " .. id)
    end
    store.settings.page_buttons_press = "volume"
    store.settings.page_buttons_hold = "play_speed"
    assert(PageButtons.choice(store, "press").id == "volume" and PageButtons.choice(store, "hold").id == "play_speed",
        "the earlier defaults, saved, are kept")
    store.settings.page_buttons_press = "gone"
    assert(PageButtons.choice(store, "press").id == "sentence", "an id that no longer exists reads as the default")
    store.settings = {}
    assert(PageButtons.setChoice(store, "hold", "play_speed") == true, "saving a choice")
    assert(store.settings.page_buttons_hold == "play_speed" and store.settings.page_buttons_press == nil,
        "saving one select leaves the other alone")
    assert(PageButtons.choice(store, "hold").id == "play_speed" and PageButtons.choice(store, "press").id == "sentence",
        "the saved choice reads back; the other keeps its default")
    assert(PageButtons.setChoice(store, "press", "nope") == false and PageButtons.setChoice(store, "nope", "volume") == false
        and store.settings.page_buttons_press == nil and store.settings.page_buttons_hold == "play_speed",
        "an unknown select or choice saves nothing")
end)

case("24. every choice pair: press Sentence with the original holds, press Volume with the volume hold", function()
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
    noPageTurn(s, "sentence press with play/pause holds")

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
    noPageTurn(s, "volume press with the volume hold")

    -- A select changed while narration runs applies to the next press.
    s.settings.page_buttons_press = "sentence"
    press(194, SHORT)
    assert(s.player.volume_pct == 70, "now a press is a sentence step, not volume")
end)

case("25. nothing saved: a press steps a sentence, a hold changes the volume", function()
    local s = newSession({ media_volume_pct = 50 }, startOf("a2") + 1.0, nil, { defaults = true })
    assert(s.settings.page_buttons_press == nil and s.settings.page_buttons_hold == nil, "nothing saved")
    s:run(0.5)
    press(194, SHORT)
    expectHeard(s, "a3", "press: next sentence")
    assert(s.player.volume_pct == 50, "a press is not volume")
    clock_us = clock_us + 2000000
    emit(UP[0], "onKeyPress", clock_us)
    s:run(0.6)
    assert(s.player.volume_pct == 60, "a hold steps the volume at the threshold")
    s:run(0.4)
    assert(s.player.volume_pct == 70, "and repeats")
    emit(UP[0], "onKeyRelease", clock_us + 1100000)
    assert(s.ms.state == "playing", "a hold does not pause")
    noPageTurn(s, "default press and hold")
end)

case("26. the shared actions on either select", function()
    local s = newSession({ media_volume_pct = 50 }, startOf("a2") + 1.0)
    s:run(0.5)
    local calls = {}
    local function spy(name)
        s.player[name] = function(_, arg) calls[#calls + 1] = name .. (arg and (":" .. arg) or "") end
    end
    for _, name in ipairs{ "onSkipForward", "onSkipBack", "onNextChapter", "onPrevChapter", "onSleepTimer", "onRefocus" } do
        spy(name)
    end
    local function last() return calls[#calls] end
    for _, which in ipairs{ "press", "hold" } do
        local key = "page_buttons_" .. which
        local duration = which == "press" and SHORT or HOLD
        s.settings[key] = "skip15"
        press(194, duration)
        assert(last() == "onSkipForward:15", which .. " Skip 15 s, page forward: forward, got " .. tostring(last()))
        press(193, duration)
        assert(last() == "onSkipBack:15", which .. " Skip 15 s, page back: back")
        s.settings[key] = "skip30"
        press(194, duration)
        assert(last() == "onSkipForward:30", which .. " Skip 30 s")
        s.settings[key] = "chapter"
        press(194, duration)
        assert(last() == "onNextChapter", which .. " Chapter: next")
        press(193, duration)
        assert(last() == "onPrevChapter", which .. " Chapter: previous")
        s.settings[key] = "sleep_timer"
        press(193, duration)
        assert(last() == "onSleepTimer", which .. " Sleep timer opens it")
        s.settings[key] = "narration"
        press(194, duration)
        assert(last() == "onRefocus", which .. " Back to narration")
        s.settings[key] = "play_pause"
        press(194, duration)
        assert(s.ms.state == "paused", which .. " Play/pause: either button pauses")
        press(193, duration)
        assert(s.ms.state == "playing", which .. " Play/pause: either button resumes")
        if which == "press" then
            press(194, SHORT)
            assert(s.ms.state == "paused", "play/pause pauses again for the custom press checks")
            for _, choice in ipairs{
                { "skip15", "onSkipForward:15" }, { "skip30", "onSkipForward:30" },
                { "chapter", "onNextChapter" }, { "sleep_timer", "onSleepTimer" },
                { "narration", "onRefocus" },
            } do
                s.settings[key] = choice[1]
                local before = #calls
                press(194, SHORT)
                assert(#calls == before + 1 and last() == choice[2], "paused press runs " .. choice[1])
            end
            s.settings[key] = "speed"
            local speed = s.player.playback_speed
            press(UP[0], SHORT)
            assert(s.player.playback_speed > speed and s.ms.state == "paused", "paused press changes speed")
            s.settings[key] = "play_pause"
            press(193, SHORT)
            assert(s.ms.state == "playing", "play/pause resumes after the custom press checks")
        end
        s.settings[key] = "speed"
        s.player:updateSpeed(1.0)
        press(UP[0], duration)
        assert(s.player.playback_speed == 1.1, which .. " Speed, volume-up button: faster")
        press(other(UP[0]), duration)
        press(other(UP[0]), duration)
        assert(s.player.playback_speed == 0.9, which .. " Speed, the other: slower, got " .. s.player.playback_speed)
        s.player:updateSpeed(0.8)
        press(other(UP[0]), duration)
        assert(s.player.playback_speed == 2, which .. " slower than the slowest wraps to the fastest")
        s.settings[key] = which == "press" and "volume" or "play_speed"
    end
    assert(s.player.volume_pct == 50, "no volume change")
    assert(#normal == 0 and reader.endpoint == nil, "custom actions do not turn the page")
    s.ms:pause()
    local mark = s.ms._current_sentence_idx
    for _, choice in ipairs{ "sentence", "volume" } do
        normal = {}
        s.settings.page_buttons_press = choice
        press(193, SHORT)
        assert(#normal == 2 and normal[1] == "onKeyPress:RPgBack" and normal[2] == "onKeyRelease:RPgBack",
            "paused " .. choice .. " press reads on")
        assert(s.ms.state == "paused" and s.ms._current_sentence_idx == mark and s.player.volume_pct == 50,
            "reading on keeps narration at its paused sentence and volume")
    end
    normal = {}

    -- Bookmark sentence: one KOReader bookmark at the narrated sentence's start.
    local ui = s.app.ui
    local events = {}
    ui.document.getNormalizedXPointer = function(_, xp) return "/body/DocFragment[2]/body/p[" .. xp:sub(2) .. "]" end
    ui.annotation = { annotations = {} }
    function ui.annotation:addItem(item) self.annotations[#self.annotations + 1] = item; return #self.annotations end
    ui.toc = { getTocTitleByPage = function() return "" end }
    local handle = ui.handleEvent
    ui.handleEvent = function(self, ev) events[#events + 1] = ev.name; return handle(self, ev) end
    s.settings.page_buttons_press = "bookmark"
    local page = s.page
    local id = s.ms.timing_data[s.ms._current_sentence_idx].fragment_id
    press(193, SHORT)
    local item = ui.annotation.annotations[1]
    assert(#ui.annotation.annotations == 1 and item.page == "/body/DocFragment[2]/body/p[" .. id .. "]"
        and item.pos0 == nil, "a bookmark at the sentence")
    assert(events[#events] == "AnnotationsModified", "the reader hears of it (its bookmark mark)")
    press(194, SHORT)
    assert(#ui.annotation.annotations == 1, "the same sentence is bookmarked once")
    assert(s.ms.state == "paused", "a bookmark keeps narration paused")
    noPageTurn(s, "bookmark", page)
end)

case("27. volume sent to the headphones: a hold steps live with no restart; the undo puts the device level back", function()
    local s = newSession({ media_volume_pct = 30, page_buttons_press = "sentence", page_buttons_hold = "volume" })
    -- The Kobo PulseAudio path: the headphones' own level in place of the decoder gain.
    local sets, device = {}, 40
    local dv = { sink = "headset", closed = false }
    function dv:set(pct, done)
        sets[#sets + 1] = pct
        UI:scheduleIn(0.1, function() device = pct; if done then done(true, device) end end)
    end
    -- Each step reads the sink first and is applied to that level.
    function dv:read(done) UI:scheduleIn(0.1, function() if not self.closed then done(device) end end) end
    function dv:close() self.closed = true end
    s.engine._volume_mode, s.engine._device_volume = "device", dv
    s.engine:_reportVolume(device, "start")
    assert(s.player.volume_pct == 40, "the player shows the device level, not the saved one")
    s:run(1)
    local restarts = #s.streams
    clock_us = clock_us + 2000000
    emit(UP[0], "onKeyPress", clock_us)
    -- The hold threshold, then one read of the sink.
    s:run(0.66)
    assert(#sets == 1 and sets[1] == 50, "the first step reaches the device at once")
    s:run(2.35)
    emit(UP[0], "onKeyRelease", clock_us + 3000000)
    assert(s.player.volume_pct == 100 and sets[#sets] == 100, "steps every 0.4 s up to the top, got " .. s.player.volume_pct)
    s:run(0.5)
    assert(device == 100 and #s.streams == restarts, "live: no pipeline restart")
    assert(s.settings.media_volume_pct == 30, "the device keeps its level; the saved gain is untouched")
    -- A short press the timer reached late: the device goes back to 100, then the sentence step.
    clock_us = clock_us + 2000000
    emit(other(UP[0]), "onKeyPress", clock_us)
    s:run(0.7)
    assert(sets[#sets] == 90, "the late timer stepped down")
    emit(other(UP[0]), "onKeyRelease", clock_us + SHORT)
    s:run(0.5)
    assert(device == 100 and s.player.volume_pct == 100, "the undo restored the device level")
    -- The headset changes its own volume: the player follows.
    s.engine:_reportVolume(35, "device")
    assert(s.player.volume_pct == 35, "a headset change shows on the player")
    s.ms:stop()
    assert(dv.closed and s.engine._device_volume == nil, "the session end closes the headphones' volume control")
end)

case("28. a hold that closes Playback speed neither turns the page nor steps the volume", function()
    -- Defaults: a press steps a sentence, a hold changes the volume.
    local s = newSession({ media_volume_pct = 50 }, startOf("a2") + 1.0, nil, { defaults = true })
    s:run(0.5)
    -- The dial closes on a page press (its key_events), as UIManager:close
    -- would: it leaves the stack and marks itself closed.
    local dial = { name = "SpeedDial", claims_page_release = true }
    UI._window_stack = { { widget = reader }, { widget = s.player }, { widget = dial } }
    UI._on_stock = function(event)
        local top = UI._window_stack[#UI._window_stack]
        if event.handler == "onKeyPress" and top and top.widget == dial then
            table.remove(UI._window_stack)
            dial.closed = true
        end
    end
    clock_us = clock_us + 2000000
    emit(UP[0], "onKeyPress", clock_us)
    s:run(0.6)
    emit(UP[0], "onKeyRepeat", clock_us + 700000)
    s:run(0.6)
    emit(UP[0], "onKeyRelease", clock_us + 1300000)
    UI._on_stock = nil
    assert(dial.closed, "the press closed the dial")
    assert(#normal == 1 and normal[1]:find("^onKeyPress:"), "only the press reached the dial: " .. table.concat(normal, " "))
    assert(s.player.volume_pct == 50, "no volume step from the hold")
    assert(next(PageButtons._pending) == nil, "the claim ends with the release")
    normal = {}
    noPageTurn(s, "after the dial closed")
    -- The player is in front again: the next hold is the player's.
    normal = {}
    clock_us = clock_us + 2000000
    emit(UP[0], "onKeyPress", clock_us)
    s:run(0.6)
    emit(UP[0], "onKeyRelease", clock_us + 700000)
    assert(#normal == 0 and s.player.volume_pct == 60, "the next hold steps the volume")
end)

case("29. without Fern's window, a tap on the running sleep timer asks before it stops", function()
    local cancels, asked = 0, nil
    local bar = setmetatable({ plugin = {}, _sleep_timer_active = true, _sleep_timer_remaining = 12 * 60 - 5,
        on_sleep_timer_cancel = function() cancels = cancels + 1 end,
        updateSleepTimer = function(self, _, active) self._sleep_timer_active = active end,
        dimen = { x = 0, y = 1500, w = 1264, h = 100 } }, { __index = Player })
    local stock_show = UI.show
    UI.show = function(_, w) asked = w end
    bar:onSleepTimer()
    UI.show = stock_show
    assert(asked and asked.ok_text == "Stop timer" and cancels == 0, "the question, and the timer runs on")
    asked.ok_callback()
    assert(cancels == 1 and not bar._sleep_timer_active, "its answer stops the timer")
end)

-- ── Act on button down, on by default ───────────────────────────────────
local function onDown(settings, at)
    settings = settings or {}
    settings.media_volume_pct = settings.media_volume_pct or 50
    return newSession(settings, at, nil, { defaults = true, on_down = true })
end
local function down(code) clock_us = clock_us + 2000000; emit(code, "onKeyPress", clock_us) end
local function up(code, after_us) emit(code, "onKeyRelease", clock_us + (after_us or HOLD)) end
local function keys(expected, what)
    assert(table.concat(normal, " ") == expected, ("%s: the reader got '%s'"):format(what, table.concat(normal, " ")))
    normal = {}
end

case("30. on down, nothing saved: one sentence as the button goes down, however long it stays down", function()
    local s = onDown(nil, startOf("a2") + 1.0)
    assert(s.settings.page_buttons_on_down == nil and PageButtons.actsOnDown(s.app), "on without a saved value")
    s:run(0.5)
    local streams = #s.streams
    down(194)
    assert(#s.streams == streams + 1 or s.engine._pending_restart, "the step starts before the release")
    expectHeard(s, "a3", "next sentence while the button is down")
    streams = #s.streams
    for i = 1, 5 do emit(194, "onKeyRepeat", clock_us + 400000 + i * 80000) end
    s:run(1.5)
    up(194, 1600000)
    s:run(0.5)
    assert(#s.streams == streams and s.player.volume_pct == 50, "repeats, the hold time and the release do nothing")
    assert(next(PageButtons._pending) == nil, "nothing left waiting")
    noPageTurn(s, "a long press")
    -- Two quick presses step two sentences.
    s = onDown(nil, startOf("a2") + 1.0)
    s:run(0.5)
    press(194, SHORT); press(194, SHORT)
    expectHeard(s, "a4", "two quick presses, two sentences")
    syncFromHere(s)
    s:run(5)
    s:assertSync("after steps on button down")
end)

case("31. on down: every Button press choice acts once, before the release", function()
    local s = onDown({ page_buttons_hold = "play_speed" }, startOf("a2") + 1.0)
    s:run(0.5)
    local calls = {}
    for _, name in ipairs{ "onSkipForward", "onSkipBack", "onNextChapter", "onPrevChapter", "onSleepTimer",
        "onRefocus", "onPlayPause", "_onSpeedTap", "_applyVolume" } do
        s.player[name] = function(_, arg) calls[#calls + 1] = name .. (arg and (":" .. arg) or "") end
    end
    s.ms.bookmarkCurrentSentence = function() calls[#calls + 1] = "bookmark" end
    for _, want in ipairs{ { "volume", "_applyVolume:-10" }, { "skip15", "onSkipForward:15" }, { "skip30", "onSkipForward:30" },
        { "chapter", "onNextChapter" }, { "play_pause", "onPlayPause" }, { "speed", "_onSpeedTap:-1" },
        { "sleep_timer", "onSleepTimer" }, { "bookmark", "bookmark" }, { "narration", "onRefocus" } } do
        s.settings.page_buttons_press = want[1]
        calls = {}
        down(194)
        assert(#calls == 1 and calls[1] == want[2], want[1] .. " at the press, got " .. table.concat(calls, " "))
        emit(194, "onKeyRepeat", clock_us + 500000)
        s:run(1)
        up(194, 1000000)
        assert(#calls == 1, want[1] .. ": nothing more, got " .. table.concat(calls, " "))
    end
    assert(s.settings.page_buttons_hold == "play_speed", "the hold's saved choice stays")
    noPageTurn(s, "choices on button down")
end)

case("32. on down, paused: the press turns the page at once and a hold does not jump", function()
    for _, choice in ipairs{ "sentence", "volume" } do
        local s = onDown({ page_buttons_press = choice }, startOf("a2") + 1.0)
        s:run(0.5)
        s.ms:pause()
        local mark = s.ms._current_sentence_idx
        down(194)
        keys("onKeyPress:RPgFwd", "paused " .. choice .. ", down")
        for _ = 1, 3 do emit(194, "onKeyRepeat", clock_us + 500000) end
        s:run(1)
        keys("", "paused " .. choice .. ", repeats")
        up(194, 1100000)
        keys("onKeyRelease:RPgFwd", "paused " .. choice .. ", release")
        assert(reader.endpoint == nil and s.player.volume_pct == 50 and s.ms.state == "paused"
            and s.ms._current_sentence_idx == mark, "no jump, no volume, narration stays at its sentence")
        assert(next(PageButtons._pending) == nil, "nothing left waiting")
        press(193, SHORT); press(193, SHORT)
        keys("onKeyPress:RPgBack onKeyRelease:RPgBack onKeyPress:RPgBack onKeyRelease:RPgBack", "two presses, two turns")
        -- A player that covers the page shrinks first, and that press turns the page.
        local collapsed = 0
        s.player._minimized = false
        s.player.onMinimize = function(self) self._minimized = true; collapsed = collapsed + 1 end
        down(194)
        assert(collapsed == 1, "the player shrinks as the button goes down")
        keys("onKeyPress:RPgFwd", "and the page turns with the same press")
        up(194, 1100000)
        assert(collapsed == 1 and reader.endpoint == nil, "the release does nothing")
        normal = {}
    end
end)

case("33. on down, no narration in front of the buttons: pages turn at once, no jump", function()
    local s = onDown({ page_buttons_audio = false })
    s.player._minimized = false
    s.player.onMinimize = function(self) self._minimized = true end
    down(194)
    assert(s.player._minimized, "Page buttons control audio off: the player shrinks at once")
    keys("onKeyPress:RPgFwd", "and the page turns")
    emit(194, "onKeyRepeat", clock_us + 500000)
    up(194)
    keys("onKeyRelease:RPgFwd", "the repeat is dropped")
    s.ms:stop()
    UI._window_stack = { { widget = reader } }
    down(193)
    keys("onKeyPress:RPgBack", "a plain book")
    up(193, 2000000)
    assert(reader.endpoint == nil and s.player.volume_pct == 50, "a hold neither jumps nor changes the volume")
end)

case("34. on down: windows in front, modifiers, the Sleep screen, text-to-speech and the listening lock screen", function()
    local s = onDown()
    local lock = { name = "lock" }
    for _, front in ipairs{
        { "a dialog", { name = "dialog" } },
        { "text-to-speech", setmetatable({ tts_mode = true, visible = true, plugin = s.app }, { __index = Player }) },
    } do
        UI._window_stack = { { widget = reader }, { widget = s.player }, { widget = front[2] } }
        down(193); emit(193, "onKeyRepeat", clock_us + 500000); up(193)
        keys("onKeyPress:RPgBack onKeyRepeat:RPgBack onKeyRelease:RPgBack", front[1] .. " keeps its keys")
    end
    UI._window_stack = { { widget = reader }, { widget = s.player } }
    press(193, SHORT, { modifiers = { Shift = true } })
    keys("onKeyPress:RPgBack onKeyRelease:RPgBack", "a modifier")
    Device.screen_saver_mode = true
    press(193, SHORT)
    Device.screen_saver_mode = false
    keys("onKeyPress:RPgBack onKeyRelease:RPgBack", "the Sleep screen")
    -- Paused on the listening lock screen: the key goes to the window under the player, once.
    s.ms:pause()
    UI._window_stack = { { widget = reader }, { widget = lock }, { widget = s.player } }
    down(193); emit(193, "onKeyRepeat", clock_us + 500000); up(193)
    keys("onKeyPress:RPgBack onKeyRelease:RPgBack", "the listening lock screen, paused")
    -- Playing there, the press is narration's.
    s.ms:resume()
    s:run(1)
    press(193, HOLD)
    noPageTurn(s, "the listening lock screen, playing")
    assert(s.player.volume_pct == 50, "no volume change")
end)

case("35. on down: a press that closes Playback speed does nothing else", function()
    local s = onDown(nil, startOf("a2") + 1.0)
    s:run(0.5)
    local dial = { name = "SpeedDial", claims_page_release = true }
    UI._window_stack = { { widget = reader }, { widget = s.player }, { widget = dial } }
    UI._on_stock = function()
        if not dial.closed then table.remove(UI._window_stack); dial.closed = true end
    end
    local streams = #s.streams
    down(194); emit(194, "onKeyRepeat", clock_us + 500000); s:run(0.7); up(194)
    UI._on_stock = nil
    keys("onKeyPress:RPgFwd", "only the press reached the dial")
    assert(dial.closed and #s.streams == streams and s.player.volume_pct == 50, "no sentence step, no volume")
    assert(next(PageButtons._pending) == nil, "nothing left waiting")
    press(194, SHORT)
    s:run(0.5)
    assert(#s.streams == streams + 1, "the next press is the player's")
    noPageTurn(s, "after the dial closed")
end)

case("36. on down: what happens between down and release never acts again", function()
    local dialog = { name = "dialog" }
    local s
    local steps, sentence = 0, PageButtons.selects.press.choices[1]
    assert(sentence.id == "sentence")
    local run = sentence.run
    sentence.run = function(...) steps = steps + 1; return run(...) end
    local ok, err = pcall(function()
        for what, between in pairs({
            ["a window opened"] = function() table.insert(UI._window_stack, { widget = dialog }) end,
            ["the session ended"] = function() s.ms:stop() end,
            ["narration paused"] = function() s.ms:pause() end,
            ["the screen turned"] = function() rotation = 1 end,
            ["the setting went off"] = function() s.settings.page_buttons_on_down = false end,
            ["page buttons turned off"] = function() s.settings.page_buttons_audio = false end,
        }) do
            s = onDown(nil, startOf("a2") + 1.0)
            s:run(0.5)
            steps = 0
            down(194); between(); emit(194, "onKeyRepeat", clock_us + 500000); s:run(1); up(194, 1000000)
            rotation = 0
            assert(steps == 1 and s.player.volume_pct == 50, what .. ": one step, no volume")
            keys("", what)
            assert(reader.endpoint == nil and next(PageButtons._pending) == nil, what .. ": no jump, nothing waiting")
        end
        -- Asleep before the release: the next press is a new one.
        s = onDown(nil, startOf("a2") + 1.0)
        s:run(0.5)
        steps = 0
        down(194); down(194); up(194, SHORT)
        assert(steps == 2 and next(PageButtons._pending) == nil, "a lost release leaves no press behind")
        -- Turned on while the button is down: that press still acts on its release, once.
        s = onDown({ page_buttons_on_down = false }, startOf("a2") + 1.0)
        s:run(0.5)
        steps = 0
        down(194)
        s.settings.page_buttons_on_down = true
        assert(steps == 0, "off at the press: it waits")
        up(194, SHORT)
        assert(steps == 1, "and steps once")
        s.ms:pause()
        for _, on in ipairs{ true, false } do
            s.settings.page_buttons_on_down = not on
            down(194)
            s.settings.page_buttons_on_down = on
            up(194, SHORT)
            keys("onKeyPress:RPgFwd onKeyRelease:RPgFwd", "paused, the setting changed to " .. tostring(on) .. ": one turn")
        end
    end)
    sentence.run = run
    assert(ok, err)
end)

case("37. on down without the page-hold patch: audio at once; page turns are stock's, repeats included", function()
    local s = onDown(nil, startOf("a2") + 1.0)
    s:run(0.5)
    local installed, handle = UI._fern_page_buttons_audio, UI.handleInputEvent
    UI._fern_page_buttons_audio = nil
    UI.handleInputEvent = function(_, event) normal[#normal + 1] = event.handler .. ":" .. event.args[1].key end
    local ok, err = pcall(function()
        local alone = dofile(fork .. "pagebuttons.lua")
        assert(alone.install())
        local function key(handler) UI:handleInputEvent({ handler = handler, args = { { key = "RPgFwd", modifiers = {} } } }) end
        key("onKeyPress")
        expectHeard(s, "a3", "next sentence before the release")
        key("onKeyRepeat"); s:run(1); key("onKeyRelease")
        assert(s.player.volume_pct == 50, "no volume")
        noPageTurn(s, "playing, the plugin alone")
        s.ms:pause()
        key("onKeyPress"); key("onKeyRepeat"); key("onKeyRelease")
        keys("onKeyPress:RPgFwd onKeyRelease:RPgFwd", "paused, the plugin alone: one turn")
        UI._window_stack = { { widget = reader } }
        key("onKeyPress"); key("onKeyRepeat"); key("onKeyRelease")
        keys("onKeyPress:RPgFwd onKeyRepeat:RPgFwd onKeyRelease:RPgFwd", "no narration: stock's keys")
    end)
    UI._fern_page_buttons_audio, UI.handleInputEvent = installed, handle
    assert(ok, err)
end)

T.finish()
