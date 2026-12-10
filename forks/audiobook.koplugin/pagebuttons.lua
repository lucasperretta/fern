--[[--
Physical page buttons control narration audio while the player is in front.

With the setting on (`page_buttons_audio`, on by default), while a narration
session is playing or paused and its player (bar, corner player or full
player) is the front window, a short press and a hold each do what their
select says (PageButtons.selects, saved as `page_buttons_press` and
`page_buttons_hold`). The defaults are the original behavior:

    press   Volume (default)    the volume-up button raises the volume,
                                the other lowers it
            Sentence            the page-forward button moves to the next
                                sentence, the page-back button to the
                                previous one
    hold    Play/pause and      the volume-up button plays or pauses, the
            speed (default)     other steps to the next quick speed
            Volume              one step at once and then repeating while
                                the button stays down

Settings saved before the selects existed keep their meaning: the older
Sentence steps switch (`page_buttons_sentences`) on reads as press Sentence
and hold Volume until a select is changed, which saves both selects and
drops it.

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
button on the right does. Sentence presses follow the page direction as
the reader set it up: the key that turns to the next page steps to the
next sentence.

A press or hold is classified on release, like the page-hold patch: from
the press and release timestamps that patch adds to the key events
(_kobo_page_time, microseconds), else from the dispatch time; at least
HOLD_US is a hold. A repeating hold choice (Volume) runs from a timer
started on the press: first HOLD_US after it, then every REPEAT_S while the
button stays down; the release stops it. If the release timestamps say the
press was short although the timer already ran (input dispatch can lag
behind a repaint), the hold choice's undo puts the volume back and the
press choice runs. A claimed press is never passed on, so a hold neither
turns a page nor also runs the press choice.

    local PageButtons = dofile(plugin_dir .. "pagebuttons.lua")
    PageButtons.install()                  -- once per process; later calls do nothing
    PageButtons.enabled(plugin)            -- the setting
    PageButtons.choice(plugin, "press")    -- the press select's choice (an entry of selects.press.choices)
    PageButtons.setChoice(plugin, "hold", "volume")
    PageButtons.player()                   -- the narration player the keys drive now, or nil
    PageButtons.isTop("RPgBack")           -- physical position of a normalized key
    PageButtons.isVolumeUp("RPgBack")      -- the key raises the volume, as seen now

@module pagebuttons
--]]

local PageButtons = {
    KEY = "page_buttons_audio",
    -- The older Sentence steps switch the selects replace: read until a
    -- select is saved, then dropped.
    LEGACY_KEY = "page_buttons_sentences",
    -- Same threshold as patches/2-physical-page-hold.lua.
    HOLD_US = 550000,
    -- Volume repeat while a button is held (sentence mode). Shorter than the
    -- player's 0.6 s apply delay, so a long hold restarts the audio once.
    REPEAT_S = 0.4,
    -- 10 even steps from silent to full.
    VOLUME_STEP = 10,
}

local PAGE_KEYS = { LPgBack = true, RPgBack = true, LPgFwd = true, RPgFwd = true }

-- The plugin's catalogs when loaded with it, else KOReader's (the Fern panel
-- loads this file from the plugin folder too).
local _
do
    local ok, gettext = pcall(require, "audiobook_gettext")
    if not ok then ok, gettext = pcall(require, "gettext") end
    _ = ok and gettext or function(text) return text end
end

local module_dir = debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./"
local utils
local function loadUtils()
    if utils == nil then
        local ok, mod = pcall(dofile, module_dir .. "utils.lua")
        utils = ok and type(mod) == "table" and mod or false
    end
    return utils or nil
end

local function settingTrue(key)
    local settings = rawget(_G, "G_reader_settings")
    return settings and settings.isTrue and settings:isTrue(key) or false
end

function PageButtons.enabled(store)
    return not (store and store.getSetting) or store:getSetting(PageButtons.KEY, true) ~= false
end

local function find(select, id)
    for _, choice in ipairs(select.choices) do
        if choice.id == id then return choice end
    end
end

--- The choice a select ("press" or "hold") has now: the saved one, else the
--- one the older Sentence steps switch meant, else the first (the default).
--- A saved id that no longer exists reads as the default.
function PageButtons.choice(store, name)
    local select = assert(PageButtons.selects[name], name)
    local get = store and store.getSetting
    if not get then return select.choices[1] end
    local id = store:getSetting(select.key)
    if id == nil and store:getSetting(PageButtons.LEGACY_KEY, false) == true then id = select.legacy end
    return find(select, id) or select.choices[1]
end

--- Saves a select's choice. Both selects are saved, with the other one's
--- current choice, so the older switch no longer applies, then it is dropped.
--- False for an unknown name or id.
function PageButtons.setChoice(store, name, id)
    local select = PageButtons.selects[name]
    if not (select and find(select, id) and store and store.setSetting) then return false end
    local values = {}
    for _, other in ipairs(PageButtons.select_order) do
        values[other] = other == name and id or PageButtons.choice(store, other).id
    end
    for _, other in ipairs(PageButtons.select_order) do
        store:setSetting(PageButtons.selects[other].key, values[other], true)
    end
    store:setSetting(PageButtons.LEGACY_KEY, nil)
    return true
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

-- The position the listener is at. A held position (paused, or stopped at a
-- seek target) is already the audible one; while the stream runs, or in a
-- restart gap (which MediaEngine:getPosition reports ahead by the latency),
-- the audio in flight is subtracted, as MediaEngine:setVolume does.
local function audiblePosition(engine)
    local pos = engine:getPosition() or 0
    local held
    if not engine.is_playing then
        local pending = engine._pending_restart
        held = not (pending and pending.gen == engine.play_generation)
    else
        held = engine.is_paused and engine._paused_position ~= nil
    end
    return math.max(0, pos - (held and 0 or (engine.position_latency_s or 0)))
end

-- Where "previous" lands in the part before: the start of its last
-- highlighted group when e-ink cue grouping merges short cues (grouped as
-- MediaSync groups a part when it loads), else of its last sentence.
local function lastGroupStart(ms, timing)
    local sorted = {}
    for i, e in ipairs(timing) do sorted[i] = e end
    table.sort(sorted, function(a, b) return a.start_time < b.start_time end)
    local first = #sorted
    local plugin = ms.plugin
    local Utils = ms.overlay_mode and ms.CUE_GROUP_MIN_S and plugin and plugin.getSetting
        and plugin:getSetting("highlight_group_cues", false) and loadUtils()
    if Utils and Utils.buildCueGroups then
        local ok, groups = pcall(Utils.buildCueGroups, sorted, ms.CUE_GROUP_MIN_S)
        local last = ok and groups and groups[#groups]
        if last and sorted[last.first] then first = last.first end
    end
    return sorted[first].start_time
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
    local pos = audiblePosition(engine)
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
        ms:_seekToOverlayFileTime(path, lastGroupStart(ms, timing))
    else
        ms:seekToTime(data[1].start_time)
    end
end

-- ── The two selects ────────────────────────────────────────────────────
-- What a short press and a hold do, each a list of choices in the order the
-- selects show them; the first is the default. To add a choice, add one
-- entry here:
--   id        saved in the select's key; never rename one
--   text      its name in the select, also shown as the select's value
--   caption   one line on what it does, under its name in the Fern panel
--   run(player, press)   does it; press.up: the volume-up button,
--             press.forward: the page-forward button
-- A hold choice may also set:
--   repeats   runs HOLD_US after the press, while the button is still down,
--             then every REPEAT_S while run returns true; the release stops
--             it (a hold released before the first run runs it once)
--   undo(player, press)  takes back an early run when the release shows a
--             short press after all
-- legacy: the choice the older Sentence steps switch meant when it was on.

local function stepVolume(player, press)
    return PageButtons.stepVolume(player, press.up)
end

-- The volume before the press, exactly (also a level saved off the grid,
-- which a step would move onto the grid). Applied at once: the engine still
-- has the old level unless it applies live, and the player's pending apply
-- then finds it unchanged.
local function restoreVolume(player, press)
    if press.volume == (player.volume_pct or 100) then return end
    if player.on_volume then
        player.on_volume(press.volume)
    else
        player:updateVolume(press.volume)
    end
end

PageButtons.select_order = { "press", "hold" }
PageButtons.selects = {
    press = {
        key = "page_buttons_press",
        legacy = "sentence",
        choices = {
            {
                id = "volume", text = _("Volume"),
                caption = _("The volume-up button up, the other down"),
                run = stepVolume,
            },
            {
                id = "sentence", text = _("Sentence"),
                caption = _("Next or previous, as the button turns pages"),
                run = function(player, press)
                    require("logger").info("Page buttons audio:", press.forward and "next" or "previous", "sentence")
                    PageButtons.stepSentence(player, press.forward)
                end,
            },
        },
    },
    hold = {
        key = "page_buttons_hold",
        legacy = "volume",
        choices = {
            {
                id = "play_speed", text = _("Play/pause, speed"),
                caption = _("Volume-up button plays or pauses; the other, next speed"),
                run = function(player, press)
                    if press.up then
                        player:onPlayPause()
                    elseif player._onSpeedTap and player._hasNarrationSpeed and player:_hasNarrationSpeed() then
                        player:_onSpeedTap(1)
                    end
                end,
            },
            {
                id = "volume", text = _("Volume"),
                caption = _("Keeps changing while you hold"),
                repeats = true, run = stepVolume, undo = restoreVolume,
            },
        },
    },
}

-- Claimed presses, by hardware code (from the page-hold patch) or key name.
local pending = {}
PageButtons._pending = pending

local function stopRepeat(press)
    if press.timer then
        require("ui/uimanager"):unschedule(press.timer)
        press.timer = nil
    end
end

-- A repeating hold choice: runs at the hold threshold, then repeats. The
-- closure is its own handle (UIManager:scheduleIn returns nothing).
local function startRepeat(id, press)
    local UIManager = require("ui/uimanager")
    local function tick()
        press.timer = nil
        if pending[id] ~= press then return end
        if PageButtons.player() ~= press.player then return end
        press.steps = press.steps + 1
        local ok, more = pcall(press.on_hold.run, press.player, press)
        if not ok then
            require("logger").warn("Page buttons audio failed:", more)
            return
        end
        -- Nothing more to do (a volume limit, shown once): no repeat.
        if more then
            press.timer = tick
            UIManager:scheduleIn(PageButtons.REPEAT_S, tick)
        end
    end
    press.timer = tick
    UIManager:scheduleIn(PageButtons.HOLD_US / 1000000, tick)
end

local function release(press, held)
    local player, hold = press.player, press.on_hold
    require("logger").info("Page buttons audio:", press.up and "up" or "down",
        held and "hold" or "press", held and hold.id or press.on_press.id)
    if held then
        -- A repeating choice released before its first run: once now.
        if not hold.repeats or press.steps == 0 then hold.run(player, press) end
        return
    end
    -- The timer ran late for a short press: take that back first.
    if press.steps > 0 and hold.undo then hold.undo(player, press) end
    press.on_press.run(player, press)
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
                on_press = PageButtons.choice(player.plugin, "press"),
                on_hold = PageButtons.choice(player.plugin, "hold"),
                volume = player.volume_pct or 100, steps = 0,
            }
            pending[id] = press
            if press.on_hold.repeats then startRepeat(id, press) end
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
