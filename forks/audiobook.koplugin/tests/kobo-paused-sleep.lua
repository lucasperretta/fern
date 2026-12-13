-- Real sleep after a long pause on the listening lock screen (pausedsleep.lua):
--   * paused and no headphones or speaker for 5 minutes sleeps the device;
--   * paused 15 minutes sleeps it even while connected;
--   * any play resets both, a reconnect resets the first;
--   * never while narration plays or loads, and nothing at all unless the
--     lock screen started the timers;
--   * the wake after that sleep is flagged once (book page, not lock screen);
--     a sleep by another path clears the flag;
--   * test-mode timeouts are refused and ignored outside test mode;
--   * main.lua loads the module and reports play, pause and suspend to it.
-- Usage: luajit tests/kobo-paused-sleep.lua <audiobook.koplugin>
local root = assert(arg[1]) .. "/"
local noop = function() end
package.loaded.logger = setmetatable({}, { __index = function() return noop end })

local PS = dofile(root .. "pausedsleep.lua")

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

local failures = 0
local function check(cond, msg)
    if not cond then failures = failures + 1; io.stderr:write("FAIL: " .. msg .. "\n") end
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

-- Never while playing or loading, for hours; TTS controller counts too.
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

-- Not started (outside the lock screen): nothing runs, events are ignored.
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

-- before_sleep may stop the timers itself (the lock screen unlocking).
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

-- main.lua: loads the module once, and reports play, pause and suspend.
reset()
local main_src = assert(io.open(root .. "main.lua")):read("*a")
check(main_src:find('try_dofile(_utils_dir .. "pausedsleep.lua")', 1, true),
    "main.lua loads pausedsleep.lua")
check(main_src:find('package.loaded["audiobook_pausedsleep"] = try_dofile', 1, true),
    "main.lua registers the module for the lock screen")

local UI = { scheduleIn = noop, unschedule = noop, nextTick = noop, setDirty = noop }
package.loaded.device = { isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end }
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, o) return o end }
package.loaded["ui/uimanager"] = UI
local App = dofile(root .. "main.lua")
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
package.loaded.audiobook_pausedsleep = nil

if failures > 0 then
    io.stderr:write(failures .. " failure(s)\n")
    os.exit(1)
end
print("kobo-paused-sleep: all checks passed")
