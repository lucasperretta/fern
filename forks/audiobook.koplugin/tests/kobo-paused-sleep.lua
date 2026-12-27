-- run-host:
-- covers: forks/audiobook.koplugin/main.lua forks/audiobook.koplugin/pausedsleep.lua
-- tier: read-along
-- Sleep after pause on the listening lock screen (pausedsleep.lua):
--   * paused and no headphones or speaker for 5 minutes sleeps the device;
--   * paused 15 minutes sleeps it even while connected, or when it cannot tell;
--   * any play resets both, a reconnect resets the first;
--   * never while narration plays or loads, and nothing at all unless the
--     listening lock screen started the timers;
--   * the wake after that sleep is flagged once (book page, not listening lock screen);
--     a sleep by another path clears the flag;
--   * test-mode timeouts are refused and ignored outside test mode;
--   * main.lua reports play, pause and suspend to it.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check = T.check
T.koreader()
package.loaded.logger.warn = function() end -- the plugin's log

local PS = dofile(T.plugin() .. "/pausedsleep.lua")

-- Fake clock and scheduler.
local clock, tasks, sleeps, test_mode = 0, {}, 0, false
PS.deps.now = function() return clock end
PS.deps.scheduleIn = function(s, fn) tasks[#tasks + 1] = { at = clock + s, fn = fn } end
PS.deps.unschedule = function(fn)
    for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i) end end
end
PS.deps.testModeOn = function() return test_mode end
local on_sleep
PS.deps.suspend = function()
    sleeps = sleeps + 1
    if on_sleep then on_sleep() end
end
local function advance(to)
    while true do
        local next_i
        for i, t in ipairs(tasks) do
            if t.at <= to and (not next_i or t.at < tasks[next_i].at) then next_i = i end
        end
        if not next_i then break end
        local t = table.remove(tasks, next_i)
        clock = t.at
        t.fn()
    end
    clock = to
end

local function engine(state) return { state = state, isPlaying = function(e) return e.state == "playing" end } end
local connected = true
local function newPlugin(state)
    return {
        media_sync = engine(state or "paused"),
        bt_manager = { anyAudioDeviceConnected = function() return connected end },
    }
end

local function reset()
    PS.stop("test")
    PS.setTestTimeouts(nil)
    PS.consumeWake()
    tasks, clock, sleeps, connected, test_mode, on_sleep = {}, 0, 0, true, false, nil
end
-- The plugin's Suspend handler as main.lua runs it.
local function suspendLikeThePlugin() PS.onSuspend() end

-- (b) Paused 15 minutes while connected.
reset()
local p = newPlugin("paused")
PS.start(p)
advance(899)
check(sleeps == 0, "(b) no sleep before 15 minutes")
advance(900)
check(sleeps == 1, "(b) sleeps at 15 minutes while connected, got " .. sleeps)

-- A new loss from minute ten onward cannot shorten the pause. A loss
-- just before then still matters, including a return after minute ten.
for _, case in ipairs{
    { at = 900, reads = 30 },
    { loss = 580, at = 880, reads = 45 },
    { loss = 600, at = 900, reads = 30 },
    { loss = 580, back = 620, at = 900, reads = 32 },
} do
    reset()
    p = newPlugin("paused")
    local reads = 0
    function p.bt_manager:anyAudioDeviceConnected()
        reads = reads + 1
        return not case.loss or clock < case.loss or (case.back and clock >= case.back) or false
    end
    PS.start(p)
    advance(case.at - 1)
    T.eq(sleeps, 0, "no earlier sleep")
    advance(case.at)
    T.eq(sleeps, 1, "sleep at " .. case.at)
    T.eq(reads, case.reads, "route checks, loss at " .. tostring(case.loss))
end

-- The event can arrive between ticks. Keep the earlier deadline down to
-- the second and keep watching for a return right up to that check.
for _, back in ipairs{ false, true } do
    reset()
    p = newPlugin("paused")
    PS.start(p)
    advance(599)
    connected = false
    PS.noteConnection(false)
    advance(898)
    T.eq(sleeps, 0, "still waiting for the disconnect deadline")
    connected = back
    advance(899)
    T.eq(sleeps, back and 0 or 1, "last-second reconnect")
    advance(900)
    T.eq(sleeps, 1, "one sleep")
end

-- (a) Paused, then disconnected: 5 minutes from the disconnect.
reset()
p = newPlugin("paused")
PS.start(p)
advance(100)
connected = false
PS.noteConnection(false)
advance(399)
check(sleeps == 0, "(a) no sleep before 5 minutes disconnected")
advance(400)
check(sleeps == 1, "(a) sleeps 5 minutes after the disconnect, got " .. sleeps)

-- Not knowing whether headphones are connected is not a disconnect: only the 15 minutes count.
for name, answer in pairs({ ["the Bluetooth check fails"] = function() error("no answer") end,
        ["no Bluetooth check"] = false }) do
    reset()
    p = newPlugin("paused")
    p.bt_manager.anyAudioDeviceConnected = answer
    PS.start(p)
    advance(899)
    check(sleeps == 0, name .. ": no sleep before 15 minutes, got " .. sleeps)
    advance(900)
    check(sleeps == 1, name .. ": sleeps at 15 minutes, got " .. sleeps)
end

-- (a) found by polling alone (no event): within one poll of 5 minutes.
reset()
p = newPlugin("paused")
PS.start(p)
advance(30)
connected = false
advance(30 + 300 + PS.POLL)
check(sleeps == 1, "(a) polling finds the disconnect, got " .. sleeps)

-- (a) disconnected while playing: the 5 minutes count from the pause.
reset()
p = newPlugin("playing")
connected = false
PS.start(p)
advance(600)
check(sleeps == 0, "never sleeps while playing, even disconnected")
p.media_sync.state = "paused"
PS.notePlayState(false)
advance(600 + 299)
check(sleeps == 0, "(a) counts from the pause, not from the disconnect")
advance(900)
check(sleeps == 1, "(a) sleeps 5 minutes after the pause, got " .. sleeps)

-- A reconnect resets (a); (b) keeps counting from the pause.
reset()
p = newPlugin("paused")
connected = false
PS.start(p)
advance(250)
connected = true
PS.noteConnection(true)
advance(600)
check(sleeps == 0, "a reconnect resets the 5-minute timer")
advance(899)
check(sleeps == 0, "(b) still waits for 15 minutes after a reconnect")
advance(900)
check(sleeps == 1, "(b) sleeps at 15 minutes after a reconnect, got " .. sleeps)

-- Any play resets both: a short play between two polls (event only).
reset()
p = newPlugin("paused")
connected = false
PS.start(p)
advance(290)
p.media_sync.state = "playing"; PS.notePlayState(true)
advance(295)
p.media_sync.state = "paused"; PS.notePlayState(false)
advance(295 + 299)
check(sleeps == 0, "a play resets the 5-minute timer")
advance(295 + 300)
check(sleeps == 1, "sleeps 5 minutes after the new pause, got " .. sleeps)

-- Play seen by polling resets the 15 minutes too.
reset()
p = newPlugin("paused")
PS.start(p)
advance(800)
p.media_sync.state = "playing"
advance(800 + PS.POLL)
p.media_sync.state = "paused"
advance(1500)
check(sleeps == 0, "a play seen by polling resets the 15-minute timer")
advance(800 + 2 * PS.POLL + 900)
check(sleeps == 1, "sleeps 15 minutes after the polled pause, got " .. sleeps)

-- Never while playing or loading, for hours; text-to-speech controller counts too.
reset()
p = newPlugin("playing")
connected = false
PS.start(p)
advance(3 * 3600)
check(sleeps == 0, "never sleeps while playing")
p.media_sync.state = "loading"
advance(6 * 3600)
check(sleeps == 0, "never sleeps while loading")
p.media_sync.state = "stopped"
p.sync_controller = engine("playing")
advance(9 * 3600)
check(sleeps == 0, "never sleeps while the TTS controller plays")

-- Playing at the last check before the deadline: no sleep.
reset()
p = newPlugin("paused")
PS.start(p)
advance(899)
p.media_sync.state = "playing"
advance(900)
check(sleeps == 0, "playing at the deadline: no sleep")

-- Not started (outside the listening lock screen): nothing runs, events are ignored.
reset()
p = newPlugin("paused")
PS.notePlayState(false)
PS.noteConnection(false)
advance(5 * 3600)
check(sleeps == 0 and #tasks == 0, "not started: no timer and no sleep")

-- Stopped (unlock): nothing more.
reset()
p = newPlugin("paused")
PS.start(p)
advance(600)
PS.stop("unlock")
advance(5 * 3600)
check(sleeps == 0 and #tasks == 0, "stopped: no timer and no sleep")

-- Wake flag: our sleep flags the wake once; before_sleep runs first.
reset()
p = newPlugin("paused")
local order = {}
PS.start(p, { before_sleep = function() order[#order + 1] = "before" end })
on_sleep = function() order[#order + 1] = "sleep"; suspendLikeThePlugin() end
advance(900)
check(order[1] == "before" and order[2] == "sleep", "before_sleep runs right before the sleep")
check(not PS.isActive(), "the timers stop at the sleep")
check(PS.wokeFromTimeout() == true, "wake after the timeout sleep is flagged")
check(PS.consumeWake() == true, "consumeWake returns true once")
check(PS.consumeWake() == false, "consumeWake is cleared after one read")
advance(5 * 3600)
check(sleeps == 1, "no second sleep after the wake, got " .. sleeps)

-- before_sleep may stop the timers itself (the listening lock screen unlocking).
reset()
p = newPlugin("paused")
PS.start(p, { before_sleep = function() PS.stop("unlock before sleep") end })
on_sleep = suspendLikeThePlugin
advance(900)
check(sleeps == 1 and PS.consumeWake() == true, "flag survives a stop in before_sleep")

-- A sleep by another path (power button) stops the timers, no flag.
reset()
p = newPlugin("paused")
PS.start(p)
advance(600)
suspendLikeThePlugin()
check(not PS.isActive(), "another sleep stops the timers")
check(PS.consumeWake() == false, "another sleep leaves no wake flag")
advance(5 * 3600)
check(sleeps == 0, "no timeout sleep after another sleep")

-- A previous timeout flag is cleared by a later sleep by another path.
reset()
p = newPlugin("paused")
PS.start(p)
on_sleep = suspendLikeThePlugin
advance(900)
check(PS.wokeFromTimeout(), "flag set")
on_sleep = nil
suspendLikeThePlugin()
check(not PS.wokeFromTimeout(), "a later sleep by another path clears the flag")

-- No Suspend after the request: try again after RETRY, never while playing.
reset()
p = newPlugin("paused")
PS.start(p)
advance(900)
check(sleeps == 1, "first request")
advance(900 + PS.RETRY)
check(sleeps == 2, "the request is sent again when no Suspend came, got " .. sleeps)
p.media_sync.state = "playing"
advance(900 + 10 * PS.RETRY)
check(sleeps == 2, "no new request once playing")

-- Plugin closed while armed: the timers stop themselves.
reset()
p = newPlugin("paused")
PS.start(p)
p._bt_closed = true
advance(3600)
check(sleeps == 0 and not PS.isActive(), "a closed plugin stops the timers")

-- The hook is installed before a test session starts. Shortening the
-- limit at 700 must still count the loss at 600, before the session.
reset()
local previous = rawget(_G, "FERN_TEST_SESSION")
rawset(_G, "FERN_TEST_SESSION", function() return test_mode end)
p = newPlugin("paused")
PS.start(p)
advance(599)
connected = false
advance(700)
T.eq(PS.status().disconnected_since, 600, "kept the loss before the test session")
test_mode = true
PS.setTestTimeouts{ disconnected = 150 }
advance(749)
T.eq(sleeps, 0, "wait until 150 seconds after the loss")
advance(750)
T.eq(sleeps, 1, "sleep at 750 with the shorter limit")
rawset(_G, "FERN_TEST_SESSION", previous)

-- Test-mode timeouts.
reset()
local ok = pcall(PS.setTestTimeouts, { paused = 60 })
check(not ok, "test timeouts are refused outside test mode")
test_mode = true
local t = PS.setTestTimeouts({ paused = 60, disconnected = 20 })
check(t.paused == 60 and t.disconnected == 20, "test timeouts accepted in test mode")
check(not pcall(PS.setTestTimeouts, { paused = 0 }), "a zero test timeout is refused")
p = newPlugin("paused")
PS.start(p)
advance(60)
check(sleeps == 1, "test paused timeout fires at 60 s, got " .. sleeps)
PS.stop("test")
connected = false
clock = 1000
PS.start(p)
advance(1020)
check(sleeps == 2, "test disconnected timeout fires at 20 s, got " .. sleeps)
PS.stop("test")
test_mode = false   -- test mode ended: the short values are ignored
connected = true
clock = 2000
PS.start(p)
advance(2000 + 899)
check(sleeps == 2, "test timeouts ignored once test mode ends")
check(PS.status().paused_timeout == 900, "status shows the real timeout outside test mode")
advance(2900)
check(sleeps == 3, "real 15 minutes after test mode, got " .. sleeps)

-- main.lua reports play, pause and suspend to it (that it loads it, once: kobo-lock-screen).
reset()
T.module("audiobook_gettext", function(s) return s end)
local App = dofile(T.plugin() .. "/main.lua")
local calls = {}
package.loaded.audiobook_pausedsleep = {
    notePlayState = function(playing) calls[#calls + 1] = playing and "play" or "pause" end,
    onSuspend = function() calls[#calls + 1] = "suspend" end,
}
local plugin = setmetatable({}, { __index = App })
pcall(App.notifyAudioPlaying, plugin)
pcall(App.notifyAudioPaused, plugin)
pcall(App.onSuspend, plugin)
check(calls[1] == "play", "notifyAudioPlaying reports play")
check(calls[2] == "pause", "notifyAudioPaused reports pause")
check(calls[3] == "suspend", "onSuspend reports the sleep first")
-- An error in it goes no further: play and pause are still forgotten as a wake's request, and the sleep goes on.
local function boom() error("boom") end
package.loaded.audiobook_pausedsleep = { notePlayState = boom, onSuspend = boom }
for _, name in ipairs{ "notifyAudioPlaying", "notifyAudioPaused" } do
    local ok, err = pcall(App[name], setmetatable({ _ensureBtMediaControl = function() end }, { __index = App }))
    check(ok, name .. " with an error in pausedsleep.lua: " .. tostring(err))
end
plugin = setmetatable({ _closeHeadphonePicker = function(self) self.closed_picker = true end }, { __index = App })
local ok, err = pcall(App.onSuspend, plugin)
check(ok and plugin._bt_suspended and plugin.closed_picker, "onSuspend goes on after an error in pausedsleep.lua: " .. tostring(err))
T.finish()
