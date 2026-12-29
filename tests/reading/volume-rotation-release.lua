-- run-host:
-- covers: patches/2-physical-page-hold.lua forks/audiobook.koplugin/pagebuttons.lua
-- covers: forks/audiobook.koplugin/audiobookplayer.lua forks/audiobook.koplugin/main.lua
-- A page button let go during an EPUB relayout must stop stepping Volume.
-- Use real handlers. The edges are a virtual clock, framebuffer, document layout,
-- the input batches that evdev delivers, and a volume sink that produces no sound.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local stock, fork = T.stock() .. "/frontend/", T.plugin() .. "/"
local k = T.koreader()
local UI, Device, Screen = k.ui.manager, k.device, k.screen
local Event, time = require("ui/event"), require("ui/time")
local function noop() end
local function read(path)
    local f = assert(io.open(path))
    local source = f:read("*a")
    f:close()
    return source
end
local function import(source, env, names)
    for name in names:gmatch("%S+") do
        local body = assert(source:match("function " .. name .. "%b().-\nend\n"), name)
        setfenv(assert(loadstring(body, "@" .. name)), env)()
    end
end
local function dispatch(widget, event)
    local handler = widget[event.handler]
    if handler then return handler(widget, unpack(event.args, 1, event.args.n)) end
end

Device.screen_saver_mode = false
Device.isGSensorLocked = function() return false end
Device.setIgnoreInput = noop -- generic Device:setIgnoreInput on Kobo
local codes = { DEVICE_ROTATED_UPRIGHT = 0, DEVICE_ROTATED_CLOCKWISE = 1,
    DEVICE_ROTATED_UPSIDE_DOWN = 2, DEVICE_ROTATED_COUNTER_CLOCKWISE = 3 }
local input_source = read(stock .. "device/input.lua")
local kobo_source = read(stock .. "device/kobo/device.lua")
local rotation_map = {}
local map_source = assert(input_source:match("self%.rotation_map = (%b{})"))
for name, body in map_source:gmatch("%[framebuffer%.(DEVICE_ROTATED_[%u_]+)%]%s*=%s*(%b{})") do
    local map = {}
    rotation_map[assert(codes[name])] = map
    for from, to in body:gmatch("(%a+)%s*=%s*\"(%a+)\"") do map[from] = to end
end
local input = {
    device = Device, event_map = {}, rotation_map = rotation_map, event_map_adapter = {},
    fake_event_set = {}, modifiers = {}, handleTouchEv = noop, handleGenericEv = noop, handleSdlEv = noop,
    voidEv = noop, resetState = noop, -- no touch gestures or touch timers in this test
}
for code = 193, 194 do
    input.event_map[code] = assert(kobo_source:match("%[" .. code .. "%]%s*=%s*\"(%a+)\""))
end
Device.input = input
local rolling, view, plugin, player = {}, {}, {}, {}
local note = { toast = true, handleEvent = noop }
local env = setmetatable({
    Input = input, ReaderRolling = rolling, ReaderView = view, UIManager = UI,
    AudiobookPlayer = player, Audiobook = plugin, Device = Device, Screen = Screen, Event = Event,
    time = time, logger = require("logger"), framebuffer = codes, C = codes,
    KEY_PRESS = 1, KEY_RELEASE = 0, KEY_REPEAT = 2,
    Key = { new = function(_, key, modifiers) return { key = key, modifiers = modifiers } end },
    InputContainer = { handleEvent = dispatch },
    Notification = { notify = function() UI:show(note) end },
    optionsutil = { getOptionText = function(_, mode) return tostring(mode) end },
    T = require("ffi/util").template, _ = function(s) return s end,
}, { __index = _G })
import(input_source, env, [[Input:handleKeyBoardEv Input:handlePowerManagementOnlyEv
    Input:handleMiscGyroEv Input:inhibitInput Input:inhibitInputUntil Input:isEvKeyPress]])
input.handleGyroEv = input.handleMiscGyroEv
input._inhibitInputUntil_func = function() input:inhibitInputUntil() end
import(read(stock .. "apps/reader/modules/readerrolling.lua"), env,
    "ReaderRolling:onSetDimensions ReaderRolling:onUpdatePos")
import(read(stock .. "apps/reader/modules/readerview.lua"), env, "ReaderView:onSetRotationMode ReaderView:rotate")
import(read(stock .. "ui/uimanager.lua"), env, [[UIManager:sendEvent UIManager:onRotation
    UIManager:schedule UIManager:_checkTasks UIManager:handleInput
    UIManager:insertZMQ UIManager:removeZMQ UIManager:processZMQs]])
local player_source = read(fork .. "audiobookplayer.lua")
import(player_source, env, [[AudiobookPlayer:handleEvent AudiobookPlayer:onSetDimensions
    AudiobookPlayer:_doRebuild AudiobookPlayer:onCloseWidget AudiobookPlayer:_dropReturnSwallow
    AudiobookPlayer:_dropVolumeIndicator AudiobookPlayer:_closeSyncOverlay
    AudiobookPlayer:_applyVolume AudiobookPlayer:_cancelVolumeApply]])
import(read(fork .. "main.lua"), env, "Audiobook:onSetRotationMode Audiobook:_cancelRotationResume")
player.VOLUME_STEP = assert(tonumber(player_source:match("AudiobookPlayer%.VOLUME_STEP = (%d+)")))
player.VOLUME_APPLY_DELAY = assert(tonumber(player_source:match("AudiobookPlayer%.VOLUME_APPLY_DELAY = ([%d.]+)")))
player._plugin_chrome, player._minimized = true, true
player.onPlayPause, player.setupUI, player._tallRefresh, player.showVolumeIndicator = noop, noop, noop, noop
player._closeSpeedDial, player.flushSpeed = noop, noop -- no speed UI or queued speed request
local document = { enableInternalHistory = noop, setViewDimen = noop, getCurrentPos = noop }
local reader = { name = "ReaderUI", document = document, onScreenResize = noop }
rolling.ui, rolling.batched_update_count = reader, 0
rolling.updatePos, rolling.onRedrawCurrentView = noop, noop
view.ui = reader
function reader:handleEvent(event)
    dispatch(view, event)
    dispatch(rolling, event)
    dispatch(plugin, event)
end
player.ui_widget = reader
player.plugin = plugin
plugin._init_ok = true
plugin.media_sync = { state = "playing", playback_bar = player,
    isPlaying = function(self) return self.state == "playing" end, resyncAfterRelayout = noop }
local settings = { page_buttons_audio = true, page_buttons_on_down = false, page_buttons_hold = "volume" }
function plugin:getSetting(key, default)
    if settings[key] ~= nil then return settings[key] end
    return default
end

T.module("apps/filemanager/filemanagerutil", {})
function UI:handleInputEvent(event) self:sendEvent(event) end
T.patch("2-physical-page-hold")
local buttons = dofile(fork .. "pagebuttons.lua")
assert(buttons.install())

local function readKey(code, value, at)
    at = at or k.clock
    return input:handleKeyBoardEv{ code = code, value = value,
        time = { sec = math.floor(at / 1000000), usec = at % 1000000 } }
end
-- Drive stock's full task loop up to each deadline. Idle polls return no input.
UI._zeromqs, UI.event_hook, UI.ZMQ_TIMEOUT = {}, { execute = noop }, 50000
UI._repaint, UI._standbyTransition, input.waitEvent = noop, noop, noop
local function advance(seconds)
    local stop = k.clock + seconds * 1000000
    repeat
        UI:handleInput()
        local task = UI._task_queue[#UI._task_queue]
        if not task or task.time > stop then break end
        k.clock = math.max(k.clock, task.time)
    until false
    k.clock = stop
end
local function begin(code, live, initial_volume, rotation, elapsed)
    assert(#UI._zeromqs == 0, "the previous hold left a poll pending")
    k.ui.reset()
    Screen:setRotationMode(rotation or 0)
    initial_volume = initial_volume or 40
    player.visible, player.volume_pct = true, initial_volume
    local requests = {}
    player.on_volume = function(level) requests[#requests + 1] = level end
    player.volume_live = function() return live end
    UI:show(reader)
    UI:show(player)
    UI:handleInputEvent(assert(readKey(code, 1)))
    advance(elapsed or 0.6)
    T.eq(player.volume_pct, initial_volume + (code == 193 and 10 or -10), "first hold step")
    return requests
end
local function rotate(mode)
    mode = mode or codes.DEVICE_ROTATED_CLOCKWISE
    UI:handleInputEvent(assert(input:handleGyroEv{ value = mode }))
    T.eq(Screen:getRotationMode(), mode, "screen rotated")
    T.eq(plugin.media_sync.playback_bar, player, "rotation kept the same session player")
    T.eq(buttons.player(), player, "the rebuilt player is back in front of the book")
end
local function releaseAndCheck(code, label, release, first_level, requests)
    if release then UI:handleInputEvent(release) end
    advance(4)
    print(label, "release decoded:", release ~= nil, "Volume requests:", table.concat(requests, ","),
        "final level:", player.volume_pct, "repeat still scheduled:",
        buttons._pending[code] ~= nil and buttons._pending[code].timer ~= nil)
    T.eq(player.volume_pct, first_level, label .. " should keep the first Volume step")
end

local requests = begin(193, true)
releaseAndCheck(193, "ordinary release", assert(readKey(193, 0)), 50, requests)

requests = begin(193, true)
-- If evdev provided both raws together, Input:waitEvent decodes both before
-- UIManager dispatches either. This release can still cancel by physical code.
local batched_release = assert(readKey(193, 0))
rotate()
releaseAndCheck(193, "release decoded in the rotation batch", batched_release, 50, requests)

requests = begin(193, true)
rotate()
advance(0.25)
local late_release = assert(readKey(193, 0))
T.eq(late_release.args[1].key, "RPgFwd", "landscape changes the decoded key for this button")
releaseAndCheck(193, "release after the input block", late_release, 50, requests)

requests = begin(193, true)
rotate()
advance(0.05)
local covered_release = readKey(193, 0)
UI:show({ modal = true, handleEvent = noop })
releaseAndCheck(193, "a dialog in front before the next repeat", covered_release, 50, requests)

requests = begin(193, true)
rotate()
advance(0.05)
releaseAndCheck(193, "upper button released inside the input block", readKey(193, 0), 50, requests)

requests = begin(194, false)
rotate()
advance(0.05)
releaseAndCheck(194, "lower button released inside the input block, deferred apply", readKey(194, 0), 30, requests)

-- Use the real relayout and input block, but let go after the block.
-- A short press still runs Button press once. A button kept down still repeats.
local sentence_steps = 0
buttons.selects.press.choices[1].run = function() sentence_steps = sentence_steps + 1 end
for _, code in ipairs{ 193, 194 } do
    for _, mode in ipairs{ "off", "all" } do
        if mode == "all" then
            G_reader_settings:makeTrue("input_invert_page_turn_keys")
            input.event_map[193], input.event_map[194] = "RPgFwd", "RPgBack"
        else
            G_reader_settings:delSetting("input_invert_page_turn_keys")
            input.event_map[193], input.event_map[194] = "RPgBack", "RPgFwd"
        end
        k.ui.reset()
        Screen:setRotationMode(0)
        player.visible, player.volume_pct = true, 40
        player.volume_live, player.on_volume = function() return true end, noop
        UI:show(reader)
        UI:show(player)
        UI:handleInputEvent(assert(readKey(code, 1)))
        advance(0.1)
        rotate()
        advance(0.25)
        local before = sentence_steps
        UI:handleInputEvent(assert(readKey(code, 0)))
        T.eq(sentence_steps, before + 1, "a decoded short release after a rotation still runs Button press")
        T.eq(player.volume_pct, 40, "a short press keeps Volume at 40%")

        local requests = begin(code, true)
        local next_level = code == 193 and 60 or 20
        rotate()
        advance(0.45)
        T.eq(player.volume_pct, next_level, "the still-held button runs a second Volume step")
        UI:handleInputEvent(assert(readKey(code, 0)))
        advance(4)
        T.eq(player.volume_pct, next_level, "the decoded release ends that hold")
        T.eq(#requests, 2, "both steps reached the volume sink")
    end
end

-- Use stock's task and repaint loop right up to the input poll. The turn
-- blocks after the layout starts its 200 ms input inhibition. A second
-- repaint can make the next timer due before the first poll.
local function turn(code, start, duration, second, keep_holding)
    local levels = begin(code, true, 50, 0, 0.55)
    advance((start - 550) / 1000)
    local before = #levels
    local release_at = k.clock + math.min(122000, duration * 500)
    rotate()
    k.clock = k.clock + duration * 1000
    UI._repaint = function()
        if second then
            k.clock = k.clock + second * 1000
            UI:scheduleIn(0, noop)
            second = nil
        end
    end
    input.waitEvent = function()
        if not keep_holding then return { readKey(code, 0, release_at) } end
    end
    UI:handleInput()
    UI._repaint, input.waitEvent = noop, noop
    if keep_holding then
        advance(0.4)
        local continued = #levels == before + 1
        UI:handleInputEvent(assert(readKey(code, 0)))
        return continued
    end
    advance(1)
    return #levels == before
end
for _, code in ipairs{ 193, 194 } do
    for _, duration in ipairs{ 300, 340, 720 } do
        local second = duration == 720 and 150 or nil
        T.check(turn(code, 700, duration, second), ("button %d released 122 ms into %d ms turn"):format(code, duration))
    end
    for _, repaint in ipairs{ 10, 15, 19, 150 } do
        T.check(turn(code, 700, 300, repaint), "repaint blocks the final timer before the first poll: " .. repaint)
    end
    T.check(turn(code, 700, 300, 150, true), "a hold continues after the blocked final timer")
    T.check(turn(code, 700, 720, 150, true), "a hold continues after two long blocks")
end

-- Count failures to keep the log short even on the original scheduler.
local extra, missed = 0, 0
local warn = env.logger.warn
env.logger.warn = noop
for start = 560, 1400, 10 do
    for duration = 50, 1000, 10 do
        for _, code in ipairs{ 193, 194 } do
            if not turn(code, start, duration) then extra = extra + 1 end
            if not turn(code, start, duration, nil, true) then missed = missed + 1 end
        end
    end
end
env.logger.warn = warn
T.eq(extra, 0, "releases followed by an extra Volume step")
T.eq(missed, 0, "continuing holds without exactly one step in the next 400 ms")

-- Render synchronously without servicing tasks or input. UIManager checks
-- overdue tasks before reading the next raw event after the render.
local function blockRender(duration, change_dimensions)
    document.getCurrentPos = function() k.clock = k.clock + duration end
    change_dimensions()
    document.getCurrentPos = noop
    -- The blocking repaint also outlasts KOReader's 200 ms input inhibition.
    -- Its restoration and the overdue repeat are both due before input is read.
    k.clock = k.clock + 200000
    k.ui.tick()
end

-- The release is queued 122 to 127 ms into the render and reaches the normal
-- handler after the first task check, as in the device observations.
for _, code in ipairs{ 193, 194 } do
    local first_level = code == 193 and 60 or 40
    for _, direction in ipairs{
        { from = 0, to = 1, release = 122000 },
        { from = 1, to = 0, release = 127000 },
    } do
        for _, duration in ipairs{ 300000, 720000, 900000 } do
            local volume_requests = begin(code, code == 193, 50, direction.from)
            advance(0.2)
            local released_at = k.clock + direction.release
            blockRender(duration, function() rotate(direction.to) end)
            local decoded = assert(readKey(code, 0, released_at))
            local label = ("button %d, rotation %d to %d, %d ms render")
                :format(code, direction.from, direction.to, duration / 1000)
            releaseAndCheck(code, label, decoded, first_level, volume_requests)
            T.eq(#volume_requests, 1, "only the first Volume step reached the sink")
        end
    end
end

-- Check the ordinary deadlines independently of the rotation cases.
requests = begin(193, true, 50, 0, 0.55)
advance(0.399)
T.eq(#requests, 1, "no early repeat")
advance(0.001)
T.eq(#requests, 2, "the second step runs at 950 ms")
UI:handleInputEvent(assert(readKey(193, 0)))

-- An unbroken hold resumes after one input opportunity and keeps its cadence.
-- The second block is an ordinary slow render with no rotation.
requests = begin(193, true)
blockRender(900000, rotate)
T.eq(player.volume_pct, 50, "the late repeat first gives input a chance")
advance(0.099)
T.eq(player.volume_pct, 50, "the input opportunity lasts for LATE_S")
advance(0.001)
T.eq(player.volume_pct, 60, "a still-held button steps after the wait")
advance(0.399)
T.eq(player.volume_pct, 60, "the following repeat is not early")
advance(0.001)
T.eq(player.volume_pct, 70, "the following repeat uses REPEAT_S")
local released_at = k.clock + 127000
blockRender(720000, function() rolling:onUpdatePos() end)
releaseAndCheck(193, "release during the second render", assert(readKey(193, 0, released_at)), 70, requests)
T.eq(#requests, 3, "the second block added no Volume request")

-- A second render may block even the callback that waited for input.
requests = begin(194, false)
blockRender(720000, rotate)
released_at = k.clock + 127000
blockRender(300000, function() rolling:onUpdatePos() end)
releaseAndCheck(194, "release while the delayed repeat is blocked again",
    assert(readKey(194, 0, released_at)), 30, requests)
T.eq(#requests, 1, "only the first Volume step applied across back-to-back blocks")

requests = begin(193, true, 80)
blockRender(900000, rotate)
advance(0.1)
T.eq(player.volume_pct, 100, "a continuing hold can still reach the limit")
advance(0.4)
T.eq(buttons._pending[193].timer, nil, "the limit stops the timer")
releaseAndCheck(193, "release at the limit", assert(readKey(193, 0)), 100, requests)
T.eq(#requests, 2, "the limit was applied once")

-- A short press queued during a slow first layout still runs Button press.
k.ui.reset()
Screen:setRotationMode(0)
player.volume_pct = 50
UI:show(reader)
UI:show(player)
local before = sentence_steps
UI:handleInputEvent(assert(readKey(193, 1)))
released_at = k.clock + 122000
blockRender(900000, rotate)
UI:handleInputEvent(assert(readKey(193, 0, released_at)))
advance(1)
T.eq(sentence_steps, before + 1, "a short press behind a blocked first timer runs Sentence once")
T.eq(player.volume_pct, 50, "a short press behind a blocked first timer keeps Volume")

settings.page_buttons_on_down = true
before = sentence_steps
UI:handleInputEvent(assert(readKey(194, 1)))
T.eq(sentence_steps, before + 1, "Act on button down runs Sentence immediately")
released_at = k.clock + 127000
blockRender(900000, function() rotate(codes.DEVICE_ROTATED_UPRIGHT) end)
UI:handleInputEvent(assert(readKey(194, 0, released_at)))
advance(1)
T.eq(sentence_steps, before + 1, "Act on button down ignores the release")
T.eq(player.volume_pct, 50, "Act on button down never repeats Volume")
T.finish()
