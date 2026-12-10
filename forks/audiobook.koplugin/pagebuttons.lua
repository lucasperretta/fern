--[[--
Physical page buttons control narration audio while the player is in front.

With the setting on (`page_buttons_audio`, on by default), while a narration
session is playing or paused and its player (bar, corner player or full
player) is the front window:

    top button     press: volume up     hold: play / pause
    bottom button  press: volume down   hold: next quick speed

The volume step and path are the player's own ♪ buttons (_applyVolume ±10,
applied through MediaSync:setVolume, which restarts the pipeline at the
audible position). The speed step is a tap on the speed button
(_onSpeedTap: the next faster quick speed, wrapping past the fastest).

Anything else (setting off, no session, text-to-speech, a menu or dialog in
front, keys with modifiers, the screensaver) goes on to the keys' usual
handlers untouched, including the physical page-hold patch
(patches/2-physical-page-hold.lua) when it is installed.

"Top" and "bottom" are physical, in the current orientation. KOReader names
a page key after its direction: the Kobo's codes 193/194 become RPgBack /
RPgFwd, swapped when page-turn buttons are inverted (all, or the right
side only), then swapped again by the rotation map in the clockwise and
upside-down orientations, so that, uninverted, the Back key is the one on
top in portrait and on the left in landscape (frontend/device/input.lua,
"assuming PgBack is on TOP"). Undoing the inversion therefore gives the
physical position: Back XOR inverted = top. In landscape both buttons sit
on one edge and the left one counts as top.

A hold is classified on release, like the page-hold patch: from the press
and release timestamps that patch adds to the key events
(_kobo_page_time, microseconds), else from the dispatch time; at least
HOLD_US is a hold. A claimed press is never passed on, so a hold neither
turns a page nor also changes the volume.

    local PageButtons = dofile(plugin_dir .. "pagebuttons.lua")
    PageButtons.install()                  -- once per process; later calls do nothing
    PageButtons.enabled(plugin)            -- the setting
    PageButtons.player()                   -- the narration player the keys drive now, or nil
    PageButtons.isTop("RPgBack")           -- physical position of a normalized key

@module pagebuttons
--]]

local PageButtons = {
    KEY = "page_buttons_audio",
    -- Same threshold as patches/2-physical-page-hold.lua.
    HOLD_US = 550000,
    -- The player's ♪ buttons step 10 %.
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

function PageButtons.act(player, top, held)
    local logger = require("logger")
    logger.info("Page buttons audio:", top and "top" or "bottom", held and "hold" or "press")
    if held then
        if top then
            player:onPlayPause()
        elseif player._onSpeedTap and player._hasNarrationSpeed and player:_hasNarrationSpeed() then
            player:_onSpeedTap(1)
        end
    elseif player.on_volume then
        player:_applyVolume(top and PageButtons.VOLUME_STEP or -PageButtons.VOLUME_STEP)
    end
end

-- Claimed presses, by hardware code (from the page-hold patch) or key name.
local pending = {}
PageButtons._pending = pending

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
            pending[id] = nil
            for _, pressed in pairs(key.modifiers or {}) do
                if pressed then return handleInputEvent(self, event, ...) end
            end
            local player = PageButtons.player()
            if not player then return handleInputEvent(self, event, ...) end
            pending[id] = { player = player, top = PageButtons.isTop(name), down = stamp(event) }
            return
        end
        local press = pending[id]
        if not press then return handleInputEvent(self, event, ...) end
        if event.handler == "onKeyRelease" then
            pending[id] = nil
            -- The session may have ended while the button was down.
            if PageButtons.player() ~= press.player then return end
            local up = stamp(event)
            local held = press.down and up and up - press.down >= PageButtons.HOLD_US or false
            local ok, err = pcall(PageButtons.act, press.player, press.top, held)
            if not ok then require("logger").warn("Page buttons audio failed:", err) end
        end
        -- Repeats of a claimed press are swallowed.
    end
    return true
end

return PageButtons
