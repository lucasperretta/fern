--[[--
Physical page buttons control narration audio while the player is in front.

With the setting on (`page_buttons_audio`, on by default), while a narration
session is playing or paused and its player (bar, corner player or full
player) is the front window, the buttons work in one of two ways.

Volume (the default):

    volume-up button     press: volume up     hold: play / pause
    volume-down button   press: volume down   hold: next quick speed

Sentences (`page_buttons_sentences`, off by default):

    page-forward button  press: next sentence
    page-back button     press: previous sentence
    either button        hold: volume, one step at once and then repeating
                         while the button stays down (the volume-up button
                         raises it, the other lowers it)

Volume moves on a grid of 10 even steps (0, 10, ... 100 %): a level saved
off the grid moves to the next grid value in the pressed direction. Every
change goes through the player's own ♪ path (_applyVolume, applied through
MediaSync:setVolume, which restarts the pipeline at the audible position),
so the player's level display reacts to the buttons as it does to its own
controls. A press at a limit still reaches that path (it clamps). The speed
step is a tap on the speed button (_onSpeedTap: the next faster quick speed,
wrapping past the fastest).

A sentence step moves to the start of the next or previous sentence, or of
the next or previous highlighted group when e-ink cue grouping merges short
cues (so every step shows on the page). It crosses into the neighboring
audio part of the book; past the last sentence it does nothing, and before
the first it restarts the first. Without sentence timing (a plain
audiobook) the press skips back or forward as the corner player's Back and
Skip controls do.

Anything else (setting off, no session, text-to-speech, a menu or dialog in
front, keys with modifiers, the screensaver) goes on to the keys' usual
handlers untouched, including the physical page-hold patch
(patches/2-physical-page-hold.lua) when it is installed.

Which button is which. KOReader names a page key after its direction: the
Kobo's codes 193/194 become RPgBack / RPgFwd, swapped when page-turn buttons
are inverted (all, or the right side only), then swapped again by the
rotation map in the clockwise and upside-down orientations, so that,
uninverted, the Back key is the one on top in portrait and on the left in
landscape (frontend/device/input.lua, "assuming PgBack is on TOP"). Undoing
the inversion therefore gives the physical position: Back XOR inverted =
top (left in landscape). Volume follows what the reader sees: in portrait,
upright or flipped, the upper button raises the volume; in landscape the
button on the right does. Sentence steps follow the page direction as the
reader set it up: the key that turns to the next page steps to the next
sentence.

A press or hold is classified on release, like the page-hold patch: from
the press and release timestamps that patch adds to the key events
(_kobo_page_time, microseconds), else from the dispatch time; at least
HOLD_US is a hold. In the sentence mode a timer started on the press makes
the first volume step HOLD_US after it and repeats every REPEAT_S while the
button stays down; the release stops it. If the release timestamps say the
press was short although the timer already stepped (input dispatch can lag
behind a repaint), the volume goes back and the press steps a sentence. A
claimed press is never passed on, so a hold neither turns a page nor also
steps a sentence.

    local PageButtons = dofile(plugin_dir .. "pagebuttons.lua")
    PageButtons.install()                  -- once per process; later calls do nothing
    PageButtons.enabled(plugin)            -- the setting
    PageButtons.sentenceMode(plugin)       -- press = sentence, hold = volume
    PageButtons.player()                   -- the narration player the keys drive now, or nil
    PageButtons.isTop("RPgBack")           -- physical position of a normalized key
    PageButtons.isVolumeUp("RPgBack")      -- the key raises the volume, as seen now

@module pagebuttons
--]]

local PageButtons = {
    KEY = "page_buttons_audio",
    SENTENCES_KEY = "page_buttons_sentences",
    -- Same threshold as patches/2-physical-page-hold.lua.
    HOLD_US = 550000,
    -- Volume repeat while a button is held (sentence mode). Shorter than the
    -- player's 0.6 s apply delay, so a long hold restarts the audio once.
    REPEAT_S = 0.4,
    -- 10 even steps from silent to full.
    VOLUME_STEP = 10,
}

local PAGE_KEYS = { LPgBack = true, RPgBack = true, LPgFwd = true, RPgFwd = true }

local function settingTrue(key)
    local settings = rawget(_G, "G_reader_settings")
    return settings and settings.isTrue and settings:isTrue(key) or false
end

function PageButtons.enabled(store)
    return not (store and store.getSetting) or store:getSetting(PageButtons.KEY, true) ~= false
end

--- True when a short press steps sentences and a hold changes the volume.
function PageButtons.sentenceMode(store)
    return store and store.getSetting and store:getSetting(PageButtons.SENTENCES_KEY, false) == true or false
end

--- True when the normalized key (after KOReader's inversion and rotation)
--- is the physically upper button (the left one in landscape).
function PageButtons.isTop(name)
    local back = name:find("Back", 1, true) ~= nil
    -- As Device:init applies them: all buttons, then each side.
    local inverted = settingTrue("input_invert_page_turn_keys")
    if name:sub(1, 1) == "L" then
        if settingTrue("input_invert_left_page_turn_keys") then inverted = not inverted end
    elseif settingTrue("input_invert_right_page_turn_keys") then
        inverted = not inverted
    end
    return back ~= inverted
end

local function landscape()
    local Device = require("device")
    local screen = Device.screen
    local mode = screen and screen.getRotationMode and screen:getRotationMode()
    return mode == 1 or mode == 3
end

--- True when the normalized key raises the volume: the upper button in
--- portrait (upright or flipped), the right one in landscape.
function PageButtons.isVolumeUp(name)
    local top = PageButtons.isTop(name)
    if landscape() then return not top end
    return top
end

-- A narration player: the audiobook bar, not the text-to-speech one.
local function isNarrationPlayer(w)
    return type(w) == "table" and w._plugin_chrome and not w.tts_mode and w.plugin ~= nil
        and type(w._applyVolume) == "function" and type(w.onPlayPause) == "function"
end

local function inSession(player)
    if not (player.visible and not player.suppressed) then return false end
    local plugin = player.plugin
    local ms = plugin and plugin.media_sync
    if not (ms and ms.playback_bar == player) then return false end
    return ms.state == "playing" or ms.state == "paused"
end

--- The narration player the page buttons drive now, or nil.
function PageButtons.player()
    local UIManager = require("ui/uimanager")
    local Device = require("device")
    if Device.screen_saver_mode then return end
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return end
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if type(w) == "table" and not w.invisible and not w.toast then
            -- Only the player itself may be in front (its sync box is part of it).
            if not isNarrationPlayer(w) then
                local below = stack[i - 1] and stack[i - 1].widget
                if not (isNarrationPlayer(below) and below._sync_overlay == w) then return end
            else
                if inSession(w) and PageButtons.enabled(w.plugin) then return w end
                return
            end
        end
    end
end

local function stamp(event)
    if event._kobo_page_time then return event._kobo_page_time end
    local ok, time = pcall(require, "ui/time")
    if ok and time and time.now then
        local now = time.now()
        return time.to_us and time.to_us(now) or now
    end
end

--- The next level on the 10-step grid from pct, up or down, within 0..100.
function PageButtons.nextVolume(pct, up)
    local step = PageButtons.VOLUME_STEP
    pct = tonumber(pct) or 100
    local target
    if up then
        target = (math.floor(pct / step) + 1) * step
    else
        target = (math.ceil(pct / step) - 1) * step
    end
    return math.max(0, math.min(100, target))
end

--- One volume step through the player's ♪ path. Returns true when the level
--- changed (at a limit the player still gets the press, and clamps it).
function PageButtons.stepVolume(player, up)
    if not player.on_volume then return false end
    local before = player.volume_pct or 100
    local delta = PageButtons.nextVolume(before, up) - before
    if delta == 0 then delta = up and PageButtons.VOLUME_STEP or -PageButtons.VOLUME_STEP end
    player:_applyVolume(delta)
    return (player.volume_pct or 100) ~= before
end

-- The playlist part after (offset 1) or before (-1) the current one, with its timing.
local function neighborPart(ms, offset)
    local files = ms.playlist_files
    local idx = ms.current_playlist_idx
    local by_file = ms.plugin and ms.plugin._smil_by_file
    if not (files and idx and by_file) then return end
    local file = files[idx + offset]
    local slot = file and by_file[file.path]
    local timing = slot and slot.timing
    if timing and #timing > 0 then return file.path, timing end
end

--- Step the narration one sentence (one highlighted group) forward or back.
function PageButtons.stepSentence(player, forward)
    local ms = player.plugin and player.plugin.media_sync
    if not ms then return end
    local data, engine = ms.timing_data, ms.media_engine
    if not (ms.overlay_mode and data and #data > 0 and engine) then
        -- No sentence timing: skip as the corner player's Back / Skip do.
        local seconds = player._cornerSkipSeconds and player:_cornerSkipSeconds(forward and "forward" or "back")
        if forward then player:onSkipForward(seconds) else player:onSkipBack(seconds) end
        return
    end
    local function group(i)
        if ms._visualGroupOf then return ms:_visualGroupOf(i) end
        return i
    end
    local pos = math.max(0, (engine:getPosition() or 0) - (engine.position_latency_s or 0))
    local idx = ms:_findSentenceAtTime(pos) or 1
    if forward then
        -- In the lead-in before the first sentence, "next" is the first one.
        local i = idx
        if pos >= data[idx].start_time then
            local current = group(idx)
            i = idx + 1
            while i <= #data and group(i) == current do i = i + 1 end
        end
        if i <= #data then
            ms:seekToTime(data[i].start_time)
            return
        end
        local path, timing = neighborPart(ms, 1)
        if path and ms._seekToOverlayFileTime then ms:_seekToOverlayFileTime(path, timing[1].start_time) end
        return
    end
    -- The first sentence of the current group, then the group before it.
    local first = idx
    while first > 1 and group(first - 1) == group(idx) do first = first - 1 end
    if first > 1 then
        local j = first - 1
        local previous = group(j)
        while j > 1 and group(j - 1) == previous do j = j - 1 end
        ms:seekToTime(data[j].start_time)
        return
    end
    local path, timing = neighborPart(ms, -1)
    if path and ms._seekToOverlayFileTime then
        ms:_seekToOverlayFileTime(path, timing[#timing].start_time)
    else
        ms:seekToTime(data[1].start_time)
    end
end

--- The volume mode's press or hold. up: the volume-up button.
function PageButtons.act(player, up, held)
    local logger = require("logger")
    logger.info("Page buttons audio:", up and "up" or "down", held and "hold" or "press")
    if held then
        if up then
            player:onPlayPause()
        elseif player._onSpeedTap and player._hasNarrationSpeed and player:_hasNarrationSpeed() then
            player:_onSpeedTap(1)
        end
    else
        PageButtons.stepVolume(player, up)
    end
end

-- Claimed presses, by hardware code (from the page-hold patch) or key name.
local pending = {}
PageButtons._pending = pending

local function stopRepeat(press)
    if press.timer then
        require("ui/uimanager"):unschedule(press.timer)
        press.timer = nil
    end
end

-- Sentence mode: the held button steps the volume, then repeats. The
-- closure is its own handle (UIManager:scheduleIn returns nothing).
local function startRepeat(id, press)
    local UIManager = require("ui/uimanager")
    local function tick()
        press.timer = nil
        if pending[id] ~= press then return end
        if PageButtons.player() ~= press.player then return end
        press.steps = press.steps + 1
        local ok, changed = pcall(PageButtons.stepVolume, press.player, press.up)
        if not ok then
            require("logger").warn("Page buttons audio failed:", changed)
            return
        end
        -- At a limit the level shows once; nothing more to repeat.
        if changed then
            press.timer = tick
            UIManager:scheduleIn(PageButtons.REPEAT_S, tick)
        end
    end
    press.timer = tick
    UIManager:scheduleIn(PageButtons.HOLD_US / 1000000, tick)
end

local function release(press, held)
    local player = press.player
    if not press.sentences then
        return PageButtons.act(player, press.up, held)
    end
    if held then
        -- Released before the timer's first step ran: one step now.
        if press.steps == 0 then PageButtons.stepVolume(player, press.up) end
        return
    end
    if press.steps > 0 then
        -- The timer ran late for a short press: put the volume back.
        local delta = press.volume - (player.volume_pct or 100)
        if delta ~= 0 then player:_applyVolume(delta) end
    end
    require("logger").info("Page buttons audio:", press.forward and "next" or "previous", "sentence")
    PageButtons.stepSentence(player, press.forward)
end

function PageButtons.install()
    local UIManager = require("ui/uimanager")
    if UIManager._fern_page_buttons_audio then return false end
    UIManager._fern_page_buttons_audio = true
    local handleInputEvent = UIManager.handleInputEvent
    function UIManager:handleInputEvent(event, ...)
        local key = type(event) == "table" and event.args and event.args[1]
        local name = type(key) == "table" and key.key
        if not (name and PAGE_KEYS[name]) then return handleInputEvent(self, event, ...) end
        local id = event._kobo_page_button or name
        if event.handler == "onKeyPress" then
            if pending[id] then stopRepeat(pending[id]) end
            pending[id] = nil
            for _, pressed in pairs(key.modifiers or {}) do
                if pressed then return handleInputEvent(self, event, ...) end
            end
            local player = PageButtons.player()
            if not player then return handleInputEvent(self, event, ...) end
            local press = {
                player = player, down = stamp(event), up = PageButtons.isVolumeUp(name),
                forward = name:find("Fwd", 1, true) ~= nil,
                sentences = PageButtons.sentenceMode(player.plugin),
                volume = player.volume_pct or 100, steps = 0,
            }
            pending[id] = press
            if press.sentences then startRepeat(id, press) end
            return
        end
        local press = pending[id]
        if not press then return handleInputEvent(self, event, ...) end
        if event.handler == "onKeyRelease" then
            pending[id] = nil
            stopRepeat(press)
            -- The session may have ended while the button was down.
            if PageButtons.player() ~= press.player then return end
            local up = stamp(event)
            local held = press.down and up and up - press.down >= PageButtons.HOLD_US or false
            local ok, err = pcall(release, press, held)
            if not ok then require("logger").warn("Page buttons audio failed:", err) end
        end
        -- Repeats of a claimed press are swallowed.
    end
    return true
end

return PageButtons
