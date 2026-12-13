-- run-host: {fork} {tmp}
-- A narration volume change is heard on the reference Kobo's audio path and
-- keeps read-along in sync. The volume is baked into the decode pipeline, so
-- a change restarts it at the audible position, the same way a speed change
-- does (tests/kobo-speed-sync.lua). Arguments: the plugin dir and an empty
-- temporary directory.
local root = assert(arg[1], "pass the plugin dir") .. "/"
local W = dofile(root .. "tests/support/speed-world.lua").load(root)
W.tmp = assert(arg[2], "pass an empty temporary directory")
local R = W.runner("volume sync")
local book = W.sampleBook()

local function session()
    local s = W.session(book)
    s:start()
    s.ms.playlist_files = nil
    return s
end

local function audibleVolume(s)
    local st = s.engine._sim_stream
    if st and s.engine.is_playing and not s.engine.is_paused then return st.volume end
end

local function expectVolume(s, v, within, what)
    local waited = 0
    while waited <= (within or 1.5) do
        local heard = audibleVolume(s)
        if heard and math.abs(heard - v) < 0.001 then return end
        s:run(0.05)
        waited = waited + 0.05
    end
    error(("%s: volume %s not heard (now %s)"):format(what or "volume", v, tostring(audibleVolume(s))))
end

R.case("1. playing, mid-sentence", function()
    local s = session()
    s:run(7.33)
    local restarts = #s.streams
    s.ms:setVolume(60)
    expectVolume(s, 0.6, 1.5, "while playing")
    assert(#s.streams == restarts + 1, "one restart for one change")
    s:run(10)
    s:expectView("10 s after the change")
    s:assertSync("1. playing, mid-sentence")
end)

R.case("2. paused, then resumed", function()
    local s = session()
    s:run(5.2)
    s.ms:pause()
    s:run(1)
    local mark = s:heard()
    s.ms:setVolume(40)
    s:run(1.5)
    assert(s:heard() == mark, "nothing plays while paused")
    s.ms:resume()
    expectVolume(s, 0.4, 1.5, "after Play")
    s:run(8)
    s:expectView("8 s after Play")
    s:assertSync("2. paused, then resumed")
end)

-- Device volume (the Kobo PulseAudio path): a fake device volume in place
-- of devicevolume.lua, which tests/kobo-device-volume.lua covers.
local function fakeDeviceVolume(level)
    local dv = { sink = "headset", sets = {}, level = level, closed = false }
    function dv:read(done) W.UI:scheduleIn(0.1, function() if not self.closed then done(self.level) end end) end
    function dv:set(pct, done)
        self.sets[#self.sets + 1] = pct
        W.UI:scheduleIn(0.1, function()
            if self.closed then return end
            if self.fail then self.mode = "failed"; return done(false) end
            if self.missing then return done(false, nil, "missing") end
            -- A sink that rounds keeps a level near the one asked.
            self.level = self.round and pct - 1 or pct
            done(true, self.level)
        end)
    end
    function dv:setIdle(idle) self.idle = idle end
    function dv:watch(fn) self.on_change = fn end
    function dv:setStreamGroup() end
    function dv:close() self.closed = true end
    return dv
end
-- The stream fallback (paplay's own volume): no stream while it is
-- released (a paused seek), and each replacement stream starts at the
-- server's default. The first stream is at the level given.
local function fakeStreamVolume(level)
    local dv = fakeDeviceVolume(level)
    dv.mode, dv.stream = "input", level
    function dv:read(done) W.UI:scheduleIn(0.1, function() if not self.closed then done(self.stream) end end) end
    function dv:set(pct, done)
        self.sets[#self.sets + 1] = pct
        local waits = 0
        local function try()
            if self.closed then return end
            if not self.stream then
                waits = waits + 1
                if waits > 3 then return done(false, nil, "missing") end
                return W.UI:scheduleIn(0.3, try)
            end
            self.stream = pct
            done(true, pct)
        end
        W.UI:scheduleIn(0.1, try)
    end
    function dv:onSpawn()
        if self.spawned then self.stream = 100 end
        self.spawned = true
    end
    function dv:onStop() if self.spawned then self.stream = nil end end
    return dv
end
local function deviceSession(level, saved, make)
    local s = W.session(book, { settings = { media_volume_pct = saved } })
    local dv = (make or fakeDeviceVolume)(level)
    s.dv = dv
    s.sink = dv.sink
    s.engine._newDeviceVolume = function() return dv end
    local shown = {}
    s.bar.updateVolume = function(_, pct, quiet) shown[#shown + 1] = { pct = pct, quiet = quiet }; s.bar.volume_pct = pct end
    s.shown = shown
    -- The PulseAudio branch of a spawn attaches the device volume.
    local spawn = s.engine._playFfmpegPipe
    s.engine._playFfmpegPipe = function(self, gen)
        self:_attachDeviceVolume(s.sink)
        if s.dv.onSpawn then s.dv:onSpawn() end
        return spawn(self, gen)
    end
    local stop = s.engine.stop
    s.engine.stop = function(self)
        if s.dv.onStop then s.dv:onStop() end
        return stop(self)
    end
    s:start()
    s.ms.playlist_files = nil
    return s
end

R.case("3. device volume: read at the start, set live with no restart, the saved gain left alone", function()
    local s = deviceSession(40, 50)
    s:run(0.5)
    assert(s.shown[1] and s.shown[1].pct == 40 and s.shown[1].quiet, "the start reads the device level quietly")
    assert(s.ms:getVolume() == 40 and s.ms:isVolumeLive(), "the player shows the device level and applies live")
    assert(s.engine:_decodeGain() == 1.0 and s.streams[1].volume == 1, "the saved 50 % does not reach the decode")
    s:run(7)
    local restarts = #s.streams
    s.ms:setVolume(70)
    s:run(0.5)
    assert(s.dv.sets[1] == 70 and s.dv.level == 70, "the device has the level")
    assert(#s.streams == restarts, "no restart")
    assert(s.settings.media_volume_pct == 50, "the device keeps its level; the saved gain stays")
    -- The headset's own buttons.
    s.dv.on_change(25)
    assert(s.shown[#s.shown].pct == 25 and not s.shown[#s.shown].quiet, "a headset change shows")
    s:run(5)
    s:assertSync("3. device volume")
end)

R.case("4. the decode command: unity gain in device mode, the saved gain otherwise", function()
    local function command(mode)
        local s = W.session(book, { settings = { media_volume_pct = 50 } })
        local engine, cmd = s.engine, nil
        engine.current_path, engine.backend_cmd = book.parts[1].path, "ffmpeg"
        engine.commandExists = function() return false end
        engine._newDeviceVolume = function() return fakeDeviceVolume(40) end
        engine._spawnPulseWorker = function(_, c) cmd = c; return true end
        engine:setVolume(50, true)
        if mode == "gain" then engine._volume_mode = "gain" end
        assert(W.MediaEngine._playFfmpegPipe(engine, 1, "headset"))
        engine:closeDeviceVolume()
        return cmd, engine
    end
    local cmd, engine = command()
    assert(engine._volume_mode == "device" and not cmd:find("volume=", 1, true), "device mode: no ffmpeg gain")
    cmd = command("gain")
    assert(cmd:find("volume=0.500", 1, true), "after a failure: the saved gain is back")
end)

R.case("5. device volume failure: back to the decoder gain at the level asked for", function()
    local s = deviceSession(80, 100)
    s:run(3)
    s.dv.fail = true
    local restarts = #s.streams
    s.ms:setVolume(30)
    expectVolume(s, 0.3, 1.5, "the gain takes over")
    assert(s.engine._volume_mode == "gain" and s.dv.closed and #s.streams == restarts + 1, "one restart")
    -- The restart player waits for more presses; the live-speed player changes the gain live.
    assert(s.ms:isVolumeLive() == (s.engine._speed_ctl ~= nil), "live only on the live-speed player")
    s.ms:setVolume(40)
    assert(s.settings.media_volume_pct == 40, "the gain is saved again")
    s:run(8)
    s:assertSync("5. failure")
end)

R.case("6. sleep releases the device volume; a change meanwhile applies at the next Play", function()
    local s = deviceSession(60, 100)
    s:run(3)
    s.ms:pause()
    s.engine._pulse_clock = s.engine._pulse_clock or { path = W.tmp .. "/none", start = 0, last = 0, speed = 1 }
    s.engine:releasePausedPulse()
    assert(s.dv.closed and s.engine._device_volume == nil, "sleep closes it")
    s.ms:setVolume(20)
    assert(s.ms:getVolume() == 20 and s.engine._device_step == -40, "kept as a step for the next spawn")
    local next_dv = fakeDeviceVolume(60)
    s.engine._newDeviceVolume = function() return next_dv end
    s.dv = next_dv
    s.ms:resume()
    s:run(0.5)
    assert(next_dv.sets[1] == 20 and next_dv.level == 20, "applied with the new stream")
    s.ms:stop()
    assert(next_dv.closed, "stop closes it")
end)

R.case("7. headphones gone during a set: still device volume; Play applies the level", function()
    local s = deviceSession(60, 100)
    s:run(3)
    s.ms:pause()
    assert(s.dv.idle == true, "paused: the watcher is idle")
    s.dv.missing = true
    s.ms:setVolume(30)
    s:run(0.5)
    local e = s.engine
    assert(e._volume_mode == "device" and e._device_volume == s.dv and not s.dv.closed, "no fallback to the gain")
    assert(e._device_set_pending and e._device_set_pending.pct == 30 and e._device_set_pending.sink == s.dv.sink
        and s.ms:getVolume() == 30 and s.ms:isVolumeLive(), "the level is kept for this sink")
    s.dv.missing = false
    local sets = #s.dv.sets
    s.ms:resume()
    s:run(0.5)
    assert(s.dv.idle == false, "playing: the watcher wakes")
    assert(#s.dv.sets == sets + 1 and s.dv.sets[#s.dv.sets] == 30 and s.dv.level == 30, "Play applies it")
    assert(e._device_set_pending == nil and e._volume_mode == "device", "applied once, still device volume")
    s:run(5)
    s:assertSync("7. headphones gone")
end)

R.case("8. presses before the device level is known step from the level read; rounding and echoes keep the step", function()
    -- Before the first spawn the player shows the saved 100 %; the device is at 60.
    local s = W.session(book, { settings = { media_volume_pct = 100 } })
    local e = s.engine
    local dv = fakeDeviceVolume(60)
    e._newDeviceVolume = function() return dv end
    e:setVolume(100, true)
    assert(e._volume_mode == nil)
    e:setVolume(90)
    e:setVolume(80)
    e:_attachDeviceVolume("headset")
    s:run(0.5)
    assert(#dv.sets == 1 and dv.sets[1] == 40 and dv.level == 40 and e:getVolume() == 40,
        "two steps down from the 60 read: 40, not 80 (sets " .. tostring(dv.sets[1]) .. ")")
    -- A press while the first read is on its way: the same.
    local s2 = W.session(book, { settings = { media_volume_pct = 100 } })
    local e2, dv2 = s2.engine, fakeDeviceVolume(30)
    e2._newDeviceVolume = function() return dv2 end
    e2:setVolume(100, true)
    e2:_attachDeviceVolume("headset")
    e2:setVolume(90)
    assert(#dv2.sets == 0, "nothing set before the level is known")
    s2:run(0.5)
    assert(dv2.sets[1] == 20 and dv2.level == 20 and e2:getVolume() == 20, "one step down from the 30 read: 20, not 90")
    e2:closeDeviceVolume()
    -- A sink that rounds, and a headset that echoes its own rounded level.
    dv.round = true
    e:setVolume(50)
    s:run(0.5)
    assert(dv.level == 49 and e:getVolume() == 50, "49 read back for 50 shows 50")
    dv.on_change(49)
    assert(e:getVolume() == 50, "the headset's echo right after our set keeps 50")
    dv.on_change(40)
    assert(e:getVolume() == 40, "a real change right after it shows")
    s:run(2.5)
    dv.on_change(41)
    assert(e:getVolume() == 41, "a small change later shows")
    e:closeDeviceVolume()
end)

R.case("9. sleep keeps the newest unacknowledged device write", function()
    local s = deviceSession(60, 100)
    s:run(3)
    s.ms:setVolume(40)
    s.ms:setVolume(30)
    s.ms:pause()
    s.engine:releasePausedPulse()
    assert(s.dv.closed and s.dv.level == 60, "sleep interrupted both writes")

    local next_dv = fakeDeviceVolume(60)
    s.engine._newDeviceVolume = function() return next_dv end
    s.ms:resume()
    s:run(0.5)
    assert(#next_dv.sets == 1 and next_dv.level == 30,
        "retry the newest level on the same sink, once")

    s.ms:setVolume(40)
    s.ms:pause()
    s.engine:releasePausedPulse()
    local other_dv = fakeDeviceVolume(20)
    other_dv.sink = "other_headset"
    s.sink = other_dv.sink
    s.engine._newDeviceVolume = function() return other_dv end
    s.ms:resume()
    s:run(0.5)
    assert(#other_dv.sets == 0 and s.ms:getVolume() == 20,
        "an interrupted write is never replayed on a different sink")
end)

R.case("10. a failed device write keeps its decoder gain for the next part", function()
    local s = deviceSession(80, 100)
    s.ms.playlist_files = s.playlist
    s.ms.current_playlist_idx = 1
    s:run(3)
    s.dv.fail = true
    s.ms:setVolume(30)
    expectVolume(s, 0.3, 1.5, "the gain takes over")
    s:runTo(book.parts[1].duration - 0.2)
    s:run(1.5)
    assert(s.engine.current_path == book.parts[2].path, "the next part started")
    expectVolume(s, 0.3, 1.5, "the next part uses the fallback gain")
    assert(s.settings.media_volume_pct == 30, "save the effective gain when fallback takes over")
end)

R.case("11. Volume Down during the wake read uses the new sink level", function()
    local s = deviceSession(60, 100)
    s:run(3)
    s.ms:pause()
    s.engine:releasePausedPulse()

    local next_dv = fakeDeviceVolume(20)
    s.engine._newDeviceVolume = function() return next_dv end
    s.ms:resume()
    assert(s.bar.volume_pct == 60, "the displayed level is still the old one")
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(0.5)
    assert(#next_dv.sets == 1 and next_dv.level == 10,
        "one step down from the new 20% level (got " .. next_dv.level .. "%)")
end)

R.case("12. a timed-out wake read never writes the stale volume", function()
    for _, failures in ipairs{ 1, 2 } do
        local s = deviceSession(60, 100)
        s:run(3)
        s.ms:pause()
        s.engine:releasePausedPulse()

        local dv = fakeDeviceVolume(20)
        local reads = 0
        function dv:read(done)
            reads = reads + 1
            W.UI:scheduleIn(0.1, function()
                if not self.closed then
                    done(reads > failures and self.level or nil)
                end
            end)
        end
        s.engine._newDeviceVolume = function() return dv end
        s.ms:resume()
        s.ms:setVolume(50)
        s:run(0.5)
        if failures == 1 then
            assert(#dv.sets == 1 and dv.level == 10, "retry applies the step to the actual volume")
        else
            assert(#dv.sets == 0 and dv.level == 20, "two failed reads leave the sink alone")
            s.ms:setVolume(s.bar.volume_pct - 10)
            s:run(0.5)
            assert(#dv.sets == 1 and dv.level == 10, "a new press reads before setting again")
        end
        assert(#s.streams == 2, "setting device volume adds no audio restart")
    end
end)

-- Every press is a relative step applied to a fresh read of the sink it is
-- written to: a level the sink reported earlier, a level kept while the
-- device volume was released, or a write meant for another sink is never
-- written as an absolute level.
local function maxSet(dv)
    local m = -1
    for _, v in ipairs(dv.sets) do if v > m then m = v end end
    return m
end

R.case("13. Volume Down while released after sleep, headset now at 20%", function()
    local s = deviceSession(60, 100)
    s:run(3)
    s.ms:pause()
    s.engine:releasePausedPulse()
    local next_dv = fakeDeviceVolume(20)
    s.engine._newDeviceVolume = function() return next_dv end
    s.ms:setVolume(s.bar.volume_pct - 10)
    s.ms:resume()
    s:run(0.5)
    assert(maxSet(next_dv) <= 20, "Volume Down raised the headset to " .. maxSet(next_dv) .. "%")
    assert(next_dv.level == 10 and s.ms:getVolume() == 10 and s.bar.volume_pct == 10,
        "one step down from the 20% read (got " .. next_dv.level .. "%)")
end)

R.case("14. Volume Down after the headset's own buttons, before the watcher reports", function()
    -- Paused: the watcher is parked and reports nothing.
    local s = deviceSession(60, 100)
    s:run(3)
    s.ms:pause()
    assert(s.dv.idle == true, "paused: the watcher is idle")
    s.dv.level = 20
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(0.5)
    assert(maxSet(s.dv) <= 20 and s.dv.level == 10, "paused: one step down from 20 (got " .. s.dv.level .. "%)")
    assert(s.bar.volume_pct == 10, "the bar shows the level set")
    -- Playing: the watcher has not caught up yet.
    local p = deviceSession(60, 100)
    p:run(3)
    p.dv.level = 25
    p.ms:setVolume(p.bar.volume_pct - 10)
    p:run(0.5)
    assert(maxSet(p.dv) <= 25 and p.dv.level == 15, "playing: one step down from 25 (got " .. p.dv.level .. "%)")
    p:run(3)
    p:assertSync("14. playing")
end)

R.case("15. a write lost to headphones that left is never replayed on their replacement", function()
    local s = deviceSession(60, 100)
    s:run(3)
    s.ms:pause()
    s.dv.missing = true
    s.ms:setVolume(70)
    s:run(0.5)
    -- Different headphones at 20%.
    s.engine:releasePausedPulse()
    local other = fakeDeviceVolume(20)
    other.sink = "other_headset"
    s.sink = other.sink
    s.engine._newDeviceVolume = function() return other end
    s.ms:resume()
    s:run(0.5)
    assert(#other.sets == 0 and other.level == 20, "70% written to the replacement (sets " .. maxSet(other) .. ")")
    assert(s.ms:getVolume() == 20 and s.bar.volume_pct == 20, "the replacement's own level shows")
    -- A press now steps from the replacement's level.
    s.ms:setVolume(s.bar.volume_pct + 10)
    s:run(0.5)
    assert(other.level == 30, "one step up from 20")

    -- Control: the same headphones back at the level they left with get the write.
    local c = deviceSession(60, 100)
    c:run(3)
    c.ms:pause()
    c.dv.missing = true
    c.ms:setVolume(70)
    c:run(0.5)
    c.engine:releasePausedPulse()
    local same = fakeDeviceVolume(60)
    c.engine._newDeviceVolume = function() return same end
    c.ms:resume()
    c:run(0.5)
    assert(#same.sets == 1 and same.level == 70, "the same sink gets the lost 70%")
end)

R.case("16. headphones back on the same sink at a level of their own keep it", function()
    local s = deviceSession(60, 100)
    s:run(3)
    s.ms:pause()
    s.dv.missing = true
    s.ms:setVolume(50)
    s:run(0.5)
    local sets = #s.dv.sets
    -- They come back at 20%, set on the headset while away.
    s.dv.missing = false
    s.dv.level = 20
    s.ms:resume()
    s:run(0.5)
    assert(#s.dv.sets == sets and s.dv.level == 20, "the lost 50% raised the headset (" .. s.dv.level .. "%)")
    assert(s.ms:getVolume() == 20 and s.bar.volume_pct == 20, "their level shows")
end)

R.case("17. a write cut by sleep: replayed only while the sink is still where it was", function()
    local function cut(level_at_wake)
        local s = deviceSession(60, 100)
        s:run(3)
        s.ms:setVolume(40)
        s.ms:setVolume(30)
        -- The fresh read is back and the write of 30% is on its way.
        s:run(0.15)
        assert(s.dv.sets[1] == 30 and s.dv.level == 60, "the write is in flight")
        s.ms:pause()
        s.engine:releasePausedPulse()
        local next_dv = fakeDeviceVolume(level_at_wake)
        s.engine._newDeviceVolume = function() return next_dv end
        s.ms:resume()
        s:run(0.5)
        return next_dv, s
    end
    local dv, s = cut(20)
    assert(#dv.sets == 0 and dv.level == 20 and s.ms:getVolume() == 20,
        "turned down to 20 during sleep: the lost 30% raised it (" .. dv.level .. "%)")
    dv, s = cut(40)
    assert(#dv.sets == 1 and dv.level == 30, "partly applied (40): the rest is applied (" .. dv.level .. "%)")
    dv, s = cut(30)
    assert(#dv.sets == 0 and dv.level == 30 and s.ms:getVolume() == 30, "already applied: nothing to write")
end)

R.case("18. a burst of presses: relative to the sink, never louder, no bounce in the display", function()
    local s = deviceSession(60, 100)
    s:run(3)
    local shown = #s.shown
    s.ms:setVolume(s.bar.volume_pct - 10)
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(0.15)
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(1)
    assert(s.dv.level == 30 and s.bar.volume_pct == 30 and s.ms:getVolume() == 30, "three steps down: 30 (got " .. s.dv.level .. "%)")
    assert(maxSet(s.dv) <= 60, "never above the starting level")
    for i = shown + 1, #s.shown do
        assert(s.shown[i].pct >= 30 and s.shown[i].pct <= 50, "the display bounced to " .. s.shown[i].pct)
    end
    -- Rounding by the sink does not drift the grid.
    s.dv.round = true
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(0.5)
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(0.5)
    assert(s.ms:getVolume() == 10 and s.dv.sets[#s.dv.sets] == 10, "rounded read-backs keep the grid (" .. s.dv.sets[#s.dv.sets] .. ")")
end)

R.case("19. headphones back while playing: the watcher finishes a lost write only at the level it left", function()
    for _, back_at in ipairs{ 60, 20 } do
        local s = deviceSession(60, 100)
        s:run(3)
        s.dv.missing = true
        s.ms:setVolume(s.bar.volume_pct - 10)
        s:run(0.5)
        local sets = #s.dv.sets
        s.dv.missing = false
        s.dv.level = back_at
        s.dv.on_change(back_at)
        s:run(0.5)
        if back_at == 60 then
            assert(#s.dv.sets == sets + 1 and s.dv.level == 50, "back where it left: the 50% is written")
        else
            assert(#s.dv.sets == sets and s.dv.level == 20 and s.ms:getVolume() == 20, "back at 20: kept (" .. s.dv.level .. "%)")
        end
    end
end)

-- The decoder gain and the stream volume are Fern's own level: the bar
-- always shows the level heard, and presses step from it.
R.case("20. fallback to the decoder gain: the bar shows the gain, and Volume Down lowers it", function()
    local s = deviceSession(60, 100)
    s:run(3)
    -- The headset was turned down to 20% before the watcher reported it.
    s.dv.level = 20
    s.dv.fail = true
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(0.5)
    assert(s.engine._volume_mode == "gain" and math.abs(s.engine._volume - 0.1) < 0.001, "the gain took over at 10%")
    assert(s.bar.volume_pct == 10 and s.ms:getVolume() == 10, "the bar shows the gain (" .. s.bar.volume_pct .. "%)")
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(1.5)
    assert(s.engine._volume <= 0.1, "Volume Down raised the gain to " .. s.engine._volume)
    assert(s.engine._volume == 0 and s.bar.volume_pct == 0, "one step down from 10")
end)

R.case("21. stream volume: a replacement stream gets the level shown, with the presses made meanwhile", function()
    -- Paused, seek, Volume Down, Play.
    local s = deviceSession(40, 100, fakeStreamVolume)
    s:run(3)
    assert(s.ms:getVolume() == 40 and s.dv.stream == 40, ("starts at 40 (%s shown, stream %s, %d streams)"):format(s.ms:getVolume(), tostring(s.dv.stream), #s.streams))
    s.ms:pause()
    s:run(0.5)
    s.engine:seek(20, "absolute")
    s:run(1)
    assert(s.dv.stream == nil, "the paused seek released the stream")
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(2)
    assert(s.bar.volume_pct == 30, "the press shows")
    s.ms:resume()
    s:run(2)
    assert(s.dv.stream == 30, "the replacement stream is at " .. tostring(s.dv.stream) .. "%, not 30%")
    assert(s.ms:getVolume() == 30 and s.bar.volume_pct == 30, "30 shows")
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(1)
    assert(s.dv.stream == 20 and s.bar.volume_pct == 20, "the next step goes on from 30")
    -- A seek while playing: the new stream starts at the server's default.
    local p = deviceSession(40, 100, fakeStreamVolume)
    p:run(3)
    p.engine:seek(30, "absolute")
    p:run(2)
    assert(p.dv.stream == 40 and p.bar.volume_pct == 40 and p.ms:getVolume() == 40,
        "after a seek the stream is at " .. tostring(p.dv.stream) .. "% with 40% shown")
end)

R.case("22. a write whose read-back was lost does not undo the headset's next change", function()
    for _, reads_fail in ipairs{ 0, 2 } do
        local s = deviceSession(60, 100)
        s:run(3)
        local set = s.dv.set
        function s.dv:set(pct, done)
            -- The write lands; its read-back is lost.
            return set(self, pct, function(_, actual) done(false, nil) end)
        end
        s.ms:setVolume(s.bar.volume_pct - 10)
        local read, failed = s.dv.read, 0
        if reads_fail > 0 then
            function s.dv:read(done)
                if failed < reads_fail and #self.sets > 0 then
                    failed = failed + 1
                    return W.UI:scheduleIn(0.1, function() done(nil) end)
                end
                return read(self, done)
            end
        end
        s:run(1)
        assert(s.dv.level == 50, "the write landed")
        s.dv.set = set
        local sets = #s.dv.sets
        -- Later, the headset's own + button.
        s.dv.level = 56
        s.dv.on_change(56)
        s:run(1)
        assert(#s.dv.sets == sets and s.dv.level == 56,
            ("reads failed %d: the headset's 56%% was written back to %d%%"):format(reads_fail, s.dv.level))
        assert(s.ms:getVolume() == 56 and s.bar.volume_pct == 56, "the headset's level shows")
    end
end)

R.case("23. stream volume: a lost read-back is read once, never written again", function()
    local s = deviceSession(40, 100, fakeStreamVolume)
    s:run(3)
    local set, read = s.dv.set, s.dv.read
    local reads = 0
    function s.dv:set(pct, done)
        -- The write lands; its read-back is lost.
        return set(self, pct, function() done(false, nil) end)
    end
    function s.dv:read(done)
        reads = reads + 1
        return W.UI:scheduleIn(0.1, function() if not self.closed then done(nil) end end)
    end
    local sets = #s.dv.sets
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(5)
    assert(#s.dv.sets - sets == 1, ("one press, %d writes"):format(#s.dv.sets - sets))
    assert(reads <= 2, ("%d reads after one lost read-back"):format(reads))
    assert(s.dv.stream == 30 and s.bar.volume_pct == 30 and s.ms:getVolume() == 30, "30 shows and is heard")
    assert(not s.engine._device_busy, "the device volume is free for the next press")
    s.dv.set, s.dv.read = set, read
    s.ms:setVolume(s.bar.volume_pct - 10)
    s:run(1)
    assert(s.dv.stream == 20 and s.bar.volume_pct == 20, "the next press goes on from 30")
end)

R.case("24. stream volume after a sleep: the new stream starts at the level held", function()
    local s = deviceSession(40, 100, fakeStreamVolume)
    s:run(3)
    assert(s.ms:getVolume() == 40 and s.dv.stream == 40, "starts at 40")
    s.ms:pause()
    s.engine:releasePausedPulse()
    -- Sleep closed the device volume; the wake makes a new one. It starts
    -- on the sink, which reads 100% but cannot be set, and the new stream
    -- starts at the server's default.
    local woke = fakeStreamVolume(100)
    woke.mode = "sink"
    local stream_read, stream_set = woke.read, woke.set
    function woke:read(done)
        if self.mode == "sink" then
            return W.UI:scheduleIn(0.1, function() if not self.closed then done(100) end end)
        end
        return stream_read(self, done)
    end
    function woke:set(pct, done)
        if self.mode == "sink" then self.mode = "input" end
        return stream_set(self, pct, done)
    end
    s.engine._newDeviceVolume = function() return woke end
    local started
    local spawn = s.engine._playFfmpegPipe
    s.engine._playFfmpegPipe = function(self, gen)
        local r = spawn(self, gen)
        started = self._pulseStartVolume and self:_pulseStartVolume()
        return r
    end
    s.ms:resume()
    s:run(2)
    assert(started == math.floor(0.4 * 65536 + 0.5), "the new stream was started at " .. tostring(started))
    assert(woke.stream == 40, "the stream after the wake is at " .. tostring(woke.stream) .. "%, not 40%")
    assert(s.bar.volume_pct == 40 and s.ms:getVolume() == 40, "40 shows (" .. tostring(s.bar.volume_pct) .. ")")
    for _, shown in ipairs(s.shown) do assert(shown.pct ~= 100, "100% showed after the wake") end
end)

R.finish()
