--[[--
Physical page buttons control narration audio while the player is in front.

With the setting on (`page_buttons_audio`, on by default), while a narration
session is playing or paused and its player is the front window (including
No player), a short press and a hold each do what their
select says (PageButtons.selects, saved as `page_buttons_press` and
`page_buttons_hold`; a saved choice is kept, and an unset one is the
first of its list):

    press   Sentence (default)  the page-forward button moves to the next
                                sentence, the page-back button to the
                                previous one
            Volume              the volume-up button raises the volume,
                                the other lowers it
    hold    Volume (default)    one step after a short hold, then
                                repeating while the button stays down
            Play/pause and      the volume-up button plays or pauses, the
            speed               other steps to the next quick speed
    both    Skip 15 s, Skip 30 s, Chapter: forward or back, in the
            direction the button turns pages. Speed: the volume-up button
            steps to the next faster quick speed, the other to the next
            slower one (each wraps). Play/pause, Sleep timer (opens it),
            Bookmark sentence and Back to narration: either button.
            (Hold also offers Sentence.)

With Act on button down (`page_buttons_on_down`, on by default) the press
choice runs once, the moment the button goes down, and nothing happens on a
hold: its choice stays saved and unused. A press that turns the page while
narration is paused goes on at that moment too. The key's repeats and its
release do nothing. The page-hold patch reads the same setting for page
turns without narration. Everything below about holds, the hold timer and
the release holds with the setting off.

Volume moves on a grid of 10 even steps (0, 10, ... 100 %): a level saved
off the grid moves to the next grid value in the pressed direction. Every
change goes through the player's own ♪ path (_applyVolume, then
MediaSync:setVolume), so the player's level display reacts to the buttons
as it does to its own controls. On the Kobo PulseAudio path that is the
device volume, applied at once with no restart. A press at a limit still
reaches that path (it clamps).

A sentence step moves to the start of the next or previous sentence, or of
the next or previous highlighted group when e-ink cue grouping merges short
cues (so every step shows on the page). It crosses into the neighboring
audio part of the book; past the last sentence it does nothing, and before
the first it restarts the first. Without sentence timing (a plain
audiobook) the press skips back or forward as the minified player's Back and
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
turns a page nor also runs the press choice. A press that closes a window
marked claims_page_release (the Playback speed sheet) is claimed the same way: the
window closes on the press, and its repeats and release go nowhere.

    local PageButtons = dofile(plugin_dir .. "pagebuttons.lua")
    PageButtons.install()                  -- once per process; later calls do nothing
    PageButtons.enabled(plugin)            -- the setting
    PageButtons.actsOnDown(plugin)         -- the setting Act on button down
    PageButtons.choice(plugin, "press")    -- the press select's choice (an entry of selects.press.choices)
    PageButtons.setChoice(plugin, "hold", "volume")
    PageButtons.player()                   -- the narration player the keys drive now, or nil
    PageButtons.isTop("RPgBack")           -- physical position of a normalized key
    PageButtons.isVolumeUp("RPgBack")      -- the key raises the volume, as seen now

@module pagebuttons
--]]

local PageButtons = {
    KEY = "page_buttons_audio",
    -- Also read by patches/2-physical-page-hold.lua, from the saved settings.
    DOWN_KEY = "page_buttons_on_down",
    -- Same threshold as patches/2-physical-page-hold.lua.
    HOLD_US = 550000,
    -- Volume repeat while a button is held (Button hold: Volume).
    REPEAT_S = 0.4,
    -- Keep the longer pause after a slow render.
    LATE_S = 0.1,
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

--- True when a press acts as the button goes down, and a hold does nothing.
function PageButtons.actsOnDown(store)
    return not (store and store.getSetting) or store:getSetting(PageButtons.DOWN_KEY, true) ~= false
end

local function find(select, id)
    for _, choice in ipairs(select.choices) do
        if choice.id == id then return choice end
    end
end

--- The choice a select has now: the saved one, else the
--- first (the default). A saved id that no longer exists reads as the
--- default.
function PageButtons.choice(store, name)
    local select = assert(PageButtons.selects[name], name)
    local get = store and store.getSetting
    if not get then return select.choices[1] end
    return find(select, store:getSetting(select.key)) or select.choices[1]
end

--- Saves a select's choice. False for an unknown name or id.
function PageButtons.setChoice(store, name, id)
    local select = PageButtons.selects[name]
    if not (select and find(select, id) and store and store.setSetting) then return false end
    store:setSetting(select.key, id)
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

local function foregroundPlayer()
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
                if inSession(w) then return w end
                return
            end
        end
    end
end

--- The narration player the page buttons drive now, or nil.
function PageButtons.player()
    local player = foregroundPlayer()
    if player and PageButtons.enabled(player.plugin) then return player end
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
        -- No sentence timing: skip as the minified player's Back / Skip do.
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
            ms:seekToTime(data[i].start_time, true)
            return
        end
        local path, timing = neighborPart(ms, 1)
        if path and ms._seekToOverlayFileTime then ms:_seekToOverlayFileTime(path, timing[1].start_time, true) end
        return
    end
    -- The first sentence of the current group, then the group before it.
    local first = idx
    while first > 1 and group(first - 1) == group(idx) do first = first - 1 end
    if first > 1 then
        local j = first - 1
        local previous = group(j)
        while j > 1 and group(j - 1) == previous do j = j - 1 end
        ms:seekToTime(data[j].start_time, true)
        return
    end
    local path, timing = neighborPart(ms, -1)
    if path and ms._seekToOverlayFileTime then
        ms:_seekToOverlayFileTime(path, lastGroupStart(ms, timing), true)
    else
        ms:seekToTime(data[1].start_time, true)
    end
end

-- ── The two selects ────────────────────────────────────────────────────
-- What a short press and a hold do, each a list of choices in the order the
-- selects show them; the first is the default. To add a choice, add one
-- entry here (to both selects: shared() below):
--   id        saved in the select's key; never rename one
--   text      its name in the select, also shown as the select's value
--   caption   optional: which button does what, under its name in the
--             Fern panel, when the name does not say
--   run(player, press)   does it; press.up: the volume-up button,
--             press.forward: the page-forward button
-- A hold choice may also set:
--   repeats   runs HOLD_US after the press, while the button is still down,
--             then every REPEAT_S while run returns true; the release stops
--             it (a hold released before the first run runs it once)
--   undo(player, press)  takes back an early run when the release shows a
--             short press after all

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

local function hasSpeed(player)
    return player._onSpeedTap and player._hasNarrationSpeed and player:_hasNarrationSpeed()
end

local function skip(seconds)
    return function(player, press)
        if press.forward then player:onSkipForward(seconds) else player:onSkipBack(seconds) end
    end
end

--- Bookmarks the narrated sentence (MediaSync:bookmarkCurrentSentence).
function PageButtons.bookmarkSentence(player)
    local ms = player.plugin and player.plugin.media_sync
    if ms and ms.bookmarkCurrentSentence then return ms:bookmarkCurrentSentence() end
    return false
end

-- The one caption of every choice that follows the page direction.
local FORWARD_BACK = _("Forward or back, as the button turns pages")
-- The one caption of Volume, on press and on hold.
local VOLUME = _("One button turns the volume up, the other down")

-- Choices offered by both selects, after each select's own. Captions only
-- where the name does not say which button does what. "Forward or back, as
-- the button turns pages" is said once, under Sentence (the default and the
-- first choice that follows the page direction); Skip and Chapter follow it
-- too and don't repeat it (R17).
local function shared()
    return {
        { id = "skip15", text = _("Skip 15 s"), run = skip(15) },
        { id = "skip30", text = _("Skip 30 s"), run = skip(30) },
        {
            id = "chapter", text = _("Chapter"),
            run = function(player, press)
                if press.forward then player:onNextChapter() else player:onPrevChapter() end
            end,
        },
        { id = "play_pause", text = _("Play/pause"), run = function(player) player:onPlayPause() end },
        {
            id = "speed", text = _("Speed"), caption = _("Volume-up button: faster. The other: slower"),
            run = function(player, press)
                if hasSpeed(player) then player:_onSpeedTap(press.up and 1 or -1) end
            end,
        },
        { id = "sleep_timer", text = _("Sleep timer"), run = function(player) player:onSleepTimer() end },
        { id = "bookmark", text = _("Bookmark sentence"), run = PageButtons.bookmarkSentence },
        { id = "narration", text = _("Back to narration"), run = function(player) player:onRefocus() end },
    }
end

local function sentence()
    return {
        id = "sentence", text = _("Sentence"),
        caption = FORWARD_BACK,
        run = function(player, press)
            require("logger").info("Page buttons audio:", press.forward and "next" or "previous", "sentence")
            PageButtons.stepSentence(player, press.forward)
        end,
    }
end

local function list(own)
    for _i, choice in ipairs(shared()) do own[#own + 1] = choice end
    return own
end

-- Headphones also work without a visible player. Untimed books keep the
-- minified player's skip intervals when Sentence is selected.
local function headphoneSkip(plugin, forward, seconds)
    local ms = plugin.media_sync
    if not seconds then
        local key = forward and "corner_skip_forward" or "corner_skip_back"
        seconds = plugin:getSetting(key, 15) == 30 and 30 or 15
    end
    if forward then ms:skipForward(seconds) else ms:skipBack(seconds) end
end

-- Follow the audible sentence, even when the highlight is a group or
-- hasn't caught up with a seek. The same seek paths preserve pause.
local function headphoneSentence(plugin, forward)
    local ms = plugin.media_sync
    local data = ms.timing_data
    if not (ms.overlay_mode and data and #data > 0) then
        return headphoneSkip(plugin, forward)
    end
    if not ms.media_engine then return end
    local pos = audiblePosition(ms.media_engine)
    -- Subtracting playback latency can put an exact cue boundary just
    -- below its timestamp. Bias comparisons only, never the seek target.
    local boundary = pos + 1e-9
    local idx = ms:_findSentenceAtTime(boundary)
    if not idx or not data[idx] then return end
    local start = data[idx].start_time
    if forward then
        if boundary >= start then idx = idx + 1 end
    elseif boundary < start + 3 then
        idx = idx - 1
    end
    if not data[idx] then
        local path, timing = neighborPart(ms, forward and 1 or -1)
        if path then
            -- A neighboring part may not have been sorted for playback yet.
            local target = timing[1].start_time
            for i = 2, #timing do
                local t = timing[i].start_time
                target = forward and math.min(target, t) or math.max(target, t)
            end
            return ms:_seekToOverlayFileTime(path, target, true)
        end
        if forward then return end
        idx = 1
    end
    -- Reach even a cue within the engine's 0.6 s tolerance for redundant
    -- seeks. Leave the Kindle restart guard and other controls alone.
    local target = data[idx].start_time
    ms:seekToTime(target, true, target ~= pos and require("device"):isKobo())
end

PageButtons.select_order = { "press", "hold" }
PageButtons.selects = {
    headphones = {
        key = "headphone_buttons",
        choices = {
            { id = "sentence", text = _("Sentence"), run = headphoneSentence },
            { id = "skip15", text = _("15 s back and forward"),
                run = function(plugin, forward) headphoneSkip(plugin, forward, 15) end },
            { id = "skip30", text = _("30 s back and forward"),
                run = function(plugin, forward) headphoneSkip(plugin, forward, 30) end },
        },
    },
    press = {
        key = "page_buttons_press",
        choices = list{
            sentence(),
            {
                id = "volume", text = _("Volume"),
                caption = VOLUME,
                run = stepVolume,
            },
        },
    },
    hold = {
        key = "page_buttons_hold",
        choices = list{
            {
                id = "volume", text = _("Volume"),
                caption = VOLUME,
                repeats = true, run = stepVolume, undo = restoreVolume,
            },
            {
                id = "play_speed", text = _("Play/pause, speed"),
                caption = _("Volume-up button: play or pause. The other: next speed"),
                run = function(player, press)
                    if press.up then
                        player:onPlayPause()
                    elseif hasSpeed(player) then
                        player:_onSpeedTap(1)
                    end
                end,
            },
            sentence(),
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

-- An interrupted hold must never restart or fall through to the page.
-- Keep only the claim until release (or the next down if release was lost).
local cancelled = {}
local function cancel(id, press)
    stopRepeat(press)
    pending[id], cancelled[id] = nil, true
end

-- A repeating hold choice: runs at the hold threshold, then repeats. The
-- closure is its own handle (UIManager:scheduleIn returns nothing).
local function startRepeat(id, press, event)
    local UIManager = require("ui/uimanager")
    local has_time, time = pcall(require, "ui/time")
    -- Leave a short input poll before every step. A zero delay lets
    -- UIManager drain both tasks before it calls Input:waitEvent.
    local poll_s = 0.01
    local due, armed, waiting
    local function schedule(delay, callback)
        press.timer = callback
        UIManager:scheduleIn(delay, callback)
    end
    local tick
    local function arm()
        armed = has_time and time.now()
        if due and armed - due > time.s(PageButtons.LATE_S) then
            due = nil
            return schedule(PageButtons.LATE_S - poll_s, arm)
        end
        -- Stock visits message queues only after all due tasks and
        -- repaints, just before polling input. Remove the probe after
        -- dispatch, even when the release cancels the step.
        if UIManager.insertZMQ and not waiting then
            local probe = { stop = function() end }
            function probe.waitEvent()
                UIManager:nextTick(function()
                    UIManager:removeZMQ(probe)
                    waiting = nil
                end)
            end
            waiting = UIManager:insertZMQ(probe)
        end
        schedule(poll_s, tick)
    end
    local function plan(delay)
        due = has_time and time.now() + time.s(delay)
        schedule(delay - poll_s, arm)
    end
    tick = function()
        press.timer = nil
        if pending[id] ~= press then return end
        if event._kobo_page_released then return cancel(id, press) end
        if PageButtons.player() ~= press.player then return end
        -- A repaint can delay the poll, or dispatching the first batch
        -- (e.g. rotation) can block while the release queues behind it.
        if waiting or (armed and time.now() - armed >= time.s(2 * poll_s)) then
            due = nil
            return arm()
        end
        press.steps = press.steps + 1
        local ok, more = pcall(press.on_hold.run, press.player, press)
        if not ok then
            require("logger").warn("Page buttons audio failed:", more)
            return
        end
        -- Nothing more to do (a volume limit, shown once): no repeat.
        if more then plan(PageButtons.REPEAT_S) end
    end
    plan(PageButtons.HOLD_US / 1000000)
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

-- The window in front, or nil. Toasts and the shared Undo bar don't count:
-- the Undo passes a page press on to the window beneath it.
local function topWindow(UIManager)
    local stack = UIManager._window_stack
    if type(stack) ~= "table" then return nil end
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if type(w) == "table" and not w.invisible and not w.toast and w.name ~= "kobo_undo" then return w end
    end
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
            pending[id], cancelled[id] = nil, nil
            for _, pressed in pairs(key.modifiers or {}) do
                if pressed then return handleInputEvent(self, event, ...) end
            end
            local player = foregroundPlayer()
            if player and not PageButtons.enabled(player.plugin) then
                if player._minimized == false then player:onMinimize(true) end
                player = nil
            end
            if not player then
                -- A window that closes on a page press (the Playback speed sheet) takes
                -- the whole press with it: its repeats and release are
                -- swallowed, so a hold that closed it neither turns the page
                -- nor steps the volume once the player is in front again.
                local front = topWindow(self)
                local result = handleInputEvent(self, event, ...)
                if front and front.claims_page_release and front.closed then
                    pending[id] = { claimed_only = true }
                end
                return result
            end
            local on_press = PageButtons.choice(player.plugin, "press")
            local read_on = player.plugin.media_sync.state == "paused"
                and (on_press.id == "sentence" or on_press.id == "volume")
            local on_down = PageButtons.actsOnDown(player.plugin)
            if on_down and read_on then
                pending[id] = { passed_on = true }
                if player._minimized == false then player:onMinimize(true) end
                return handleInputEvent(self, event, ...)
            end
            local press = {
                player = player, down = stamp(event), up = PageButtons.isVolumeUp(name),
                page_press = read_on and event or nil,
                forward = name:find("Fwd", 1, true) ~= nil,
                on_press = on_press,
                on_hold = PageButtons.choice(player.plugin, "hold"),
                volume = player.volume_pct or 100, steps = 0,
            }
            if on_down then
                -- Claimed first: the choice may open a window or end the session.
                pending[id] = { claimed_only = true }
                local ok, err = pcall(release, press, false)
                if not ok then require("logger").warn("Page buttons audio failed:", err) end
                return
            end
            pending[id] = press
            if press.on_hold.repeats then startRepeat(id, press, event) end
            return
        end
        if cancelled[id] then
            if event.handler == "onKeyRelease" then cancelled[id] = nil end
            return
        end
        local press = pending[id]
        if not press then return handleInputEvent(self, event, ...) end
        if press.claimed_only or press.passed_on then
            if event.handler ~= "onKeyRelease" then return end
            pending[id] = nil
            -- The page-hold patch ends its press on the release.
            if press.passed_on then return handleInputEvent(self, event, ...) end
            return
        end
        if event.handler == "onKeyRelease" then
            pending[id] = nil
            stopRepeat(press)
            -- The session may have ended while the button was down.
            if PageButtons.player() ~= press.player then return end
            local up = stamp(event)
            local held = press.down and up and up - press.down >= PageButtons.HOLD_US or false
            if press.page_press and not held then
                if press.steps > 0 and press.on_hold.undo then press.on_hold.undo(press.player, press) end
                if press.player._minimized == false then press.player:onMinimize(true) end
                handleInputEvent(self, press.page_press, ...)
                return handleInputEvent(self, event, ...)
            end
            local ok, err = pcall(release, press, held)
            if not ok then require("logger").warn("Page buttons audio failed:", err) end
        end
        -- Repeats of a claimed press are swallowed.
    end
    return true
end

return PageButtons
