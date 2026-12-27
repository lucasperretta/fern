-- run-host:
-- covers: forks/audiobook.koplugin/btmediacontrol.lua forks/audiobook.koplugin/btnames.lua
-- covers: forks/audiobook.koplugin/btui.lua forks/audiobook.koplugin/main.lua
-- covers: forks/audiobook.koplugin/mediaengine.lua forks/audiobook.koplugin/mediasync.lua
-- covers: forks/audiobook.koplugin/utils.lua
-- tier: read-along
-- The headphones or speaker in use going away and coming back. A drop while playing pauses at what was heard on this
-- stream less the rewind, once BlueZ confirms that the device is gone. A move to another connected device, another
-- sound profile, a query without an answer, a drop while paused and an output without Bluetooth change nothing. The
-- return keeps playback paused and takes up the speaker's own buttons, which then act once per press, also after a
-- power cycle nobody saw. No query waits on the UI thread. The last part asks a real background query.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local Children = T.use("children")
T.use("dialogs").plain()
require("logger").warn = function() end
local UI = k.ui.manager
local root, dir = T.plugin(), T.folder()
local function noop() end
UI.event_handlers = {}
local function schedule(delay, fn) UI:scheduleIn(delay, fn) end
local function advance(seconds)
    k.ui.advance(seconds)
    k.ui.tick() -- as KOReader's loop, which notes the time at every event
end

-- KOReader's Input as far as media buttons need it (frontend/device/input.lua): open refuses a path already in
-- opened_devices; close clears the entry on success or ENODEV. live[path] is the node a held file reads from.
local Input = k.device.input
Input.event_map, Input.event_map_adapter, Input.opened_devices, Input.opens, Input.live = {}, {}, {}, 0, {}
function Input:isEvKeyPress(ev) return ev.value == 1 end
local nodes = {} -- the kernel's input nodes: { path, id, name, uniq }
local hide_ids, close_fails = false, false
local function nodeAt(path) for _, n in ipairs(nodes) do if n.path == path then return n end end end
function Input:open(path)
    if self.opened_devices[path] then return nil end
    local n = nodeAt(path) or error("opened a missing node " .. path)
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

local signs, connections = {}, {}
T.module("kobo_status_sign", { show = function(s) signs[#signs + 1] = s.text end })
T.module("audiobook_pausedsleep", { noteConnection = function(c) connections[#connections + 1] = c end })
T.module("audiobook_gettext", function(text) return text end)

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

-- Use both input lists before replacing the lookups for the watch tests.
do
    local lfs = require("libs/libkoreader-lfs")
    local dir, open, popen = lfs.dir, io.open, io.popen
    local names, list, shells, scans = {}, "", 0, 0
    local function file(text)
        if text then return { read = function() return text end, close = noop } end
    end
    lfs.dir = function(path)
        assert(path == "/sys/class/input")
        scans = scans + 1
        return ("event2 event0 event1 event10 input3"):gmatch("%S+")
    end
    io.open = function(path, mode)
        if path == Media.INPUT_DEVICES then return file(list) end
        local event = path:match("^/sys/class/input/(event%d+)/device/name$")
        if event then return file(names[event] and names[event]:match("[^\n]*")) end
        return open(path, mode)
    end
    -- Mirror the two old commands over the same files for a before/after run.
    io.popen = function(command)
        shells = shells + 1
        if command:find("/proc/bus/input/devices", 1, true) then return file(list) end
        scans = scans + 1
        local rows = {}
        for event, name in pairs(names) do rows[#rows + 1] = "/sys/class/input/" .. event .. " " .. name end
        table.sort(rows)
        return file(table.concat(rows))
    end
    local actions = 0
    local listener = { media_sync = { state = "playing" },
        pauseReadAlong = function() actions = actions + 1 end }
    Media.start(listener)
    advance(3599)
    eq(scans, 601, "startup and six-second discovery for one hour")
    eq(Input.opens, 0, "no node before the late input")
    eq(shells, 0, "no shell per scan")
    list = 'N: Name="Consumer Control"\nS: Sysfs=/devices/input/input9\nH: Handlers=kbd event7\n\n'
    nodes = { { path = "/dev/input/event7", id = "input9", name = "Consumer Control" } }
    advance(1)
    eq(Input.live["/dev/input/event7"], "input9", "late input in the kernel list alone")
    eq(Media._avrcp_identity, "input9", "identity of the opened node")
    advance(12)
    eq(scans, 602, "discovery stopped after the late input")
    eq(Input.opens, 1, "opened once")
    local handler = Input.event_map_adapter[Input.event_map[164]]
    for _, value in ipairs{ 1, 2, 0 } do
        local event = handler({ type = 1, code = 164, value = value })
        if event then UI.event_handlers[event](event) end
    end
    eq(actions, 1, "one press on the new device")
    Media.stop()
    resetInput()
    nodes = {}
    -- A read fails during a scheduled scan. Discovery must still run at
    -- the next six-second slot and attach the headphones exactly once.
    local scanDir, scanOpen = lfs.dir, io.open
    for _, fault in ipairs{ "directory", "name", "kernel list" } do
        list = ""
        Media.start(listener)
        local failed, closed = 0, 0
        local function fail()
            failed = failed + 1
            error("device disappeared")
        end
        if fault == "directory" then
            lfs.dir = function() return fail end
        else
            local target = fault == "name" and "/sys/class/input/event1/device/name" or Media.INPUT_DEVICES
            io.open = function(path, mode)
                if path ~= target then return scanOpen(path, mode) end
                return { read = fail, close = function() closed = closed + 1 end }
            end
        end
        local ok = pcall(advance, 6)
        lfs.dir, io.open = scanDir, scanOpen
        check(ok and failed == 1, "scan survived a failed read of " .. fault)
        if fault ~= "directory" then eq(closed, 1, "closed after failed read of " .. fault) end
        names = { event1 = "Headset (AVRCP)\n" }
        nodes = { { path = "/dev/input/event1", id = "input8", name = "Headset (AVRCP)" } }
        list = 'N: Name="Headset (AVRCP)"\nS: Sysfs=/devices/input/input8\nH: Handlers=event1\n\n'
        advance(5.9)
        eq(Input.opens, 0, "no early retry after " .. fault)
        advance(0.1)
        eq(Input.live["/dev/input/event1"], "input8", "next scan after " .. fault)
        eq(Input.opens, 1, "opened once after " .. fault)
        Media.stop()
        resetInput()
        nodes, names = {}, {}
    end
    names = { event1 = "AVRCP\n", event2 = "Two (AVRCP)\n", event10 = "Ten (AVRCP)\n" }
    eq(Media._findAvrcpEvdevDevice(), "/dev/input/event10", "first specific name in shell order")
    names.event2, names.event10 = "AVRCP\n", nil
    eq(Media._findAvrcpEvdevDevice(), "/dev/input/event2", "last generic before the kernel list")
    names = {}
    list = 'N: Name="Remote"\nH: Handlers=kbd event5\nB: KEY=0 0 0 0 0 10\n'
    eq(Media._findAvrcpEvdevDevice(), "/dev/input/event5", "existing key bitmap match")
    lfs.dir = function() error("no directory") end
    eq(Media._findAvrcpEvdevDevice(), "/dev/input/event5", "kernel list without sysfs")
    list = nil
    eq(Media._findAvrcpEvdevDevice(), nil, "both lists unavailable")
    eq(shells, 0, "no shell on a hit or unreadable input lists")
    lfs.dir, io.open, io.popen = dir, open, popen
    k.ui.reset()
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

local log, highlights, settings = {}, {}, {}
local current_sync
local clocks = 0 -- one file for each stream
local function session(opts)
    opts = opts or {}
    for k in pairs(log) do log[k] = nil end
    for k in pairs(highlights) do highlights[k] = nil end
    for k in pairs(signs) do signs[k] = nil end
    for k in pairs(connections) do connections[k] = nil end
    k.ui.reset()
    pcall(Media.stop)
    local engine = Engine:new{}
    engine.backend = engine.BACKENDS.FFMPEG_PIPE
    engine._isKindle = function() return false end
    engine._kindleNeedsPipelineRestartOnResume = engine._isKindle
    engine.current_duration = 3600
    engine.is_playing = true
    engine._pulse_sink = opts.sink or SINK
    clocks = clocks + 1
    engine._pulse_clock = engine:_newPulseClock(dir .. "/clock-" .. clocks, opts.start or 100)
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
    check(sync.state == Sync.STATE.PLAYING and not engine._output_lost, what)
end
local rewind = Engine.OUTPUT_LOSS_REWIND_S
check(rewind >= 2 and rewind <= 3, "rewind about 2-3 s")

-- ── Disconnect while playing: paused at heard - rewind ──
local engine, sync, plugin = session()
connected[SPEAKER], connected[OTHER] = true, true
paplay(engine, 0, 10)
check(near(engine:getPosition(), 110), "plays at 110: " .. engine:getPosition())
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
eq(popens, 0, "no child process waited on between the drop and the pause: " .. popens)
eq(sync.state, Sync.STATE.PAUSED, "paused after the drop")
check(near(engine._paused_position, 110 - rewind) and near(engine._seek_offset, 110 - rewind),
    "pause mark at heard - rewind: " .. tostring(engine._paused_position))
check(engine._pulse_seek_paused and not engine._pulse_clock, "stream released: Play restarts at the mark")
check(near(engine:getPosition(), 110 - rewind), "position stays at the mark")
check(near(highlights[#highlights], 110 - rewind) and sync._current_sentence_idx == 22, "highlight on the paused sentence")
check(#signs == 0 and connections[#connections] == false, "the connection state changes without a separate sign")

-- ── Reconnect: stays paused; the speaker's buttons re-attached once ──
resetInput()
nodes = { { path = "/dev/input/event4", id = "input4", name = "Speaker (AVRCP)" } }
Media.start(plugin)
check(Input.opens == 1 and plugin._bt_media_control == Media, "buttons attached at play")
-- The speaker's power-off removed the node; KOReader's input loop dropped the
-- dead fd ("No such device") but still lists the path as open.
nodes = {}
Input.live["/dev/input/event4"] = nil
advance(12)
check(sync.state == Sync.STATE.PAUSED and #log == 0, "still paused while the speaker is off")
connected[SPEAKER] = true
nodes = { { path = "/dev/input/event4", id = "input5", name = "Speaker (AVRCP)" } }
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.1)
check(sync.state == Sync.STATE.PAUSED and #log == 0, "reconnect keeps playback paused")
check(near(engine._paused_position, 110 - rewind), "the mark is kept")
check(#signs == 0 and connections[#connections] == true, "the returning connection needs no separate sign")
check(Input.opens == 2 and Input.live["/dev/input/event4"] == "input5", "new node opened once")
-- Presses reach Fern only through a live fd on the node now at the path.
local KEY_PLAYCD, KEY_STOPCD, KEY_PLAY, KEY_PAUSE = 200, 166, 207, 119
local function press(path, key)
    key = key or KEY_PLAYCD
    local n = nodeAt(path)
    if not (n and Input.live[path] == n.id) then return end
    local name = Input.event_map[key]
    local adapter = name and Input.event_map_adapter[name]
    for _, value in ipairs({ 1, 0 }) do
        local out = adapter and adapter({ type = 1, code = key, value = value })
        if out then UI.event_handlers[out](out) end
    end
end
function plugin:pauseReadAlong()
    log[#log + 1] = "pause"
    self.media_sync.state = Sync.STATE.PAUSED
end
press("/dev/input/event4")
eq(table.concat(log, ","), "resume", "speaker play resumes once: " .. table.concat(log, ","))
press("/dev/input/event4")
eq(table.concat(log, ","), "resume,pause", "speaker pause pauses once")
-- Re-attaching again (another reconnect report, a track start, the watch's
-- checks) opens nothing twice and each press still acts once.
BtUI.reattachMediaButtons(plugin, SPEAKER)
Media.start(plugin)
advance(BtUI.OUTPUT_PAUSED_POLL_S * 2)
eq(Input.opens, 2, "no second listener")
press("/dev/input/event4")
eq(table.concat(log, ","), "resume,pause,resume", "one action per press")
-- Some speakers send the plain Pause and Play keys, or Stop, from the same button: each press is one step too.
for i, key in ipairs({ KEY_PAUSE, KEY_PLAY, KEY_STOPCD, KEY_STOPCD }) do
    press("/dev/input/event4", key)
    eq(#log, 3 + i, "key " .. key .. " does one thing")
    eq(log[#log], i % 2 == 1 and "pause" or "resume", "key " .. key .. " pauses what plays and resumes what is paused")
end
-- A track start alone recovers a remade node.
nodes[1].id = "input6"; Input.live["/dev/input/event4"] = nil
Media.start(plugin)
check(Input.opens == 3 and Input.live["/dev/input/event4"] == "input6", "track start reopens the new node")
-- A node that appears a moment after the link: retried until it is there.
nodes = {}; Input.live["/dev/input/event4"] = nil
check(Media.reattach(plugin, SPEAKER), "the buttons are looked for again")
advance(Media.REATTACH_DELAY_S)
nodes = { { path = "/dev/input/event5", id = "input7", name = "Speaker (AVRCP)" } }
advance(Media.REATTACH_DELAY_S * 2)
check(Input.opens == 4 and Input.live["/dev/input/event5"] == "input7", "late node attached")
check(not Input.opened_devices["/dev/input/event4"], "old path forgotten")

-- ── Reconnects the watch never saw ──
-- Paused, the speaker goes off and on between two checks: same path, new node.
engine, sync, plugin = session{ paused = 50 }
connected[SPEAKER] = true
resetInput()
nodes = { { path = "/dev/input/event4", id = "input10", name = "Speaker (AVRCP)" } }
Media.start(plugin)
eq(Input.opens, 1, "the node is opened at play")
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.5)
nodes[1].id = "input11"; Input.live["/dev/input/event4"] = nil -- a 2-second power cycle
advance(BtUI.OUTPUT_PAUSED_POLL_S)
check(Input.opens == 2 and Input.live["/dev/input/event4"] == "input11", "power cycle between checks")
-- Long after the pause (past the old 10-minute watch).
advance(11 * 60)
nodes[1].id = "input12"; Input.live["/dev/input/event4"] = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S)
check(Input.opens == 3 and Input.live["/dev/input/event4"] == "input12", "reconnect after 11 minutes")
check(sync.state == Sync.STATE.PAUSED and #log == 0, "paused all along")
-- A sleep: the release closed the node; the wake's new node is opened.
plugin._bt_suspended = true
Media.releaseDevice()
nodes[1].id = "input13"
advance(BtUI.OUTPUT_PAUSED_POLL_S * 3)
eq(Input.opens, 3, "nothing opened while asleep")
plugin._bt_suspended = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.1)
check(Input.opens == 4 and Input.live["/dev/input/event4"] == "input13", "node opened after the wake")
-- A stream on a non-Bluetooth output retires the watch.
engine._pulse_sink = "alsa_output.platform-speaker.analog-stereo"
engine._pulse_clock = engine:_newPulseClock(dir .. "/clock-wired", 50)
check(not BtUI.watchActiveOutput(plugin, engine) and not plugin._output_watch, "watch retired")

-- ── The returning device's own node ──
engine, sync, plugin = session{ paused = 50 }
connected[SPEAKER], connected[HEADSET] = true, true
resetInput()
nodes = { { path = "/dev/input/event4", id = "input20", name = "Speaker (AVRCP)" } }
Media.start(plugin) -- learns the speaker's node name
eq(Input.live["/dev/input/event4"], "input20", "the speaker's node is opened")
-- The speaker goes off; a headset connects with a lower node; the speaker returns.
nodes = { { path = "/dev/input/event3", id = "input21", name = "Headset (AVRCP)" } }
Input.live["/dev/input/event4"] = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S)
check(not Input.opened_devices["/dev/input/event3"], "another device's node is not the speaker's")
check(Media.reattach(plugin, SPEAKER), "the buttons are looked for again")
table.insert(nodes, { path = "/dev/input/event5", id = "input22", name = "Speaker (AVRCP)" })
advance(Media.REATTACH_DELAY_S + 0.1)
check(Input.live["/dev/input/event5"] == "input22" and not Input.opened_devices["/dev/input/event3"],
    "the speaker's own node opened")
-- An identity unknown when the node was opened is never taken for the same.
engine, sync, plugin = session{ paused = 50 }
resetInput()
nodes = { { path = "/dev/input/event4", id = "input30", name = "Speaker (AVRCP)" } }
hide_ids = true
Media.start(plugin)
hide_ids = false
check(Input.opens == 1 and Media._avrcp_identity == nil, "opened, with nothing to know it by")
nodes[1].id = "input31"; Input.live["/dev/input/event4"] = nil
advance(BtUI.OUTPUT_POLL_S + 0.1) -- the first check
check(Input.opens == 2 and Input.live["/dev/input/event4"] == "input31", "unknown identity reopened")
-- A dead fd whose close fails does not block the new node.
close_fails = true
nodes[1].id = "input32"; Input.live["/dev/input/event4"] = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S)
close_fails = false
check(Input.opens == 3 and Input.live["/dev/input/event4"] == "input32", "dead fd dropped")
-- A live node whose close fails stays owned (no second listener elsewhere).
close_fails = true
table.insert(nodes, 1, { path = "/dev/input/event2", id = "input33", name = "Speaker (AVRCP)" })
Media.reattach(plugin, SPEAKER)
close_fails = false
check(Input.opens == 3 and Media._avrcp_evdev_path == "/dev/input/event4", "live node kept")

-- ── A node KOReader opened at startup is taken over ──
-- Fern started with the headset linked: KOReader's input layer opened the
-- node itself. The plugin closes that entry and opens its own.
engine, sync, plugin = session{ paused = 50 }
connected[SPEAKER] = true
resetInput()
Media.stop()
nodes = { { path = "/dev/input/event4", id = "input50", name = "Speaker (AVRCP)" } }
Input:open("/dev/input/event4") -- KOReader's own open
Media.start(plugin)
check(Input.opens == 2 and Media._evdev_opened_by_us and Input.live["/dev/input/event4"] == "input50",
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
check(Input.opens == 2 and Input.live["/dev/input/event4"] == "input52", "dead KOReader entry replaced")
-- After the take-over, the plugin's own sleep and wake handling applies.
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.5)
plugin._bt_suspended = true
Media.releaseDevice()
nodes[1].id = "input53"
advance(BtUI.OUTPUT_PAUSED_POLL_S * 3)
eq(Input.opens, 2, "nothing opened while asleep")
plugin._bt_suspended = nil
advance(BtUI.OUTPUT_PAUSED_POLL_S + 0.1)
check(Input.opens == 3 and Input.live["/dev/input/event4"] == "input53", "node reopened after the wake")
-- A KOReader node whose close fails stays in use (no second listener).
Media.stop()
resetInput()
nodes = { { path = "/dev/input/event4", id = "input54", name = "Speaker (AVRCP)" } }
Input:open("/dev/input/event4")
close_fails = true
Media.start(plugin)
close_fails = false
check(Input.opens == 1 and not Media._evdev_opened_by_us and Media._avrcp_evdev_path == "/dev/input/event4",
    "an unclosable KOReader node is kept")
Media.stop()

-- ── Retries end at a release, a sleep, a stop ──
engine, sync, plugin = session{ paused = 50 }
plugin._output_watch = nil -- only re-attach retries could open a node here
resetInput()
nodes = {}
Media.start(plugin)
check(Media.reattach(plugin, SPEAKER), "the buttons are looked for again")
Media.releaseDevice()
nodes = { { path = "/dev/input/event4", id = "input39", name = "Speaker (AVRCP)" } }
advance(Media.REATTACH_DELAY_S * Media.REATTACH_TRIES)
eq(Input.opens, 0, "a release ends the retries")
nodes = {}
check(Media.reattach(plugin, SPEAKER), "the buttons are looked for again")
plugin._bt_suspended = true
nodes = { { path = "/dev/input/event4", id = "input40", name = "Speaker (AVRCP)" } }
advance(Media.REATTACH_DELAY_S * Media.REATTACH_TRIES)
eq(Input.opens, 0, "no reopen after the release, while asleep")
plugin._bt_suspended = nil
nodes = {}
check(Media.reattach(plugin, SPEAKER), "the buttons are looked for again")
Media.stop()
Media.start(plugin) -- no node yet: nothing opened
nodes = { { path = "/dev/input/event4", id = "input41", name = "Speaker (AVRCP)" } }
plugin._output_watch = nil -- only the old retry could open it now
advance(Media.REATTACH_DELAY_S * Media.REATTACH_TRIES)
eq(Input.opens, 0, "a stopped re-attach does not run after a restart")
check(not Media.reattach({}, SPEAKER), "another plugin's re-attach is refused")
Media.stop()

-- ── Disconnect while paused: no change ──
engine, sync, plugin = session{ paused = 50 }
connected[SPEAKER] = true
paplay(engine, 0, 1, "auto_null")
connected[SPEAKER] = false
check(near(engine:getPosition(), 50), "paused position kept")
check(not engine:_outputLost(55, "test"), "no loss while paused")
advance(30)
check(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 50), "paused stays as it was")
check(engine._pulse_clock and not engine._pulse_seek_paused, "paused stream untouched")
check(#highlights == 0 and #log == 0, "no highlight move, no resume")

-- ── Moves that are no loss ──
-- Another device drops, and a move back onto the same sink.
engine, sync, plugin = session()
connected[SPEAKER], connected[OTHER] = true, true
paplay(engine, 0, 5)
connected[OTHER] = false
paplay(engine, 5, 5, SINK)
paplay(engine, 5.05, 30)
play(25)
playingStill(sync, engine, "another device dropping changes nothing")
check(near(engine:getPosition(), 130), "clock runs on")
-- The user moves the stream to another connected speaker.
engine, sync, plugin = session()
connected[SPEAKER], connected[OTHER] = true, true
paplay(engine, 0, 5, OTHER_SINK)
paplay(engine, 5.05, 20)
play(15)
playingStill(sync, engine, "a move to a connected speaker is no loss")
check(engine:activeBluetoothAddress() == OTHER and plugin._output_watch.address == OTHER,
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
check(queries == 0 and engine:activeBluetoothAddress() == SPEAKER, "same device")

-- ── A failed BlueZ query is no answer ──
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
check(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 130 - rewind),
    "paused at the move once BlueZ answers: " .. tostring(engine._paused_position))

-- ── No move logged: what this stream heard ──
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
eq(sync.state, Sync.STATE.PAUSED, "link loss pauses")
check(near(engine._paused_position, 100 - rewind), "this stream's start, never 0: "
    .. tostring(engine._paused_position))
-- The clock stops with the sound: exactly what was heard.
engine, sync, plugin = session()
connected[SPEAKER] = true
stream(engine, 0, confirm, 4.9, true)
check(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 104.9 - rewind),
    "stopped clock: heard " .. tostring(engine._paused_position))
-- A new track on the same speaker: never the old track's position.
engine, sync, plugin = session()
connected[SPEAKER] = true
stream(engine, 0, 37) -- samples near 137 on the first track
check(engine._pulse_clock.connected_pos > 130, "the first track has its own samples")
engine._pulse_clock = engine:_newPulseClock(dir .. "/clock-track2", 10)
BtUI.watchActiveOutput(plugin, engine)
stream(engine, 0, confirm, 2.9) -- just before the check due at 3 s
eq(sync.state, Sync.STATE.PAUSED, "paused in the new track")
check(engine._paused_position >= 10 - rewind - 1e-6 and engine._paused_position <= 13 - rewind + 1e-6,
    "the new track's position: " .. tostring(engine._paused_position))
-- In one steady stream: the last check heard with the device connected.
engine, sync, plugin = session()
connected[SPEAKER] = true
stream(engine, 0, BtUI.OUTPUT_POLL_S * 2 + 0.2) -- checks at 5 and 10
local sampled = engine._pulse_clock.connected_pos
check(sampled and sampled > 109, "sampled at the second check")
stream(engine, 10.2, confirm, 12)
check(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, sampled - rewind),
    "the last connected sample: " .. tostring(engine._paused_position))

-- ── A long stall: the move in a large unread stretch ──
engine, sync, plugin = session()
connected[SPEAKER] = true
paplay(engine, 0, 1)
engine:getPosition()
paplay(engine, 1.05, 400, "auto_null") -- over 16 KiB of time lines
paplay(engine, 400.05, 420)
connected[SPEAKER] = false
engine:getPosition()
advance(0.2)
check(sync.state == Sync.STATE.PAUSED and near(engine._paused_position, 500 - rewind),
    "move found after a stall: " .. tostring(engine._paused_position))

-- ── Not a Bluetooth output: unaffected ──
engine, sync, plugin = session{ sink = "alsa_output.platform-speaker.analog-stereo" }
check(not plugin._output_watch, "no watch on a wired or built-in output")
paplay(engine, 0, 3, "auto_null")
paplay(engine, 3.05, 6)
check(near(engine:getPosition(), 106), "keeps playing")
advance(10)
playingStill(sync, engine, "no pause")

-- ── Status to the headset: in the background, latest only ──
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
check(popens == 0 and #lookups == 2, "no lookup waits on the UI thread")
lookups[1](reply("/org/bluez/hci0/dev_AA_00_00_00_00_01/fd0"))
eq(#sets, 0, "a status already replaced is not sent")
lookups[2](reply("/org/bluez/hci0/dev_AA_00_00_00_00_01/fd0"))
check(#sets == 1 and sets[1]:find('"active"', 1, true) and sets[1]:find("/fd0 ", 1, true), "latest sent")
-- The speaker reconnects within 30 s with a new transport: no stale cache.
Media.sendPlaybackStatus("paused")
lookups[3](reply("/org/bluez/hci0/dev_AA_00_00_00_00_01/fd1"))
check(#sets == 2 and sets[2]:find("/fd1 ", 1, true), "the new transport")
os.execute = real_execute
Media._bt_ui = nil

-- ── The output lost between the check before Play and the start itself ──
-- What Play checks first is still there, and the engine finds nothing a moment later. The ordinary failure would
-- stop read-along and forget the place.
local retry, retry_sync, player = session{ paused = 26 }
retry._pulse_clock = nil
retry._attachDeviceVolume = noop -- kobo-volume-sync.lua has it
retry.is_playing, retry.is_paused, retry._pulse_seek_paused = true, true, true
retry._paused_position, retry._seek_offset = 26, 26
retry.current_path, retry.backend_cmd = "test.m4b", "fake-ffmpeg"
retry.commandExists = function() return false end
local probes, always_ready, spawned, failures = 0, false, 0, 0
local retry_picker
local complete = noop
retry._on_complete = complete
local on_fail = function(reason)
    failures = failures + 1
    retry_sync:_onPlaybackFail(retry_sync._chain_generation, reason)
end
retry._on_fail = on_fail
settings.bt_device_addr = SPEAKER
player._startReaderAudiobook = function(_, callback) retry_picker = callback end
player.bt_manager = {
    supportsAutoReadAlongBluetooth = function() return true end,
    hasNativePulse = function() return true end,
    readAlongPulseSink = function()
        probes = probes + 1
        if always_ready or probes == 1 then return SINK end
    end,
}
retry_sync._startSyncLoop = noop
retry_sync._startPositionPoller = noop
retry._spawnPulseWorker = function(_, command)
    check(command:find("-ss 26.000", 1, true) and command:find(SINK, 1, true),
        "it restarts from the mark, on the headphones")
    spawned = spawned + 1
    return true
end
for _, automatic in ipairs({true, false}) do
    probes = 0
    retry_sync:resume(automatic)
    check(retry_sync:isPaused() and retry.is_paused and retry._pulse_seek_paused, "still paused, waiting to restart")
    check(retry:getPosition() == 26 and retry._on_fail == on_fail and retry._on_complete == complete,
        "the mark and the callbacks are kept")
    check(probes == 2 and failures == 0 and spawned == 0, "it looked twice, and nothing started or failed")
    eq((retry_picker == nil), automatic, "only a tap on Play opens the list")
end
always_ready, probes = true, 0
retry_picker()
check(retry_sync:isPlaying() and not retry.is_paused and not retry._pulse_seek_paused, "it plays")
check(probes == 2 and spawned == 1 and failures == 0, "one start, and no failure")
retry:stop()
settings.bt_device_addr = nil

-- ── The real query to BlueZ, in the background ──
-- A stand-in for dbus-send first in PATH; its answer is read from a file.
local bin, mode_file, output_file = dir .. "/bin", dir .. "/mode", nil
assert(os.execute("mkdir -p '" .. bin .. "'") == 0)
-- A hung query leaves a trace when it starts and, after 31 s, if it ends by itself.
Children.write(bin .. "/dbus-send", "#!/bin/sh\nmode=$(cat '" .. mode_file .. "')\n"
    .. "case $mode in\n"
    .. "  true) echo '   variant       boolean true' ;;\n"
    .. "  false) echo '   variant       boolean false' ;;\n"
    .. "  hang) echo 1 > '" .. dir .. "/hung'; sleep 31 && echo 1 > '" .. dir .. "/outlived' ;;\n"
    .. "  *) echo 'Error org.freedesktop.DBus.Error.NoReply: Did not receive a reply'; exit 1 ;;\n"
    .. "esac\n", "+x")
Children.path(bin)
local query_pid, output -- its process group, and all it wrote once it ended
local real_tmpfile = io.tmpfile
io.tmpfile = function() output_file = real_tmpfile(); return output_file end
local util = require("ffi/util")
function util.runInSubProcess(fn)
    query_pid = Children.start(fn)
    return query_pid
end
function util.isSubProcessDone(pid)
    if not Children.collected(pid) then return false end
    output_file:seek("set")
    output = output_file:read("*a")
    return true
end
check(BtUI.QUERY_DEADLINE_S <= 7, "bounded by the deadline")
-- The group's last command kills it one process after the other. In rare cases a shell whose sleep went first still
-- writes that down after the status, and the plugin then takes the query for no answer. Only that output counts here:
-- tests/reproductions/read-along-killed-line.lua holds that fault, with a fixed output that has such a line.
local function killedNote()
    local note = output:match("\nstatus=0\n(.+)$")
    return note ~= nil and note:gsub("[^\n]*: line %d+: +%d+ Killed[: 9]* +sleep %d+\n", "") == ""
end
-- The plugin looks every 0.1 s of the test's clock, here every 5 ms. The query and its limit run in real time.
-- Returns the answer, the seconds until the query returned and those until it answered.
local LIMIT = BtUI.QUERY_DEADLINE_S
local function ask(mode, limit)
    BtUI.QUERY_DEADLINE_S = limit or LIMIT
    Children.write(mode_file, mode)
    local answer, done = "pending", false
    popens = 0
    io.popen = function(...) popens = popens + 1; return real_popen(...) end
    local start = Children.wall()
    real_query(plugin, SPEAKER, function(up) answer, done = up, true end)
    local held = Children.wall() - start
    io.popen = real_popen
    check(not done and popens == 0, "the query returns at once")
    while not done do
        if Children.wall() - start > 7 then error("not answered or killed in 7 s: " .. mode) end
        advance(0.1)
        Children.wait(0.005, function() return false end)
    end
    return answer, held, Children.wall() - start
end
local function askAnswered(mode)
    local up, seconds
    for _ = 1, 3 do
        up, seconds = ask(mode)
        if up ~= nil or not killedNote() then break end
    end
    return up, seconds, "\n" .. output
end
local held = Children.quickest(1, function()
    local up, seconds, text = askAnswered("true")
    eq(up, true, "connected" .. text)
    return seconds
end)
check(held < 1, ("the query returns at once, took %.2f s"):format(held))
local up, _, text = askAnswered("false")
eq(up, false, "disconnected" .. text)
eq(ask("fail"), nil, "a failed query is no answer")
-- The limit counts from the start of the query: more of it when a busy computer did not get to the command in time,
-- up to the plugin's own.
local hung
for _, limit in ipairs{ 1, 2, LIMIT } do
    local took
    up, _, took = ask("hang", limit)
    eq(up, nil, "a hung query is killed: no answer")
    check(took >= 0.9 * limit, ("not before its limit, took %.2f s of %d s"):format(took, limit))
    hung = Children.exists(dir .. "/hung")
    if hung then break end
end
check(hung, "the hung query had started when it was killed")
advance(3)
check(Children.wait(2, function() return Children.groupGone(query_pid) end), "nothing of the hung query still runs after 2 s")
check(not Children.exists(dir .. "/outlived"), "the hung query was killed")

T.finish()
