-- run-host: {fork} {patches}/2-physical-page-hold.lua {stock} {tmp}
-- Page buttons control narration audio (the audiobook plugin's pagebuttons.lua)
-- on top of the physical page-hold patch, with the real player volume, play/pause
-- and speed-button methods driving the real MediaSync and MediaEngine on the
-- read-along test world's virtual clock (tests/support/speed-world.lua).
--
-- Covers: routing in a session and outside it, short press vs hold (the patch's
-- 550 ms on hardware timestamps), top and bottom in all four rotations with and
-- without inverted page-turn buttons (KOReader's own rotation map, read from the
-- stock tree), the setting off, a dialog or text-to-speech in front, the volume
-- being heard, speed cycling with wrap, and no page turn for a claimed press.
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

local function newSession(settings)
    local s = W.session(book, { settings = settings or { media_volume_pct = 50 } })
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
    press(TOP[0], SHORT)
    assert(s.player.volume_pct == 60, "top: volume up one step (10 %)")
    assert(s.shown[#s.shown] == "vol 60%", "bar shows the level")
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

R.case("6. top and bottom in every rotation, with and without inverted buttons", function()
    local s = newSession({ media_volume_pct = 50 })
    s.ms:pause()
    for _, inversion in ipairs({ "none", "input_invert_page_turn_keys", "input_invert_right_page_turn_keys" }) do
        flags = {}
        if inversion ~= "none" then flags[inversion] = true end
        for mode = 0, 3 do
            rotation = mode
            local before = s.player.volume_pct
            press(TOP[mode], SHORT)
            assert(s.player.volume_pct == before + 10,
                ("%s, rotation %d: physical top %d is volume up"):format(inversion, mode, TOP[mode]))
            press(other(TOP[mode]), SHORT)
            assert(s.player.volume_pct == before,
                ("%s, rotation %d: physical bottom is volume down"):format(inversion, mode))
        end
    end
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

R.finish()
