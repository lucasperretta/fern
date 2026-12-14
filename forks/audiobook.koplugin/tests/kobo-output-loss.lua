-- The active Bluetooth output going away and coming back (Kobo PulseAudio path):
-- a drop while playing pauses at what was heard on this stream minus the
-- rewind, once BlueZ confirms the device is gone; a move to another connected
-- output, a profile move, a failed BlueZ query, a drop while paused and a
-- non-Bluetooth output change nothing; the return keeps playback paused and
-- re-attaches the speaker's own buttons, which then act exactly once per
-- press, also after a power cycle the watch never saw. No D-Bus query waits on
-- the UI thread.
-- Run: luajit tests/kobo-output-loss.lua "$PWD"
local root = assert(arg[1], "pass the plugin directory")
local noop = function() end
local ffi = require("ffi")

-- ── A clock and a task queue for UIManager ───────────────────────────
local now, queue, seq = 0, {}, 0
local function schedule(delay, fn)
    seq = seq + 1
    queue[#queue + 1] = { at = now + (delay or 0), seq = seq, fn = fn }
    return fn
end
local function advance(seconds)
    local stop = now + seconds
    while true do
        table.sort(queue, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.seq < b.seq end)
        local task = queue[1]
        if not task or task.at > stop then break end
        table.remove(queue, 1)
        now = math.max(now, task.at)
        task.fn()
    end
    now = stop
end
local UI = { event_handlers = {} }
function UI:scheduleIn(delay, fn) return schedule(delay, fn) end
function UI:nextTick(fn) return schedule(0, fn) end
function UI:unschedule(fn) for i = #queue, 1, -1 do if queue[i].fn == fn then table.remove(queue, i) end end end
function UI:getTime() return now end
UI.setDirty, UI.show, UI.close = noop, noop, noop

-- KOReader's Input as far as media buttons need it (frontend/device/input.lua):
-- open refuses a path already in opened_devices; close clears the entry on
-- success or ENODEV. `live[path]` is the input device a held fd reads from.
local Input = { event_map = {}, event_map_adapter = {}, opened_devices = {}, opens = 0, live = {} }
function Input:isEvKeyPress(ev) return ev.value == 1 end
-- The kernel's input nodes: { path, id, name, uniq }.
local nodes = {}
local hide_ids, close_fails = false, false
local function nodeAt(path) for _, n in ipairs(nodes) do if n.path == path then return n end end end
function Input:open(path)
    if self.opened_devices[path] then return nil end
    local n = assert(nodeAt(path), "opened a missing node " .. path)
    self.opens = self.opens + 1
    self.opened_devices[path] = self.opens
    self.live[path] = n.id
    return self.opens
end
function Input:close(path)
    if close_fails then return end
    if self.opened_devices[path] then self.opened_devices[path] = nil; self.live[path] = nil end
end
local function resetInput() Input.opened_devices, Input.live, Input.opens = {}, {}, 0 end

local Device = {
    input = Input,
    isKobo = function() return true end,
    isAndroid = function() return false end,
    isKindle = function() return false end,
    screen = { scaleBySize = function(_, n) return n end, getHeight = function() return 1680 end },
}
local signs, connections = {}, {}
package.loaded.kobo_status_sign = { show = function(s) signs[#signs + 1] = s.text end }
package.loaded.audiobook_pausedsleep = { noteConnection = function(c) connections[#connections + 1] = c end }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/time"] = { to_ms = function(v) return v * 1000 end, s = function(v) return v end,
    now = function() return now end }
package.loaded["logger"] = setmetatable({}, { __index = function() return noop end })
package.loaded["device"] = Device
for _, k in ipairs({ "ui/event", "ui/geometry", "ui/widget/infomessage" }) do package.loaded[k] = {} end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, t) return t end }
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s) return s end }
local real_dofile = dofile
dofile = function(path)
    if path:match("/utils.lua$") then return {} end
    return real_dofile(path)
end

local Engine = dofile(root .. "/mediaengine.lua")
local Sync = dofile(root .. "/mediasync.lua")
local Plugin = dofile(root .. "/main.lua")
local BtUI = dofile(root .. "/btui.lua")
local Media = dofile(root .. "/btmediacontrol.lua")

-- The speaker, another speaker and a headset, as BlueZ reports them.
local SPEAKER, OTHER, HEADSET = "AA:00:00:00:00:01", "AA:00:00:00:00:02", "AA:00:00:00:00:03"
local SINK = "bluez_sink.AA_00_00_00_00_01.a2dp_sink"
local OTHER_SINK = "bluez_sink.AA_00_00_00_00_02.a2dp_sink"
local UNKNOWN = "unknown" -- a BlueZ query that failed or timed out
local connected = {}
local bt = { isConnected = function() error("the watch never asks BlueZ on the UI thread") end }

-- BlueZ answers in the background, a moment later.
local real_query = BtUI.queryConnected
local queries = 0
BtUI.queryConnected = function(_, address, on_result)
    queries = queries + 1
    local up = connected[address] == true
    if connected[address] == UNKNOWN then up = nil end
    schedule(0.05, function() on_result(up) end)
    return true
end

-- Media buttons: the node lookups read the fake kernel list.
Media._listInputNodes = function()
    local out = {}
    for _, n in ipairs(nodes) do
        out[#out + 1] = { path = n.path, name = n.name, uniq = n.uniq, id = not hide_ids and n.id or nil }
    end
    return out
end
Media._findAvrcpEvdevDevice = function()
    for _, n in ipairs(nodes) do if n.name:find("AVRCP", 1, true) then return n.path, n.name end end
end
Media._startDbusPolling = noop

local dir = os.tmpname()
os.remove(dir)
assert(os.execute("mkdir -p '" .. dir .. "'"))

local log, highlights, settings = {}, {}, {}
local current_sync
local function session(opts)
    opts = opts or {}
    for k in pairs(log) do log[k] = nil end
    for k in pairs(highlights) do highlights[k] = nil end
    for k in pairs(signs) do signs[k] = nil end
    for k in pairs(connections) do connections[k] = nil end
    queue = {}
    pcall(Media.stop)
    local engine = Engine:new{}
    engine.backend = engine.BACKENDS.FFMPEG_PIPE
    engine._isKindle = function() return false end
    engine._kindleNeedsPipelineRestartOnResume = engine._isKindle
    engine.current_duration = 3600
    engine.is_playing = true
    engine._pulse_sink = opts.sink or SINK
    seq = seq + 1
    engine._pulse_clock = engine:_newPulseClock(dir .. "/clock-" .. seq, opts.start or 100)
    os.remove(engine._pulse_clock.path)
    local sync = setmetatable({ state = Sync.STATE.PLAYING, _chain_generation = 0, media_engine = engine,
        _current_sentence_idx = 1 }, { __index = Sync })
    -- Sentences of 5 s: what the highlight shows.
    sync._findSentenceAtTime = function(_, t) return math.floor(t / 5) + 1 end
    sync._updateHighlightAtTime = function(s, t)
        highlights[#highlights + 1] = t
        s._current_sentence_idx = math.floor(t / 5) + 1
    end
    sync._publishPlayState, sync._refreshPlaybackTimeUi = noop, noop
    local plugin = setmetatable({ _init_ok = true, media_sync = sync, bt_ui = BtUI, bt_manager = bt },
        { __index = Plugin })
    function plugin:getSetting(k, d) if settings[k] == nil then return d end return settings[k] end
    function plugin:resumeReadAlong()
        log[#log + 1] = "resume"
        self.media_sync.state = Sync.STATE.PLAYING
        self.media_sync.media_engine.is_paused = false
    end
    sync.plugin = plugin
    engine.plugin = plugin
    if opts.paused then
        engine.is_paused, engine._paused_position = true, opts.paused
        sync.state = Sync.STATE.PAUSED
    end
    current_sync = sync
    BtUI.watchActiveOutput(plugin, engine) -- as each PulseAudio stream start does
    return engine, sync, plugin
end
-- paplay --verbose: a time line every 50 ms ("\r"-ended), route lines ("\n").
local function paplay(engine, from, to, moved_to)
    local f = assert(io.open(engine._pulse_clock.path, "ab"))
    local t = from
    while t <= to + 1e-9 do
        f:write(string.format("Time: %.3f sec; Latency: 105000 usec.        \r", t))
        t = t + 0.05
    end
    if moved_to then f:write("Stream moved to device " .. moved_to .. " (0, not suspended).\n") end
    f:close()
end
local function logLine(engine, line)
    local f = assert(io.open(engine._pulse_clock.path, "ab"))
    f:write(line .. "\n")
    f:close()
end
-- Narration reads the position 20 times a second while playing.
local function play(seconds)
    for _ = 1, math.floor(seconds * 20 + 0.5) do
        if current_sync.state == Sync.STATE.PLAYING then current_sync.media_engine:getPosition() end
        advance(0.05)
    end
end
local function near(a, b, eps) return math.abs(a - b) < (eps or 1e-6) end
local function playingStill(sync, engine, what)
    assert(sync.state == Sync.STATE.PLAYING and not engine._output_lost, what)
end
local rewind = Engine.OUTPUT_LOSS_REWIND_S
assert(rewind >= 2 and rewind <= 3, "rewind about 2-3 s")

-- ── 1. Disconnect while playing: paused at heard - rewind ────────────
local engine, sync, plugin = session()
connected[SPEAKER], connected[OTHER] = true, true
paplay(engine, 0, 10)
assert(near(engine:getPosition(), 110), "plays at 110: " .. engine:getPosition())
-- The speaker goes off: PulseAudio moves the stream to its null sink and
-- paplay's clock keeps running, though nothing is heard after 110.
connected[SPEAKER] = false
paplay(engine, 10, 10, "auto_null")
paplay(engine, 10.05, 12)
local real_popen, popens = io.popen, 0
io.popen = function(...) popens = popens + 1; return real_popen(...) end
engine:getPosition()
advance(0.2) -- BlueZ answers "gone"
io.popen = real_popen
assert(popens == 0, "no child process waited on between the drop and the pause: " .. popens)
assert(sync.state == Sync.STATE.PAUSED, "paused after the drop")
assert(near(engine._paused_position, 110 - rewind) and near(engine._seek_offset, 110 - rewind),
    "pause mark at heard - rewind: " .. tostring(engine._paused_position))
assert(engine._pulse_seek_paused and not engine._pulse_clock, "stream released: Play restarts at the mark")
assert(near(engine:getPosition(), 110 - rewind), "position stays at the mark")
assert(near(highlights[#highlights], 110 - rewind) and sync._current_sentence_idx == 22,
    "highlight on the paused sentence")
assert(#signs == 0 and connections[#connections] == false, "the connection state changes without a separate sign")

-- ── 2. Reconnect: stays paused; the speaker's buttons re-attached once ─
resetInput()
nodes = { { path = "/dev/input/event4", id = "input4", name = "Speaker (AVRCP)" } }
Media.start(plugin)
assert(Input.opens == 1 and plugin._bt_media_control == Media, "buttons attached at play")
-- The speaker's power-off removed the node; KOReader's input loop dropped the
-- dead fd ("No such device") but still lists the path as open.
nodes = {}
Input.live["/dev/input/event4"] = nil
advance(12)
assert(sync.state == Sync.STATE.PAUSED and #log == 0, "still paused while the speaker is off")
connected[SPEAKER] = true
nodes = { { path = "/dev/input/event4", id = "input5", name = "Speaker (AVRCP)" } }
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.1)
assert(sync.state == Sync.STATE.PAUSED and #log == 0, "reconnect keeps playback paused")
assert(near(engine._paused_position, 110 - rewind), "the mark is kept")
assert(#signs == 0 and connections[#connections] == true, "the returning connection needs no separate sign")
assert(Input.opens == 2 and Input.live["/dev/input/event4"] == "input5", "new node opened once")
-- Presses reach Fern only through a live fd on the node now at the path.
local KEY_PLAYCD = 200
local function press(path)
    local n = nodeAt(path)
    if not (n and Input.live[path] == n.id) then return end
    local name = Input.event_map[KEY_PLAYCD]
    local adapter = name and Input.event_map_adapter[name]
    for _, value in ipairs({ 1, 0 }) do
        local out = adapter and adapter({ type = 1, code = KEY_PLAYCD, value = value })
        if out then UI.event_handlers[out](out) end
    end
end
function plugin:pauseReadAlong()
    log[#log + 1] = "pause"
    self.media_sync.state = Sync.STATE.PAUSED
end
press("/dev/input/event4")
assert(table.concat(log, ",") == "resume", "speaker play resumes once: " .. table.concat(log, ","))
press("/dev/input/event4")
assert(table.concat(log, ",") == "resume,pause", "speaker pause pauses once")
-- Re-attaching again (another reconnect report, a track start, the watch's
-- checks) opens nothing twice and each press still acts once.
BtUI.reattachMediaButtons(plugin, SPEAKER)
Media.start(plugin)
advance(BtUI.OUTPUT_PAUSED_POLL_S * 2)
assert(Input.opens == 2, "no second listener")
press("/dev/input/event4")
assert(table.concat(log, ",") == "resume,pause,resume", "one action per press")
-- A track start alone recovers a remade node.
nodes[1].id = "input6"; Input.live["/dev/input/event4"] = nil
Media.start(plugin)
assert(Input.opens == 3 and Input.live["/dev/input/event4"] == "input6", "track start reopens the new node")
-- A node that appears a moment after the link: retried until it is there.
nodes = {}; Input.live["/dev/input/event4"] = nil
assert(Media.reattach(plugin, SPEAKER))
advance(Media.REATTACH_DELAY_S)
nodes = { { path = "/dev/input/event5", id = "input7", name = "Speaker (AVRCP)" } }
advance(Media.REATTACH_DELAY_S * 2)
assert(Input.opens == 4 and Input.live["/dev/input/event5"] == "input7", "late node attached")
assert(not Input.opened_devices["/dev/input/event4"], "old path forgotten")

-- ── 3. Reconnects the watch never saw (review 5) ─────────────────────
-- Paused, the speaker goes off and on between two checks: same path, new node.
engine, sync, plugin = session{ paused = 50 }
connected[SPEAKER] = true
resetInput()
nodes = { { path = "/dev/input/event4", id = "input10", name = "Speaker (AVRCP)" } }
Media.start(plugin)
assert(Input.opens == 1)
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.5)
nodes[1].id = "input11"; Input.live["/dev/input/event4"] = nil -- a 2-second power cycle
advance(BtUI.OUTPUT_PAUSED_POLL_S)
assert(Input.opens == 2 and Input.live["/dev/input/event4"] == "input11", "power cycle between checks")
-- Long after the pause (past the old 10-minute watch).
advance(11 * 60)
nodes[1].id = "input12"; Input.live["/dev/input/event4"] = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S)
assert(Input.opens == 3 and Input.live["/dev/input/event4"] == "input12", "reconnect after 11 minutes")
assert(sync.state == Sync.STATE.PAUSED and #log == 0, "paused all along")
-- A sleep: the release closed the node; the wake's new node is opened.
plugin._bt_suspended = true
Media.releaseDevice()
nodes[1].id = "input13"
advance(BtUI.OUTPUT_PAUSED_POLL_S * 3)
assert(Input.opens == 3, "nothing opened while asleep")
plugin._bt_suspended = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.1)
assert(Input.opens == 4 and Input.live["/dev/input/event4"] == "input13", "node opened after the wake")
-- A stream on a non-Bluetooth output retires the watch.
engine._pulse_sink = "alsa_output.platform-speaker.analog-stereo"
engine._pulse_clock = engine:_newPulseClock(dir .. "/clock-wired", 50)
assert(not BtUI.watchActiveOutput(plugin, engine) and not plugin._output_watch, "watch retired")

-- ── 4. The returning device's own node (review 6, 7) ─────────────────
engine, sync, plugin = session{ paused = 50 }
connected[SPEAKER], connected[HEADSET] = true, true
resetInput()
nodes = { { path = "/dev/input/event4", id = "input20", name = "Speaker (AVRCP)" } }
Media.start(plugin) -- learns the speaker's node name
assert(Input.live["/dev/input/event4"] == "input20")
-- The speaker goes off; a headset connects with a lower node; the speaker returns.
nodes = { { path = "/dev/input/event3", id = "input21", name = "Headset (AVRCP)" } }
Input.live["/dev/input/event4"] = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S)
assert(not Input.opened_devices["/dev/input/event3"], "another device's node is not the speaker's")
assert(Media.reattach(plugin, SPEAKER))
table.insert(nodes, { path = "/dev/input/event5", id = "input22", name = "Speaker (AVRCP)" })
advance(Media.REATTACH_DELAY_S + 0.1)
assert(Input.live["/dev/input/event5"] == "input22" and not Input.opened_devices["/dev/input/event3"],
    "the speaker's own node opened")
-- An identity unknown when the node was opened is never taken for the same.
engine, sync, plugin = session{ paused = 50 }
resetInput()
nodes = { { path = "/dev/input/event4", id = "input30", name = "Speaker (AVRCP)" } }
hide_ids = true
Media.start(plugin)
hide_ids = false
assert(Input.opens == 1 and Media._avrcp_identity == nil)
nodes[1].id = "input31"; Input.live["/dev/input/event4"] = nil
advance(BtUI.OUTPUT_POLL_S + 0.1) -- the first check
assert(Input.opens == 2 and Input.live["/dev/input/event4"] == "input31", "unknown identity reopened")
-- A dead fd whose close fails does not block the new node.
close_fails = true
nodes[1].id = "input32"; Input.live["/dev/input/event4"] = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S)
close_fails = false
assert(Input.opens == 3 and Input.live["/dev/input/event4"] == "input32", "dead fd dropped")
-- A live node whose close fails stays owned (no second listener elsewhere).
close_fails = true
table.insert(nodes, 1, { path = "/dev/input/event2", id = "input33", name = "Speaker (AVRCP)" })
Media.reattach(plugin, SPEAKER)
close_fails = false
assert(Input.opens == 3 and Media._avrcp_evdev_path == "/dev/input/event4", "live node kept")

-- ── 4b. A node KOReader opened at startup is taken over ──────────────
-- Fern started with the headset linked: KOReader's input layer opened the
-- node itself. The plugin closes that entry and opens its own.
engine, sync, plugin = session{ paused = 50 }
connected[SPEAKER] = true
resetInput()
Media.stop()
nodes = { { path = "/dev/input/event4", id = "input50", name = "Speaker (AVRCP)" } }
Input:open("/dev/input/event4") -- KOReader's own open
Media.start(plugin)
assert(Input.opens == 2 and Media._evdev_opened_by_us and Input.live["/dev/input/event4"] == "input50",
    "KOReader's live node taken over")
-- The sleep cycle removed KOReader's node before the plugin attached: its
-- input loop dropped the dead fd but still lists the path. The headset's new
-- node at that path is opened, not taken for "already opened".
Media.stop()
resetInput()
nodes = { { path = "/dev/input/event4", id = "input51", name = "Speaker (AVRCP)" } }
Input:open("/dev/input/event4")
nodes[1].id = "input52"; Input.live["/dev/input/event4"] = nil
Media.start(plugin)
assert(Input.opens == 2 and Input.live["/dev/input/event4"] == "input52", "dead KOReader entry replaced")
-- After the take-over, the plugin's own sleep and wake handling applies.
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.5)
plugin._bt_suspended = true
Media.releaseDevice()
nodes[1].id = "input53"
advance(BtUI.OUTPUT_PAUSED_POLL_S * 3)
assert(Input.opens == 2, "nothing opened while asleep")
plugin._bt_suspended = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.1)
assert(Input.opens == 3 and Input.live["/dev/input/event4"] == "input53", "node reopened after the wake")
-- A KOReader node whose close fails stays in use (no second listener).
Media.stop()
resetInput()
nodes = { { path = "/dev/input/event4", id = "input54", name = "Speaker (AVRCP)" } }
Input:open("/dev/input/event4")
close_fails = true
Media.start(plugin)
close_fails = false
assert(Input.opens == 1 and not Media._evdev_opened_by_us and Media._avrcp_evdev_path == "/dev/input/event4",
    "an unclosable KOReader node is kept")
Media.stop()

-- ── 5. Retries end at a release, a sleep, a stop (review 8) ──────────
engine, sync, plugin = session{ paused = 50 }
plugin._output_watch = nil -- only re-attach retries could open a node here
resetInput()
nodes = {}
Media.start(plugin)
assert(Media.reattach(plugin, SPEAKER))
Media.releaseDevice()
nodes = { { path = "/dev/input/event4", id = "input39", name = "Speaker (AVRCP)" } }
advance(Media.REATTACH_DELAY_S * Media.REATTACH_TRIES)
assert(Input.opens == 0, "a release ends the retries")
nodes = {}
assert(Media.reattach(plugin, SPEAKER))
plugin._bt_suspended = true
nodes = { { path = "/dev/input/event4", id = "input40", name = "Speaker (AVRCP)" } }
advance(Media.REATTACH_DELAY_S * Media.REATTACH_TRIES)
assert(Input.opens == 0, "no reopen after the release, while asleep")
plugin._bt_suspended = nil
nodes = {}
assert(Media.reattach(plugin, SPEAKER))
Media.stop()
Media.start(plugin) -- no node yet: nothing opened
nodes = { { path = "/dev/input/event4", id = "input41", name = "Speaker (AVRCP)" } }
plugin._output_watch = nil -- only the old retry could open it now
advance(Media.REATTACH_DELAY_S * Media.REATTACH_TRIES)
assert(Input.opens == 0, "a stopped re-attach does not run after a restart")
assert(not Media.reattach({}, SPEAKER), "another plugin's re-attach is refused")
Media.stop()

-- ── 6. Disconnect while paused: no change ────────────────────────────
engine, sync, plugin = session{ paused = 50 }
connected[SPEAKER] = true
paplay(engine, 0, 1, "auto_null")
connected[SPEAKER] = false
assert(near(engine:getPosition(), 50), "paused position kept")
assert(not engine:_outputLost(55, "test"), "no loss while paused")
advance(30)
assert(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 50), "paused stays as it was")
assert(engine._pulse_clock and not engine._pulse_seek_paused, "paused stream untouched")
assert(#highlights == 0 and #log == 0, "no highlight move, no resume")

-- ── 7. Moves that are no loss (review 1) ─────────────────────────────
-- Another device drops, and a move back onto the same sink.
engine, sync, plugin = session()
connected[SPEAKER], connected[OTHER] = true, true
paplay(engine, 0, 5)
connected[OTHER] = false
paplay(engine, 5, 5, SINK)
paplay(engine, 5.05, 30)
play(25)
playingStill(sync, engine, "another device dropping changes nothing")
assert(near(engine:getPosition(), 130), "clock runs on")
-- The user moves the stream to another connected speaker.
engine, sync, plugin = session()
connected[SPEAKER], connected[OTHER] = true, true
paplay(engine, 0, 5, OTHER_SINK)
paplay(engine, 5.05, 20)
play(15)
playingStill(sync, engine, "a move to a connected speaker is no loss")
assert(engine:activeBluetoothAddress() == OTHER and plugin._output_watch.address == OTHER,
    "the watch follows the stream to the other speaker")
-- The first speaker going off now changes nothing either.
connected[SPEAKER] = false
paplay(engine, 20.05, 30)
play(10)
playingStill(sync, engine, "the speaker left behind may go")
-- An initial routing move (before any time line) with the speaker connected.
engine, sync, plugin = session()
connected[SPEAKER], connected[OTHER] = true, true
logLine(engine, "Connected to device " .. SINK .. " (index: 1, suspended: no).")
logLine(engine, "Stream moved to device " .. OTHER_SINK .. " (2, not suspended).")
paplay(engine, 0, 10)
play(10)
playingStill(sync, engine, "an initial routing move is no loss")
-- A profile move on the same speaker: no BlueZ question at all.
engine, sync, plugin = session()
connected[SPEAKER] = true
queries = 0
paplay(engine, 0, 2, "bluez_sink.AA_00_00_00_00_01.headset_head_unit")
paplay(engine, 2.05, 4)
engine:getPosition()
advance(0.5)
playingStill(sync, engine, "a profile move is no loss")
assert(queries == 0 and engine:activeBluetoothAddress() == SPEAKER, "same device")

-- ── 8. A failed BlueZ query is no answer (review 3) ──────────────────
engine, sync, plugin = session()
connected[SPEAKER] = UNKNOWN
paplay(engine, 0, 30)
play(30)
playingStill(sync, engine, "failed queries do not pause")
-- A move to another real sink with BlueZ not answering: no pause.
paplay(engine, 30, 30, OTHER_SINK)
paplay(engine, 30.05, 45)
play(15)
playingStill(sync, engine, "a move with no answer does not pause")
-- The answer comes: gone. Paused where the move was heard.
connected[SPEAKER] = false
play(BtUI.OUTPUT_POLL_S + 0.5)
assert(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 130 - rewind),
    "paused at the move once BlueZ answers: " .. tostring(engine._paused_position))

-- ── 9. No move logged: what this stream heard (review 2) ─────────────
-- paplay writes its clock as it plays; `drop_at` (stream time) turns the
-- speaker off; `stall` stops the clock there.
local function stream(engine, from, seconds, drop_at, stall)
    local T = from
    for _ = 1, math.floor(seconds * 20 + 0.5) do
        if not engine._pulse_clock then return end -- paused and released
        if drop_at and T >= drop_at - 1e-9 then connected[SPEAKER] = false end
        if not (stall and drop_at and T > drop_at + 1e-9) then paplay(engine, T, T) end
        if current_sync.state == Sync.STATE.PLAYING then current_sync.media_engine:getPosition() end
        advance(0.05)
        T = T + 0.05
    end
end
local confirm = BtUI.OUTPUT_POLL_S + BtUI.OUTPUT_RECHECK_S + 0.5
-- Before the first check, the clock running on into nothing.
engine, sync, plugin = session()
connected[SPEAKER] = true
stream(engine, 0, confirm, 4.9)
assert(sync.state == Sync.STATE.PAUSED, "link loss pauses")
assert(near(engine._paused_position, 100 - rewind), "this stream's start, never 0: "
    .. tostring(engine._paused_position))
-- The clock stops with the sound: exactly what was heard.
engine, sync, plugin = session()
connected[SPEAKER] = true
stream(engine, 0, confirm, 4.9, true)
assert(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 104.9 - rewind),
    "stopped clock: heard " .. tostring(engine._paused_position))
-- A new track on the same speaker: never the old track's position.
engine, sync, plugin = session()
connected[SPEAKER] = true
stream(engine, 0, 37) -- samples near 137 on the first track
assert(engine._pulse_clock.connected_pos > 130)
engine._pulse_clock = engine:_newPulseClock(dir .. "/clock-track2", 10)
BtUI.watchActiveOutput(plugin, engine)
stream(engine, 0, confirm, 3)
assert(sync.state == Sync.STATE.PAUSED, "paused in the new track")
assert(engine._paused_position >= 10 - rewind - 1e-6 and engine._paused_position <= 13 - rewind + 1e-6,
    "the new track's position: " .. tostring(engine._paused_position))
-- In one steady stream: the last check heard with the device connected.
engine, sync, plugin = session()
connected[SPEAKER] = true
stream(engine, 0, BtUI.OUTPUT_POLL_S * 2 + 0.2) -- checks at 5 and 10
local sampled = engine._pulse_clock.connected_pos
assert(sampled and sampled > 109, "sampled at the second check")
stream(engine, 10.2, confirm, 12)
assert(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, sampled - rewind),
    "the last connected sample: " .. tostring(engine._paused_position))

-- ── 10. A live-speed landing before the move (review 9) ──────────────
engine, sync, plugin = session()
connected[SPEAKER] = true
engine:_startLiveClock(engine._pulse_clock)
-- 2x sent; ffmpeg reports it landed at media 105, read with the move.
local landing = { pts = 5, speed = 2, n = 1 }
engine._speed_ctl = { waiting = 1, poll = function(self) self.landed = { landing } end }
paplay(engine, 0, 10)
connected[SPEAKER] = false
paplay(engine, 10, 10, "auto_null")
engine:getPosition()
advance(0.2)
engine._speed_ctl = nil
assert(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 115 - rewind),
    "the landing counts: " .. tostring(engine._paused_position))

-- ── 11. A long stall: the move in a large unread stretch (minor 3) ───
engine, sync, plugin = session()
connected[SPEAKER] = true
paplay(engine, 0, 1)
engine:getPosition()
paplay(engine, 1.05, 400, "auto_null") -- over 16 KiB of time lines
paplay(engine, 400.05, 420)
connected[SPEAKER] = false
engine:getPosition()
advance(0.2)
assert(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 500 - rewind),
    "move found after a stall: " .. tostring(engine._paused_position))

-- ── 12. Not a Bluetooth output: unaffected ───────────────────────────
engine, sync, plugin = session{ sink = "alsa_output.platform-speaker.analog-stereo" }
assert(not plugin._output_watch, "no watch on a wired or built-in output")
paplay(engine, 0, 3, "auto_null")
paplay(engine, 3.05, 6)
assert(near(engine:getPosition(), 106), "keeps playing")
advance(10)
playingStill(sync, engine, "no pause")

-- ── 13. Status to the headset: in the background, latest only (minor 2) ─
local lookups, sets = {}, {}
Media._bt_ui = { runInBackground = function(_, _, cb) lookups[#lookups + 1] = cb; return true end }
local real_execute = os.execute
os.execute = function(cmd)
    if cmd:find("MediaTransport1", 1, true) then sets[#sets + 1] = cmd; return 0 end
    return real_execute(cmd)
end
local function reply(path)
    return 'object path "/org/bluez/hci0/dev_AA_00_00_00_00_01"\n   string "org.bluez.Device1"\n'
        .. 'object path "' .. path .. '"\n   string "org.bluez.MediaTransport1"\n'
end
popens = 0
io.popen = function(...) popens = popens + 1; return real_popen(...) end
Media._last_sent_status = nil
Media.sendPlaybackStatus("paused")
Media.sendPlaybackStatus("playing")
io.popen = real_popen
assert(popens == 0 and #lookups == 2, "no lookup waits on the UI thread")
lookups[1](reply("/org/bluez/hci0/dev_AA_00_00_00_00_01/fd0"))
assert(#sets == 0, "a status already replaced is not sent")
lookups[2](reply("/org/bluez/hci0/dev_AA_00_00_00_00_01/fd0"))
assert(#sets == 1 and sets[1]:find('"active"', 1, true) and sets[1]:find("/fd0 ", 1, true), "latest sent")
-- The speaker reconnects within 30 s with a new transport: no stale cache.
Media.sendPlaybackStatus("paused")
lookups[3](reply("/org/bluez/hci0/dev_AA_00_00_00_00_01/fd1"))
assert(#sets == 2 and sets[2]:find("/fd1 ", 1, true), "the new transport")
os.execute = real_execute
Media._bt_ui = nil

-- ── 14. The background runner and the real BlueZ query (review 4) ────
-- A fake dbus-send first on PATH; its answer is read from a file.
local bin = dir .. "/bin"
assert(os.execute("mkdir -p '" .. bin .. "'"))
local mode_file = dir .. "/mode"
local f = assert(io.open(bin .. "/dbus-send", "w"))
f:write("#!/bin/sh\nmode=$(cat '" .. mode_file .. "')\n"
    .. "case $mode in\n"
    .. "  true) echo '   variant       boolean true' ;;\n"
    .. "  false) echo '   variant       boolean false' ;;\n"
    .. "  hang) exec sleep 31 ;;\n"
    .. "  *) echo 'Error org.freedesktop.DBus.Error.NoReply: Did not receive a reply'; exit 1 ;;\n"
    .. "esac\n")
f:close()
assert(os.execute("chmod +x '" .. bin .. "/dbus-send'"))
ffi.cdef("int setenv(const char *name, const char *value, int overwrite);")
ffi.C.setenv("PATH", bin .. ":" .. os.getenv("PATH"), 1)
-- The query runner uses KOReader's process groups, as pairing does.
ffi.cdef[[
int fork(void);
int getpid(void);
int dup2(int, int);
int fileno(void *);
int setpgid(int, int);
int execl(const char *, const char *, ...);
void _exit(int);
int waitpid(int, int *, int);
int kill(int, int);
]]
local util = package.loaded["ffi/util"]
function util.runInSubProcess(fn)
    local pid = ffi.C.fork()
    if pid == 0 then fn(); ffi.C._exit(0) end
    assert(pid > 0)
    return pid
end
function util.isSubProcessDone(pid) return ffi.C.waitpid(pid, nil, 1) ~= 0 end
local function ask(mode)
    local m = assert(io.open(mode_file, "w")); m:write(mode); m:close()
    local answer, done = "pending", false
    local wall0 = os.time()
    local t0 = os.clock()
    real_query(plugin, SPEAKER, function(up) answer, done = up, true end)
    assert(os.clock() - t0 < 0.5, "the query returns at once")
    for _ = 1, 80 do
        if done then break end
        advance(0.1)
        real_execute("sleep 0.1")
    end
    assert(done, "answered or killed in time (" .. mode .. ")")
    assert(os.time() - wall0 <= 7, "bounded by the deadline")
    return answer
end
assert(ask("true") == true, "connected")
assert(ask("false") == false, "disconnected")
assert(ask("fail") == nil, "a failed query is no answer")
assert(ask("hang") == nil, "a hung query is killed: no answer")
real_execute("sleep 0.3")
advance(3)
local h = real_popen("ls '" .. dir .. "' | grep -c koreader-btq")
local left = h:read("*a"); h:close()
assert(tonumber(left) == 0, "no files left: " .. left)
h = real_popen("ps -A -o command | grep -c '^sleep 31$'")
local ps = h:read("*a"); h:close()
assert(tonumber(ps) == 0, "the hung query was killed")

os.execute("rm -rf '" .. dir .. "'")
print("kobo-output-loss: ok")
