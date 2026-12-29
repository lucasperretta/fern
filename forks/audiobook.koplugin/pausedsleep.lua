--[[--
Real sleep after a long pause while the listening lock screen is up.

The listening lock screen keeps the Kobo awake (it blocks the automatic sleep) so the
player stays usable with the light off. These timers are then the only way
to a real sleep:

  * narration paused and no headphones or speaker connected for 5 minutes;
  * narration paused for 15 minutes, connected or not.

Any play resets both; a reconnect resets the first. Nothing happens while
narration plays or loads. The sleep is the plugin's existing full sleep
path, UIManager:suspend() (the Suspend event, sleep screen and frontlight,
as the power button and the sleep timer's "suspend device" use).

The timers run only between start() and stop(), which the listening lock screen
calls. Outside the listening lock screen they do nothing, so KOReader's own automatic
sleep keeps working as before.

For the listening lock screen:
  PausedSleep.start(plugin, { before_sleep = fn })  -- on lock
  PausedSleep.stop(reason)                          -- on unlock
  PausedSleep.consumeWake()  -- on Resume: true once when this wake follows
                             -- the paused-timeout sleep (show the book page)
  PausedSleep.wokeFromTimeout()  -- the same, without clearing it

The plugin calls notePlayState(playing) when narration starts or pauses and
onSuspend() from its Suspend handler. Bluetooth code may call
noteConnection(connected) when it sees a change; the timers also poll.

Test mode only: setTestTimeouts{ paused = s, disconnected = s } shortens the
two timeouts for a device check. It is refused, and ignored at each check,
unless a test-mode session is on, and it is never saved.
--]]

local logger = require("logger")

local PausedSleep = {
    DISCONNECTED_TIMEOUT = 5 * 60,
    PAUSED_TIMEOUT = 15 * 60,
    -- How often the state is read while the timers run. A pause, a short
    -- play or a disconnect between two reads is caught by the events below.
    POLL = 20,
    -- If the sleep request did not reach the Suspend handler, try again.
    RETRY = 60,
}

-- Overridable for host tests.
PausedSleep.deps = {
    now = function()
        local time = require("ui/time")
        return time.to_s(time.now())
    end,
    scheduleIn = function(seconds, fn) require("ui/uimanager"):scheduleIn(seconds, fn) end,
    unschedule = function(fn) require("ui/uimanager"):unschedule(fn) end,
    suspend = function() require("ui/uimanager"):suspend() end,
    testModeOn = function()
        -- Set only by Fern's test-mode patch, which release builds leave out.
        local on = rawget(_G, "FERN_TEST_SESSION")
        return type(on) == "function" and on() == true
    end,
}

local state = {
    active = false,
    plugin = nil,
    before_sleep = nil,
    paused_since = nil,
    disconnected_since = nil,
    fired_at = nil,
    sleeping = false,  -- our sleep request is on its way to the Suspend handler
    woke = false,      -- the last sleep was ours; the next wake reads it
    test = nil,
}

local function now() return PausedSleep.deps.now() end

local function timeouts()
    local test = state.test
    if test and PausedSleep.deps.testModeOn() then
        return test.paused or PausedSleep.PAUSED_TIMEOUT,
            test.disconnected or PausedSleep.DISCONNECTED_TIMEOUT
    end
    return PausedSleep.PAUSED_TIMEOUT, PausedSleep.DISCONNECTED_TIMEOUT
end

local function busy(engine)
    if not engine then return false end
    if engine.isPlaying then
        local ok, playing = pcall(engine.isPlaying, engine)
        if ok and playing then return true end
    end
    -- Starting or seeking counts as playing: a sleep must never cut in.
    return engine.state == "playing" or engine.state == "loading"
end

--- Narration plays or is about to.
local function narrationActive(plugin)
    return busy(plugin.media_sync) or busy(plugin.sync_controller)
end

--- true connected, false disconnected, nil unknown (only the 15 minutes apply).
local function outputConnected(plugin)
    local bt = plugin.bt_manager
    if not (bt and bt.anyAudioDeviceConnected) then return nil end
    -- The installed manager can distinguish an empty list from a
    -- failed output query. Its ordinary playback check collapses both.
    if bt.readAlongPulseSink and bt.supportsAutoReadAlongBluetooth then
        local supported, native = pcall(bt.supportsAutoReadAlongBluetooth, bt)
        if not supported then return nil end
        if native then
            local capture = {}
            -- Keep the manager's sink selection and one query per link.
            -- Only this read needs a third outcome when BlueZ is silent.
            local reader = setmetatable({}, { __index = bt })
            function reader:isConnected(address, ms)
                local live = plugin:_pausedLink(address, ms)
                if live == nil then capture.unknown = true end
                return live
            end
            local ok, sink = pcall(bt.readAlongPulseSink, reader, nil, false, capture)
            if not ok or capture.short_query == "error" or not sink and capture.unknown then return nil end
            return sink ~= nil
        end
    end
    local ok, up = pcall(bt.anyAudioDeviceConnected, bt)
    if not ok or up == nil then return nil end
    return up and true or false
end

local tick

local function schedule(seconds)
    PausedSleep.deps.unschedule(tick)
    if state.active then
        PausedSleep.deps.scheduleIn(math.max(1, seconds), tick)
    end
end

local function fire(t)
    local plugin = state.plugin
    -- Last look right before sleeping.
    if narrationActive(plugin) then return false end
    state.fired_at = t
    state.sleeping = true
    state.woke = true
    logger.warn("Audiobook: paused while locked, sleeping the device",
        state.disconnected_since and "(no headphones)" or "(paused)")
    if state.before_sleep then
        local ok, err = pcall(state.before_sleep)
        if not ok then logger.warn("Audiobook: paused-sleep before_sleep failed:", err) end
    end
    local ok, err = pcall(PausedSleep.deps.suspend)
    if not ok then
        logger.warn("Audiobook: paused-sleep suspend failed:", err)
        state.sleeping = false
        state.woke = false
    end
    return true
end

function tick()
    if not state.active then return end
    local plugin = state.plugin
    if not plugin or plugin._bt_closed then
        PausedSleep.stop("plugin closed")
        return
    end
    local t = now()
    if narrationActive(plugin) then
        state.paused_since, state.disconnected_since, state.fired_at = nil, nil, nil
        schedule(PausedSleep.POLL)
        return
    end
    -- Already asleep or going to sleep by another path.
    if plugin._bt_suspended then
        schedule(PausedSleep.POLL)
        return
    end
    state.paused_since = state.paused_since or t
    local paused_limit, disconnected_limit = timeouts()
    local deadline = state.paused_since + paused_limit
    -- Save battery once a new disconnect cannot bring sleep forward.
    -- Keep checking an earlier loss for a return. With the test hook
    -- installed a session can start and shorten limits during this pause.
    if state.test or type(rawget(_G, "FERN_TEST_SESSION")) == "function"
            or state.disconnected_since or t + disconnected_limit < deadline then
        if outputConnected(plugin) == false then
            state.disconnected_since = state.disconnected_since or t
        else
            state.disconnected_since = nil
        end
    end
    if state.fired_at then
        -- A request was sent and no Suspend came: send it again later.
        if t - state.fired_at >= PausedSleep.RETRY then
            state.fired_at = nil
        else
            schedule(PausedSleep.RETRY - (t - state.fired_at))
            return
        end
    end
    if state.disconnected_since then
        deadline = math.min(deadline, state.disconnected_since + disconnected_limit)
    end
    if t >= deadline and fire(t) then
        schedule(PausedSleep.RETRY)
        return
    end
    schedule(math.min(PausedSleep.POLL, deadline - t))
end

--- Arm the timers (the listening lock screen locks). Restarting resets them.
-- @param plugin the audiobook plugin instance
-- @param opts { before_sleep = function } run right before the sleep request
function PausedSleep.start(plugin, opts)
    state.active = true
    state.plugin = plugin
    state.before_sleep = opts and opts.before_sleep or nil
    state.paused_since, state.disconnected_since, state.fired_at = nil, nil, nil
    state.sleeping = false
    state.woke = false
    logger.info("Audiobook: paused-sleep timers on")
    tick()
end

--- Disarm the timers (the listening lock screen unlocks or closes).
function PausedSleep.stop(reason)
    if not state.active then return end
    state.active = false
    PausedSleep.deps.unschedule(tick)
    state.plugin, state.before_sleep = nil, nil
    state.paused_since, state.disconnected_since, state.fired_at = nil, nil, nil
    logger.info("Audiobook: paused-sleep timers off", reason or "")
end

function PausedSleep.isActive() return state.active end

--- Narration started playing (true: both timers start over) or paused
-- (false: the pause counts from now, not from the next poll).
function PausedSleep.notePlayState(playing)
    if not state.active then return end
    if playing then
        state.paused_since, state.disconnected_since, state.fired_at = nil, nil, nil
        schedule(PausedSleep.POLL)
    else
        tick()
    end
end

--- The headphones or speaker connected (true) or disconnected (false).
function PausedSleep.noteConnection(connected)
    if not state.active then return end
    if connected then
        state.disconnected_since = nil
        schedule(PausedSleep.POLL)
    else
        -- Read now, so the 5 minutes count from the disconnect.
        tick()
    end
end

--- The plugin's Suspend handler: the device goes to sleep, by these timers
-- or another path. Either way the timers stop; only our own sleep leaves
-- the wake flag set.
function PausedSleep.onSuspend()
    state.woke = state.sleeping
    state.sleeping = false
    PausedSleep.stop("suspend")
end

--- True when the device last slept because of these timers. Cleared by
-- consumeWake(), the next start() or a sleep by another path.
function PausedSleep.wokeFromTimeout() return state.woke end

function PausedSleep.consumeWake()
    local woke = state.woke
    state.woke = false
    return woke
end

--- Test mode only: shorter timeouts for a device check. nil clears them.
-- @param t { paused = seconds, disconnected = seconds } or nil
function PausedSleep.setTestTimeouts(t)
    if t ~= nil then
        if not PausedSleep.deps.testModeOn() then
            error("paused-sleep test timeouts work only in test mode", 2)
        end
        for _, key in ipairs{ "paused", "disconnected" } do
            local v = t[key]
            if v ~= nil and (type(v) ~= "number" or v < 1) then
                error("paused-sleep test timeout " .. key .. " must be a number of seconds", 2)
            end
        end
    end
    state.test = t
    if state.active then tick() end
    local paused, disconnected = timeouts()
    return { paused = paused, disconnected = disconnected }
end

--- For tests and the device check: the current state.
function PausedSleep.status()
    local paused, disconnected = timeouts()
    return {
        active = state.active,
        paused_since = state.paused_since,
        disconnected_since = state.disconnected_since,
        woke = state.woke,
        paused_timeout = paused,
        disconnected_timeout = disconnected,
    }
end

return PausedSleep
