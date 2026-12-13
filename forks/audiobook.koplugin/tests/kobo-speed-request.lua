-- run-host: {fork} {tmp}
-- The narration bar's delayed speed apply keeps read-along in sync.
-- Arguments: the plugin dir and an empty temporary directory.
--
-- AudiobookPlayer:requestSpeed (the speed button, the dial, chips) shows a
-- speed at once and applies it through on_speed after the last change;
-- flushSpeed applies a waiting speed now. These cases drive the real player
-- methods on the real MediaEngine and MediaSync (tests/support/speed-world.lua,
-- PulseAudio clock as on the reference Kobo) and check, as kobo-speed-sync
-- does, the speed heard, the clock, the highlighted sentence, the page, and
-- that no audio is replayed, skipped or played while paused or after exit:
--   - quick taps within the delay restart the pipeline once, at the last speed;
--   - a change, then pause or Play on the bar, a headphone pause, ✕, closing
--     the book, a book change, or the next audio part.
-- Skips every case, with a message, while the player has no requestSpeed.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("speed request")

-- KOReader widgets the player builds at load: inert classes.
local function class(base)
    local t = {}
    t.__index = t
    setmetatable(t, {__index = base})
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
local Widget = class()
function Widget:free() end
function Widget:getSize() return {w = 10, h = 10} end
package.loaded["ui/size"] = setmetatable({}, {__index = function() return setmetatable({}, {__index = function() return 1 end}) end})
package.loaded["ffi/blitbuffer"] = setmetatable({}, {__index = function() return 0 end})
table.insert(package.loaders, function(name)
    if name:match("^ui/") then return function() return Widget end end
end)
local ok_load, Player = pcall(dofile, root .. "audiobookplayer.lua")
if not ok_load then
    print("could not load audiobookplayer.lua: " .. tostring(Player))
    os.exit(1)
end

local book = W.sampleBook()
local function cue(id) return assert(book.cue_by_id[id], id) end

-- A narration bar wired as MediaSync:showPlaybackBar wires it.
local function button()
    return {setText = function(self, text) self.text = text end, setPending = function(self, on) self.pending = on end}
end
local function newBar(s)
    local ms = s.ms
    local p = setmetatable({
        plugin = s.app, tts_mode = false, playback_speed = ms:getSpeed(), is_playing = false,
        visible = false, _minimized = true, _tiny = true, dimen = {x = 0, y = 0, w = 10, h = 10},
        speed_button = button(), _mini_speed = button(), _corner_speed = button(),
        on_speed = function(v) ms:setSpeed(v) end,
        on_play_pause = function()
            if ms.state == ms.STATE.PLAYING then ms:pause() elseif ms.state == ms.STATE.PAUSED then ms:resume() end
        end,
        on_close = function() ms:stop() end,
    }, Player)
    -- Drawing is not under test: keep state, skip the widgets.
    p.setPlaying = function(self, playing) self.is_playing = playing end
    p.updatePlayState = p.setPlaying
    for _, name in ipairs{"updateProgress", "updateTimeDisplay", "updateChapterTitle", "setReturnHint",
            "setLines", "setLoadingText", "_closeSyncOverlay", "_dropReturnSwallow"} do
        p[name] = function() end
    end
    return p
end

-- Every case runs with the restart player, then with the live-speed player
-- (setting live_speed_player): there an applied change while playing
-- restarts nothing and is heard after about the engine's lead (1.5 s).
local LIVE = false
local LEAD = 1.5
local function heardWithin(restart_within) return LIVE and restart_within + LEAD or restart_within end
local function case(name, fn) R.case((LIVE and "live " or "") .. name, fn) end

local function session(opts)
    opts = opts or {}
    if LIVE then
        opts.settings = opts.settings or {}
        opts.settings.live_speed_player = true
    end
    local s = W.session(book, opts)
    s.bar_override = newBar(s)
    s:start()
    s.p = s.ms.playback_bar
    assert(s.p == s.bar_override, "the session uses the narration bar")
    s.ms.playlist_files = nil
    return s
end

-- The label, the engine and the saved setting agree on one speed.
local function expectAgreed(s, v, what)
    if math.abs((s.p.playback_speed or 0) - v) > 0.001 or math.abs(s.engine:getSpeed() - v) > 0.001
            or math.abs((s.settings.playback_speed or 0) - v) > 0.001 or s.p._pending_speed then
        s.violate(string.format("%s: label %s (pending %s), engine %s, saved %s; want %s", what,
            tostring(s.p.playback_speed), tostring(s.p._pending_speed), tostring(s.engine:getSpeed()),
            tostring(s.settings.playback_speed), v))
    end
end

if type(Player.requestSpeed) ~= "function" or type(Player.flushSpeed) ~= "function" then
    R.skip("all cases", "AudiobookPlayer has no requestSpeed/flushSpeed yet (the bar's speed contract)")
    R.finish()
    return
end

local function cases()
case("D1. quick taps collapse into one restart", function()
    local s = session()
    s:run(4)
    local spawned = #s.streams
    for _, v in ipairs{1.1, 1.3, 1.5, 2.0} do
        s.p:requestSpeed(v)
        assert(s.p.playback_speed == v, "the label shows " .. v .. " at once")
        s:run(0.3)
        assert(#s.streams == spawned and s:audibleSpeed() == 1, "nothing restarts while taps keep coming")
    end
    s:run(0.3)                                   -- 0.6 s after the last tap
    assert(#s.streams == spawned, "still waiting 0.6 s after the last tap")
    s:expectSpeed(2.0, heardWithin(0.8), "after the delay")
    s:run(6)
    local want = LIVE and 0 or 1
    if #s.streams - spawned ~= want then
        s.violate(string.format("%d pipeline restarts for four taps, want %d", #s.streams - spawned, want))
    end
    if LIVE and s.engine._speed_ctl.sent ~= 1 then
        s.violate(string.format("%d live commands for four taps, want one", s.engine._speed_ctl.sent))
    end
    expectAgreed(s, 2.0, "after the delay")
    s:expectView("6 s later")
    s:assertSync("D1. quick taps collapse into one restart")
end)

case("D2. tap away and back: no restart", function()
    local s = session()
    s:run(4)
    local spawned = #s.streams
    s.p:requestSpeed(1.3)
    s:run(0.2)
    s.p:requestSpeed(1.0)
    s:run(2)
    assert(#s.streams == spawned and s:audibleSpeed() == 1, "back to the speed playing: nothing restarts")
    expectAgreed(s, 1.0, "back to 1×")
    s:assertSync("D2. tap away and back: no restart")
end)

case("D3. change, then pause on the bar", function()
    local s = session()
    s:run(6.4)
    s.p:requestSpeed(1.5)
    s:run(0.3)
    s.p:onPlayPause()
    assert(s.ms.state == s.ms.STATE.PAUSED)
    s:run(2)
    expectAgreed(s, 1.5, "paused")
    s:expectView("paused")
    s.p:onPlayPause()
    s:expectSpeed(1.5, heardWithin(1.5), "after Play")
    s:run(5)
    s:expectView("5 s after Play")
    s:assertSync("D3. change, then pause on the bar")
end)

case("D4. change, then pause from the headphones", function()
    local s = session()
    s:run(6.4)
    s.p:requestSpeed(1.5)
    s:run(0.3)
    s.ms:pause()                                 -- not through the bar
    s:run(2)                                     -- the delayed apply lands while paused
    expectAgreed(s, 1.5, "paused")
    s:expectView("paused")
    s.ms:resume()
    s:expectSpeed(1.5, heardWithin(1.5), "after Play")
    s:run(5)
    s:assertSync("D4. change, then pause from the headphones")
end)

case("D5. change while paused, then Play on the bar", function()
    local s = session()
    s:run(6.4)
    s.p:onPlayPause()
    s:run(1)
    local spawned = #s.streams
    s.p:requestSpeed(1.5)
    s:run(0.2)
    s.p:onPlayPause()
    s:expectSpeed(1.5, 0.1, "right after Play")
    s:run(3)
    if #s.streams - spawned > 1 then
        s.violate(string.format("%d pipeline starts for Play, want at most one", #s.streams - spawned))
    end
    expectAgreed(s, 1.5, "playing")
    s:assertSync("D5. change while paused, then Play on the bar")
end)

local function expectStopped(s, heard, what)
    if s:heard() ~= heard or s.engine._sim_stream then s.violate(what .. ": audio after it") end
    if #W.timers() > 0 then s.violate(string.format("%s: %d timer(s) still running", what, #W.timers())) end
    if s.p._speed_timer or s.p._pending_speed then s.violate(what .. ": a speed is still waiting") end
    if math.abs((s.settings.playback_speed or 0) - 1.5) > 0.001 then
        s.violate(string.format("%s: saved speed %s, want 1.5 for the next start", what, tostring(s.settings.playback_speed)))
    end
end

case("D6. change, then ✕", function()
    local s = session()
    s:run(6.4)
    s.p:requestSpeed(1.5)
    s:run(0.2)
    local heard = s:heard()
    s.p:onClose()
    s:run(2)
    expectStopped(s, heard, "✕")
    s:assertSync("D6. change, then ✕")
end)

case("D7. change, then close the book", function()
    local s = session()
    s:run(6.4)
    s.p:requestSpeed(1.5)
    s:run(0.2)
    local heard = s:heard()
    s.ms:stop(nil, {drop_chrome = true})
    s:run(2)
    expectStopped(s, heard, "closing the book")
    s:assertSync("D7. change, then close the book")
end)

case("D8. change, then a book change", function()
    local s = session()
    s:run(6.4)
    s.p:requestSpeed(1.5)
    s:run(0.2)
    local old = s.p
    s.ms:stop(nil, {drop_chrome = true})
    local other = s:openBook("/c/other.mp4")
    s.bar_override = newBar(s)
    assert(s.ms:start(other.path, other.timing, {}, nil, nil, other.path))
    s.p = s.ms.playback_bar
    local first = #s.streams
    s:run(2)
    if #s.streams ~= first or s.streams[first].file ~= other.path then
        s.violate("the new book restarted after its start (a late apply from the old bar)")
    end
    if old._speed_timer or old._pending_speed then s.violate("the old bar still holds a speed") end
    s:expectSpeed(1.5, 0.1, "the new book")
    expectAgreed(s, 1.5, "the new book")
    s:run(4)
    s:expectView("in the new book")
    s:assertSync("D8. change, then a book change")
end)

case("D9. change just before the next audio part", function()
    local s = session()
    s.ms.playlist_files = {{path = "/b/one.mp4", name = "1"}, {path = "/b/two.mp4", name = "2"}}
    s.ms.current_playlist_idx = 1
    s:runTo(book.by_path["/b/one.mp4"].duration - 0.3)
    s.p:requestSpeed(1.5)                        -- applies after the part change
    s:run(1.5)
    assert(s.engine.current_path == "/b/two.mp4", "the next part started")
    s:expectSpeed(1.5, 1, "in the next part")
    s:run(5)
    expectAgreed(s, 1.5, "in the next part")
    s:expectView("in the next part")
    s:assertSync("D9. change just before the next audio part")
end)

case("D11. the delayed apply, then pause on the bar at once", function()
    local s = session()
    s:run(6.4)
    s.p:requestSpeed(1.5)
    s:run(0.8)                                   -- applied 0.1 s ago: the pipeline is restarting
    s.p:onPlayPause()
    assert(s.ms.state == s.ms.STATE.PAUSED)
    s:run(2)                                     -- the restart was due in this window
    expectAgreed(s, 1.5, "paused")
    s:expectView("paused")
    s.p:onPlayPause()
    s:expectSpeed(1.5, heardWithin(1.5), "after Play")
    s:run(4)
    s:assertSync("D11. the delayed apply, then pause on the bar at once")
end)

case("D10. change right at a sentence boundary", function()
    local s = session()
    s:runTo(cue("a4").start_time - 0.7)          -- applies exactly as a4 starts
    s.p:requestSpeed(1.25)
    s:run(0.7)
    s.paint_from = W.now()
    s:expectSpeed(1.25, heardWithin(1))
    s:run(5)
    s:expectView("5 s later")
    s:assertSync("D10. change right at a sentence boundary")
end)

case("D12. stopped: panel taps write the settings once, after they settle", function()
    local s = session()
    s:run(3)
    s.ms:stop()
    local flushes, writes = 0, {}
    local saved_global = rawget(_G, "G_reader_settings")
    G_reader_settings = {flush = function() flushes = flushes + 1 end}
    s.app.setSetting = function(_, k, v, no_flush)
        s.settings[k] = v
        writes[#writes + 1] = no_flush and "deferred" or "flushed"
        if not no_flush then G_reader_settings:flush() end
    end
    local ok, err = pcall(function()
        for _, v in ipairs{1.05, 1.1, 1.15, 1.2} do
            s.ms:setSpeed(v, true)               -- the panel's stepper, stopped
            s:run(0.3)
        end
        assert(flushes == 0, "no settings write per tap")
        assert(s.settings.playback_speed == 1.2 and s.engine:getSpeed() == 1.2, "the speed is kept at once")
        s:run(s.ms.SETTINGS_FLUSH_DELAY + 0.1)
        assert(flushes == 1, "one write once the taps settle, got " .. flushes)
        s.ms:setSpeed(1.25, true)
        s.ms:flushPendingSettings()              -- the book closes right after
        assert(flushes == 2 and s.settings.playback_speed == 1.25, "closing writes the waiting speed")
        s:run(s.ms.SETTINGS_FLUSH_DELAY + 1)
        assert(flushes == 2, "and leaves no timer behind")
        s.ms:flushPendingSettings()
        assert(flushes == 2, "nothing waits: no write")
        for _, w in ipairs(writes) do assert(w == "deferred", "every tap saved without a flush") end
    end)
    G_reader_settings = saved_global
    assert(ok, err)
end)

case("D13. the bar's clock says what its time left covers", function()
    local s = session()
    local seen = {}
    s.p.updateTimeDisplay = function(_, pos, dur, force, scope) seen[#seen + 1] = scope or "none" end
    s:run(2)
    s.ms._refreshPlaybackTimeUi = W.MediaSync._refreshPlaybackTimeUi   -- the world stubs it
    s.ms._overlayChapterProgress = function() return nil end
    s.ms:_refreshPlaybackTimeUi()
    assert(seen[#seen] == "book", "one audio file, no read-along chapter: the book, got " .. tostring(seen[#seen]))
    s.ms._overlayChapterProgress = function() return 30, 600 end
    s.ms:_refreshPlaybackTimeUi()
    assert(seen[#seen] == "chapter", "read-along: the chapter")
    s.ms._overlayChapterProgress = function() return nil end
    s.ms.playlist_files = {{path = "a"}, {path = "b"}}
    s.ms:_refreshPlaybackTimeUi()
    assert(seen[#seen] == "none", "one part of several files: no scope")
    s.ms.playlist_files = nil
end)

end

for _, live in ipairs{false, true} do
    LIVE = live
    cases()
end

R.finish()
