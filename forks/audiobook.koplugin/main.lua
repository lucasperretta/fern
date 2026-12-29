--[[--
Audiobook TTS Plugin with Word Highlight Sync Read-Along
Provides text-to-speech with synchronized word highlighting.

@module koplugin.audiobook
--]]

-- CRITICAL: Only require() modules that have existed in every KOReader version.
-- If ANY top-level statement throws, KOReader's pcall(dofile, "main.lua") fails
-- and the plugin vanishes from menus entirely -- no error shown to the user.
-- Newer / optional modules (Dispatcher) and plugin dofile() submodules are
-- loaded inside init() where failures are caught and reported gracefully.
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
-- Prefer plugin-local catalogs (l10n/fr, l10n/es); fall back to core gettext.
do
    local dir = (debug.getinfo(1, "S").source or ""):match("^@(.*/)") or "./"
    package.path = dir .. "?.lua;" .. package.path
end
local _
do
    local ok_gt, gt = pcall(require, "audiobook_gettext")
    if ok_gt then
        _ = gt
    else
        _ = require("gettext")
    end
end

-- Forward-declared module-level locals.  Populated by init() Phase 1.
-- Every function in this file can reference them as upvalues; they start
-- as nil and become usable after init() succeeds.
local Device, UIManager, InfoMessage, T, Time
local BtUI, BtMediaControl, BugReport, MenuBuilder, Utils, Updater
local SessionRecorder
local PLUGIN_PATH

-- Keep the plugin usable on its own and if a Fern patch was removed.
local function fernModule(name)
    local key = "fern_"..name:lower()
    if package.loaded[key] then return package.loaded[key] end
    local ok, module = pcall(function()
        return dofile(require("datastorage"):getDataDir().."/patches/Fern"..name..".lua")
    end)
    if ok and type(module) == "table" then return module end
end

--- Plugin debug.log (included in bug reports). No book text. Never throws.
local function dlog(...)
    local DL = package.loaded["audiobook_debuglog"]
    if DL and DL.log then
        pcall(DL.log, ...)
    end
end

local Audiobook = WidgetContainer:extend{
    name = "audiobook",
    is_doc_only = false,
}

-- Shared by the browser and reader until KOReader next starts.
local bluetooth_manually_off = false
-- What set the hold: "off" (Bluetooth turned off by hand) or "disconnect" (the
-- saved headset disconnected, the radio left on). Home and wake need the distinction.
local bluetooth_hold_origin = nil
local bluetooth_action = 0
-- On was tapped, Play got Bluetooth or a scan ran to its end: whoever gives up later leaves it on. Until the next Off
-- by hand, or a sleep that turns it off.
local bluetooth_kept_on = false
-- When On was tapped, until it has its answer: a sleep before that hands it to the wake.
local bluetooth_turning_on = nil
-- That On, with what stood here before it, so that its Cancel takes back nothing else. nil as soon as anything else
-- keeps Bluetooth on.
local bluetooth_on = nil
-- A book or Home can close while it sleeps, or while its wake turns Bluetooth back on. The next one goes on from these:
-- the window that sleeps, from Suspend to Resume, and the turn-on of the last wake until it has an answer.
local bluetooth_asleep, bluetooth_restore = nil, nil
-- An On that was canceled while it turned Bluetooth on, when nobody else wanted that: until its turn-on has ended, a
-- sleep has turned it off or something else wants Bluetooth. No wake must bring it back.
local bluetooth_withdrawn = false
-- A Play that turns Bluetooth on only for its Choose a device: canceling that list turns it off again (the maintainer's
-- choice). `canceled` until that off; nil as soon as anything else wants Bluetooth.
local bluetooth_for_list = nil
-- The plugin of the window that opened last. It may want Bluetooth already when a closed one gives up.
local bluetooth_window = nil
-- The one look that _turnBluetoothOffLater has planned.
local bluetooth_look = nil
-- This Kobo supports Automatic Bluetooth: true once btmanager.lua has said so.
local automatic_bluetooth = false
-- The last sleep that turned the radio off and so dropped every link: a new table at each such wake, with the
-- headset in `restored` once that wake's reconnect worked. Only a note, for a status bar that shows its Bluetooth
-- mark before it asks the radio.
local bluetooth_sleep = nil
-- The Sleep timer of the book that closed last, until the next book is ready or Home starts.
local closed_sleep_timer = nil
-- The plugin whose Sleep timer runs, of Home or of a book, also when its window is gone.
local sleep_timer_holder = nil
-- The clock as the Kobo fell asleep, until it wakes. Followed from the first Sleep timer on.
local asleep_since, follows_sleep = nil, false

--- The Background Bluetooth wake trial (wakewrite.lua), once it was on at a
--- sleep; else nil, and every power-on, power-off and sleep is as without it.
local function wakeWrite() return package.loaded["audiobook_wakewrite"] end
--- True when no driver write of that trial runs (any more).
local function finishWakeWrite(who)
    local trial = wakeWrite()
    return not trial or trial.finish(who)
end

function Audiobook:bluetoothTurnedOffByUser()
    return bluetooth_hold_origin == "off"
end

function Audiobook:allowReadAlongBluetooth(action)
    return not bluetooth_manually_off and not self._bt_closed and not self._bt_suspended
        and (not action or action == bluetooth_action)
end

function Audiobook:currentReadAlongBluetoothAction()
    return bluetooth_action
end

function Audiobook:keepBluetoothOn(on_tapped, by_list)
    bluetooth_on = on_tapped and { kept = bluetooth_kept_on, turning_on = bluetooth_turning_on } or nil
    bluetooth_kept_on, bluetooth_withdrawn = true, false
    if not by_list then bluetooth_for_list = nil end
    if on_tapped then bluetooth_turning_on = require("ui/time").now() end
    return bluetooth_on
end

function Audiobook:bluetoothKeptOn()
    return bluetooth_kept_on
end

function Audiobook:lastBluetoothSleep()
    return bluetooth_sleep
end

--- A window that opens during a sleep sleeps too, so its wake turns Bluetooth back on, and nothing before it.
function Audiobook:_takeUpBluetoothSleep()
    bluetooth_window = self
    Device.fernBluetoothOffByUser = self.bluetoothTurnedOffByUser
    local dialog = Device.fern_dialog_bluetooth
    Device.fern_dialog_bluetooth = nil
    self.bt_manager.powerGivenUp = function() self:bluetoothGivenUp() end
    local before = bluetooth_asleep
    if before then
        bluetooth_asleep, self._bt_suspended = self, true
        self._bt_off_for_sleep, self._bt_off_failed_for_sleep = before._bt_off_for_sleep, before._bt_off_failed_for_sleep
        -- No window was open at the wake, such as while a locked document asks for its password: this one wakes now.
        if not Device.screen_saver_mode then
            UIManager:nextTick(function() -- unless it closed since, or a new sleep began
                if bluetooth_asleep == self and not self._bt_closed and not Device.screen_saver_mode then self:onResume() end
            end)
        end
    elseif bluetooth_restore and bluetooth_restore.action == bluetooth_action then
        self:_restoreBluetoothAfterSleep(bluetooth_restore.how)
    elseif dialog and not self:bluetoothTurnedOffByUser() then
        -- The early driver write can fail or return before BlueZ is ready.
        self:_restoreBluetoothAfterSleep("native")
    end
end

function Audiobook:_cancelBluetoothWork()
    local disconnect = self._bt_disconnect_attempt
    self._bt_disconnect_attempt = nil
    if disconnect and disconnect.stop_query then disconnect.stop_query() end
    local attempt = self._bt_connect_attempt
    self._bt_connect_attempt = nil
    if type(attempt) == "table" and attempt.stop_pairing then attempt.stop_pairing() end
    -- The Choose a device dialog leaves its waiting state when its attempt is withdrawn.
    if type(attempt) == "table" and attempt.on_canceled then attempt.on_canceled() end
    if self.bt_manager then
        self.bt_manager:cancelReadAlongBluetooth()
        if self._bt_scan then self._bt_scan() end
    end
    if self._bt_connect_notice then
        UIManager:close(self._bt_connect_notice)
        self._bt_connect_notice = nil
    end
end

function Audiobook:_closeHeadphonePicker(reason)
    if BtUI and BtUI.closeHeadphonePicker then return BtUI.closeHeadphonePicker(self, reason) end
    return false
end

--- Open the Choose a device dialog without a queued sentence (manual entry).
-- Connecting returns to the reader; it never starts narration.
function Audiobook:openHeadphonePicker()
    local bt = self.bt_manager
    if not (BtUI and bt and bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth()) then
        return false
    end
    if self._bt_closed or self._bt_suspended then return false end
    return BtUI.showPlaybackDevicePicker(self, nil) ~= nil
end

--- The driver registers hci0 while its Bluetooth function is on.
local function bluetoothAdapterPresent()
    local uevent = io.open("/sys/class/bluetooth/hci0/uevent", "r")
    if not uevent then return false end
    uevent:close()
    return true
end

--- The driver takes no off before its adapter is there, and once a turn-on is given up nobody waits for that adapter any
--- more. So whoever wants Bluetooth off before that looks once, when the adapter has had its time. A later look replaces
--- the one that still waits.
function Audiobook:_turnBluetoothOffLater()
    if bluetooth_look then UIManager:unschedule(bluetooth_look) end
    bluetooth_look = function()
        bluetooth_look = nil
        self:bluetoothGivenUp(false, true)
    end
    UIManager:scheduleIn(4, bluetooth_look)
end

function Audiobook:holdReadAlongBluetooth(hold, origin)
    finishWakeWrite("a change by hand") -- before it withdraws the wake's power-on
    if hold ~= nil then
        bluetooth_withdrawn = false
        if origin ~= "list" then bluetooth_for_list = nil end -- a pick in Choose a device can still fail
        bluetooth_manually_off = hold
        bluetooth_hold_origin = hold and (origin or "off") or nil
    end
    -- Off ends every wish before it. But a scan that Forget device ends was not given up.
    -- A Disconnect too comes after an On that is still open: the next sleep must not end that hold for the On.
    if hold then bluetooth_turning_on = nil end
    if hold and bluetooth_hold_origin == "off" then
        bluetooth_kept_on = false
        -- Cancel also drops the callback that clears this wake on Home.
        self._wake_route, self._wake_readalong = nil, nil
    elseif self._bt_scan then self:keepBluetoothOn() end
    if hold then
        if self._audiobook_start_notice and self._audiobook_start_notice.fern then
            self._audiobook_start_notice.run("cancel")
        end
        self._audiobook_pending_start = nil
        self:_closeHeadphonePicker("off")
    end
    bluetooth_action = bluetooth_action + 1
    self:_cancelBluetoothWork()
    self._bt_wake_request = nil
    if hold and bluetooth_hold_origin == "off" and not bluetoothAdapterPresent() then self:_turnBluetoothOffLater() end
    return bluetooth_action
end

--- On has its answer. That is no new change by hand: a Play or another request since the On goes on. `failed`: the
--- Off before it holds again.
function Audiobook:liftBluetoothHold(failed)
    bluetooth_turning_on = nil
    if failed then bluetooth_kept_on = false else bluetooth_manually_off, bluetooth_hold_origin = false, nil end
end

--- On was tapped and has no answer yet. None takes longer than 40 seconds, not even one that waits for Wi-Fi's worker.
function Audiobook:bluetoothTurningOn()
    local time = require("ui/time")
    return bluetooth_turning_on ~= nil and time.now() - bluetooth_turning_on < time.s(40)
end

--- What BlueZ answers. An error text or nothing when it doesn't answer within `ms`.
local function askBlueZ(ms, question)
    local pipe = io.popen("dbus-send --system --print-reply --reply-timeout=" .. ms .. " --dest=org.bluez " .. question .. " 2>&1")
    local answer = pipe and pipe:read("*a") or ""
    if pipe then pipe:close() end
    return answer
end

--- The sleep decision needs the difference between a lost link and a failed query.
function Audiobook:_pausedLink(address, ms)
    if not address:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then return end
    local path = "/org/bluez/hci0/dev_" .. address:gsub(":", "_")
    local reply = askBlueZ(ms, path .. ' org.freedesktop.DBus.Properties.Get string:"org.bluez.Device1" string:"Connected"')
    if reply:find("boolean true", 1, true) then return true end
    if reply:find("boolean false", 1, true) then return false end
end

--- On already? No answer counts as on. After a Play that was canceled early the adapter is there, but off.
function Audiobook:_bluetoothMayBeOn()
    return bluetoothAdapterPresent() and not self.bt_manager._readalong_power
        and not askBlueZ(400, '/org/bluez/hci0 org.freedesktop.DBus.Properties.Get string:"org.bluez.Adapter1" string:"Powered"')
            :find("boolean false", 1, true)
end

--- A Play is about to turn Bluetooth on, because it is off or its power check had no answer in time: is it on, or does
--- anybody want it already?
function Audiobook:_bluetoothAskedFor()
    if self:bluetoothTurningOn() then return true end
    local off = self:bluetoothTurnedOffByUser()
    -- Asked once more. A scan that ran to its end, or a Play, leaves Bluetooth on although the Off before it is still noted.
    if (bluetooth_kept_on or not off) and self:_bluetoothMayBeOn() then return true end
    if off then return false end
    -- A window that has just opened turns it on in a moment, also after a wake whose turn-on went with the last window.
    if self._bt_opening and self.bt_manager:autoReadAlongBluetoothEnabled(self) then return true end
    local network = package.loaded["ui/network/manager"]
    local quiet = type(network) == "table" and network.quietWifi
    return self._bt_restore_pending or self.bt_manager._restore_request or quiet and (quiet.recovery or quiet.bluetooth)
end

--- On is about to be tapped: is Bluetooth on, or wanted, without it?
function Audiobook:bluetoothWantedBeforeOn()
    return self:_bluetoothMayBeOn() or self:_bluetoothAskedFor()
end

--- An On was canceled before Bluetooth was on. `on`: what keepBluetoothOn returned for it. An Off by hand before it
--- still holds, and a Play or a scan that waits for the same turn-on goes on. `wanted_before`: bluetoothWantedBeforeOn
--- as it was at the tap.
function Audiobook:withdrawBluetoothOn(on, wanted_before)
    if not on or on ~= bluetooth_on then return end
    bluetooth_on, bluetooth_turning_on, bluetooth_kept_on = nil, on.turning_on, on.kept
    bluetooth_withdrawn = not (wanted_before or on.kept)
    -- The Play that waits is Bluetooth's only user now, as if there had been no On: its Choose a device gives it back.
    local play = self._audiobook_start_notice
    if play and not on.kept and not self:_bluetoothAskedFor() then
        bluetooth_for_list = { play = play, was_off = self:bluetoothTurnedOffByUser() or nil }
    end
end

--- The turn-on of a canceled On has ended. The driver takes no off before that: it goes off now, unless anything else
--- wants Bluetooth. `requests`: who waited for that turn-on, `canceled` the canceled ones among them. False when it
--- could not go off.
function Audiobook:endWithdrawnBluetoothOn(requests, canceled)
    bluetooth_withdrawn = false
    local owner = self._bt_closed and bluetooth_window or self
    local bt = owner.bt_manager
    if bluetooth_kept_on or bluetooth_asleep or bt._restore_request or owner._bt_connect_attempt
            or owner._bt_restore_pending and not self:bluetoothTurnedOffByUser() then return true end
    -- A scan can be its only user now, as if it had turned Bluetooth on: then its Cancel turns it off.
    local scan = owner._bt_scan and owner._bt_settings_scan
    if scan and scan.power then scan.power.borrowed = true end
    for _, list in ipairs({ requests or {}, bt._readalong_power or {} }) do
        for _, request in ipairs(list) do
            if not canceled[request.active] and request.active() then return true end
        end
    end
    if owner._bt_scan then return true end
    local off = self:giveBluetoothBack()
    if owner._bt_refresh_settings then owner:_bt_refresh_settings() end
    return off
end

--- Choose a device closed. `was`: its state until then.
function Audiobook:deviceListClosed(reason, was)
    local note = bluetooth_for_list
    if not note then return end
    local reconnect = self.bt_manager._restore_request -- of this Play, for headphones that were in use elsewhere
    -- A canceled or failed Pair leaves no connection to keep. The return
    -- path still checks for other owners, live audio and a link without audio.
    if reason == "connected" or reconnect and reconnect.sent then
        bluetooth_for_list = nil
        return
    end
    note.canceled = true
    local function giveBack()
        if bluetooth_for_list ~= note or not note.canceled then return end
        -- A new Play has Bluetooth already. Its list takes the note over.
        if self._audiobook_start_notice then return UIManager:scheduleIn(0.5, giveBack) end
        self:_giveListBluetoothBack()
    end
    UIManager:tickAfterNext(giveBack) -- the driver's write holds the screen: the list goes away first
end

--- Also before a sleep, or its wake would turn Bluetooth back on.
function Audiobook:_giveListBluetoothBack()
    if not (bluetooth_for_list and bluetooth_for_list.canceled) then return end
    local note = bluetooth_for_list
    bluetooth_for_list, bluetooth_kept_on = nil, false
    self:bluetoothGivenUp(true)
    -- Selecting a device released the manual Off. Restore that choice
    -- only when the borrowed radio actually went back off.
    if note.was_off and not bluetooth_kept_on and not bluetoothAdapterPresent() then
        bluetooth_manually_off, bluetooth_hold_origin = true, "off"
    end
end

--- A sleep begins while the turn-on of a canceled On still runs: does nothing else want Bluetooth? Then the wake leaves
--- it off (onResume). Asked before the sleep ends every request.
function Audiobook:_onlyWithdrawnOnLeft()
    local bt = self.bt_manager
    return bt and not (self._audiobook_start_notice or self._bt_scan or self._bt_connect_attempt or bt._restore_request
        or self._bt_restore_pending and not self:bluetoothTurnedOffByUser() or self:bluetoothTurningOn()
        or bt:autoReadAlongBluetoothEnabled(self) or bluetoothAdapterPresent() and next(bt:readAlongPulseRoutes()))
end

--- A sleep cut an On short. That is its answer: the wake turns Bluetooth on, as if it had been on before the sleep.
function Audiobook:_handBluetoothOnToWake()
    if not self:bluetoothTurningOn() then return end
    self:liftBluetoothHold()
    local bt = self.bt_manager
    self._bt_off_for_sleep = self._bt_off_for_sleep or bt.hasNativePulse and bt:hasNativePulse() and "native" or "direct"
    logger.warn("Audiobook: Suspend — Bluetooth was turning on by hand: the wake goes on with it")
end

function Audiobook:init()
    -- ── Phase 1: Load ancillary modules ─────────────────────────────
    -- These are loaded here (not at module top level) because a failed
    -- top-level require/dofile makes KOReader silently drop the entire
    -- plugin.  Loading them inside init() lets us catch errors and still
    -- show a menu entry with a helpful error message.
    --
    -- The forward-declared module-level locals (Device, UIManager, etc.)
    -- are assigned here.  All functions defined below this point see the
    -- assignments through their upvalue references.
    local load_ok, load_err = pcall(function()
        Device = require("device")
        UIManager = require("ui/uimanager")
        InfoMessage = require("ui/widget/infomessage")
        T = require("ffi/util").template
        Time = require("ui/time")

        -- Kill audio pipelines orphaned by a previous KOReader instance.
        -- Playback (and the A2DP keepalive, which is infinite) runs as
        -- detached background processes: if KOReader is killed or crashes
        -- they keep playing, and the next session's audio mixes on top.
        -- The patterns are specific to this plugin's pipelines.
        if Device:isKindle() then
            -- [c]/[f] character classes keep the pattern from matching the
            -- pkill wrapper shell's own cmdline.
            os.execute("pkill -f 'mixersink stream-type=Musi[c]' 2>/dev/null")
            os.execute("pkill -f 'audiobook.koplugin/bin/[f]fmpeg' 2>/dev/null")
        end

        -- Resolve plugin directory from self.path (set by KOReader's plugin
        -- loader) with a debug.getinfo fallback for dev/testing.
        local _utils_dir = self.path and (self.path .. "/")
            or debug.getinfo(2, "S").source:match("^@(.*/)[^/]*$")
            or "./"
        -- Collapse double slashes and ensure exactly one trailing slash.
        _utils_dir = _utils_dir:gsub("//+", "/"):gsub("/+$", "") .. "/"
        PLUGIN_PATH = _utils_dir

        -- Load each submodule independently so a failure in one
        -- (e.g. btui.lua) doesn't prevent BugReport from loading.
        local function try_dofile(path)
            local ok, mod = pcall(dofile, path)
            if ok then return mod end
            logger.warn("Audiobook: failed to load", path, ":", mod)
            return nil
        end
        -- Prefer *.fix25.lua / *.v25.lua when present (Boox MTP often fails to
        -- overwrite large same-name files; unique names always land).
        local function try_dofile_v25(name)
            return try_dofile(_utils_dir .. name .. ".fix31.lua")
                or try_dofile(_utils_dir .. name .. ".fix30.lua")
                or try_dofile(_utils_dir .. name .. ".fix29.lua")
                or try_dofile(_utils_dir .. name .. ".fix28.lua")
                or try_dofile(_utils_dir .. name .. ".fix27.lua")
                or try_dofile(_utils_dir .. name .. ".fix26.lua")
                or try_dofile(_utils_dir .. name .. ".fix25.lua")
                or try_dofile(_utils_dir .. name .. ".v25.lua")
                or try_dofile(_utils_dir .. name .. ".lua")
        end
        BtUI = try_dofile(_utils_dir .. "btui.lua")
        BtMediaControl = try_dofile_v25("btmediacontrol")
        BugReport = try_dofile(_utils_dir .. "bugreport.lua")
        MenuBuilder = try_dofile(_utils_dir .. "menubuilder.lua")
        Utils = try_dofile(_utils_dir .. "utils.lua")
        SessionRecorder = try_dofile(_utils_dir .. "sessionrecorder.lua")
        -- Real sleep after a long pause on the listening lock screen. Loaded
        -- once per run: its wake flag must outlive a reader reopen.
        if not package.loaded["audiobook_pausedsleep"] then
            package.loaded["audiobook_pausedsleep"] = try_dofile(_utils_dir .. "pausedsleep.lua")
        end
        -- The listening lock screen (power button and sleep cover while
        -- narration plays). One per run: it holds the power hook.
        if not package.loaded["audiobook_lockscreen"] then
            package.loaded["audiobook_lockscreen"] = try_dofile(_utils_dir .. "lockscreen.lua")
        end
        -- Page buttons control narration audio while the player is in front.
        local PageButtons = try_dofile(_utils_dir .. "pagebuttons.lua")
        if PageButtons then pcall(PageButtons.install) end
        -- Its selects (what a press and a hold do) for the settings menu.
        self._page_buttons = PageButtons
        -- Persistent debug ring for Android/Boox (included in bug reports).
        local DebugLog = try_dofile(_utils_dir .. "debuglog.lua")
        if DebugLog and DebugLog.init then
            pcall(function() DebugLog.init(_utils_dir) end)
            self._debug_log = DebugLog
            package.loaded["audiobook_debuglog"] = DebugLog
        end
    end)
    if not load_ok then
        logger.warn("Audiobook: module loading failed:", load_err)
        self._init_error = tostring(load_err)
        -- Still register the menu so the user sees *something*.
        pcall(function() self.ui.menu:registerToMainMenu(self) end)
        return
    end
    self:_dropRemovedSettings()
    -- Home is back: a timer started on Home goes on here after its book closed, and one
    -- that still runs because a book did not open.
    if not self.ui.document then
        self:_takeUpSleepTimer()
        self:_takeUpRunningSleepTimer()
    end

    -- ── Phase 2: Register menu and dispatcher actions ───────────────
    -- Register the menu so the plugin always appears, even if heavy
    -- submodule loading (Phase 3) fails.  Callbacks check self._init_ok.
    self.ui.menu:registerToMainMenu(self)
    self:onDispatcherRegisterActions()

    -- Heavy initialization is wrapped in pcall so a crash in any
    -- submodule (e.g. FFI on Android, missing library) doesn't
    -- prevent the plugin from showing in the menu at all.
    local ok, err = pcall(function() self:_initSubmodules() end)
    if not ok then
        logger.warn("Audiobook: init failed:", err)
        self._init_error = tostring(err)
        return
    end
    self._init_ok = true

    -- ── Bluetooth stack restore (Kobo BlueZ; issue #93) ─────────────
    -- koreader.sh kills bluetoothd and bluealsa when KOReader starts
    -- from Nickel, and nothing restarts them -- not inside KOReader,
    -- and not after returning to Nickel either.  When the user has a
    -- saved BT device, bring the stack back up and reconnect it.
    -- Deferred so init stays responsive; the call itself returns
    -- immediately when there is nothing to do.
    pcall(function()
        if Device:isKobo() and self.bt_manager then
            -- Home and a newly opened book have separate managers but share
            -- one radio. Only the newest player can finish automatic startup.
            local startup, action, document = {}, bluetooth_action, self.ui.document
            local radio = self.bt_manager
            local manager = package.loaded["ui/network/manager"]
            local wake = type(manager) == "table" and manager.quietWifi
            if wake and wake.joinBluetoothPower then wake:joinBluetoothPower(radio) end
            Audiobook._bluetooth_startup = startup
            self:_takeUpBluetoothSleep()
            self._bt_opening = true
            local function restore()
                self._bt_opening = nil
                if startup ~= Audiobook._bluetooth_startup or not self:allowReadAlongBluetooth(action)
                        or self.bt_manager ~= radio or not self.ui or self.ui.document ~= document then return end
                local network = package.loaded["ui/network/manager"]
                local quiet = type(network) == "table" and network.quietWifi
                if quiet and (quiet.exiting or quiet.suspended) then return end
                -- Let the Wi-Fi wake retry finish with idle Bluetooth off,
                -- then let its power-on worker finish before reconnecting.
                if quiet and (quiet.recovery or quiet.bluetooth) then
                    UIManager:scheduleIn(0.5, restore)
                    return
                end
                pcall(radio.restoreSavedDevice, radio, self)
            end
            UIManager:scheduleIn(2, restore)
        end
    end)

    -- Install SleepCover event override so we can prevent device suspend
    -- while audio is playing (when the user enables the setting).
    self:_installSleepCoverOverride()
    -- A short power press while narration plays locks the screen instead.
    local LockScreen = package.loaded["audiobook_lockscreen"]
    if LockScreen then pcall(LockScreen.install, self) end

    -- If the user chose "Play aligned/enriched audiobook" from the browser,
    -- the FileManager plugin instance stored a pending request before ReaderUI
    -- loaded. Handle it now that we have a document.
    self:_checkPendingAlignedStart()

    if self.ui.highlight and self.ui.highlight.addToHighlightDialog then
        self.ui.highlight:addToHighlightDialog("16_play_aligned", function(this)
            return {
                text = _("Play aligned audiobook from here"),
                callback = function()
                    if not self._init_ok then
                        self:_showInitError()
                        return
                    end
                    local selected_text = self:_snapshotSelectedText(this.selected_text)
                    this:onClose()
                    self:_playAfterSelectionCloses(selected_text)
                end,
            }
        end)
    end

    -- Single-word dictionary popup buttons.  KOReader 2026.07
    -- (koreader/koreader#15184) removed the DictButtonsReady broadcast in
    -- favor of a registration API; on older releases onDictButtonsReady()
    -- below still receives the event and appends the same action.
    self:_registerDictButtons()
end

--[[--
Register "Play aligned audiobook from here" in the
single-word dictionary popup via ReaderDictionary:addToDictButtons (KOReader
>= 2026.07).  No-op on older KOReader, where the DictButtonsReady event is
still broadcast and handled by onDictButtonsReady().

The button uses conditional = true: a transient row appended at the end,
mirroring the old table.insert(buttons, ...) placement.
--]]
function Audiobook:_registerDictButtons()
    if not (self.ui.dictionary and self.ui.dictionary.addToDictButtons) then
        return
    end
    local plugin = self

    self.ui.dictionary:addToDictButtons({
        id = "audiobook_play_aligned",
        text = _("Play aligned audiobook from here"),
        font_bold = false,
        conditional = true,
        show_func = function(dict_popup)
            return plugin._init_ok and not dict_popup.is_wiki
                and not dict_popup.is_wiki_fullpage
        end,
        callback = function(dict_popup)
            local selected_text = nil
            if dict_popup.highlight and dict_popup.highlight.selected_text then
                selected_text = plugin:_snapshotSelectedText(dict_popup.highlight.selected_text)
            end
            UIManager:close(dict_popup)
            plugin:_playAfterSelectionCloses(selected_text)
        end,
    })
end

--- Load btmanager.lua so that a "yes" to whether this Kobo supports Automatic
--- Bluetooth is kept while Fern runs: the files it depends on belong to the
--- firmware, and asking takes a process, also at every wake before the page is
--- drawn. A "no" is asked again. Home and each book load a manager of their
--- own, and each one still finds its Bluetooth stack (getStackType).
local function loadBluetoothManager(path)
    local bt = dofile(path .. "btmanager.lua")
    local supports = bt.supportsAutoReadAlongBluetooth
    bt.supportsAutoReadAlongBluetooth = function(manager)
        if automatic_bluetooth and manager:getStackType() == "bluez" then return true end
        automatic_bluetooth = supports(manager)
        return automatic_bluetooth
    end
    -- Every reconnect goes through here, also the one that switching Auto-enable on starts: Bluetooth is wanted again.
    local reconnect = bt.restoreReadAlongBluetooth
    if reconnect then
        bt.restoreReadAlongBluetooth = function(...)
            local asked = reconnect(...)
            if asked then bluetooth_withdrawn = false end
            return asked
        end
    end
    if wakeWrite() then wakeWrite().guard(bt) end
    return bt
end

function Audiobook:_initSubmodules()
    -- ── Orphan cleanup from previous crash/SIGKILL ──
    local nothing_left = self:_killOrphanProcessesFromPreviousSession() == true

    local pp = PLUGIN_PATH
    local has_document = self.ui and self.ui.document

    -- ── TTS / read-along modules (only when a document is open) ──
    if has_document then
        local ok_tts, err_tts = pcall(function()
            local TextParser = dofile(pp .. "textparser.lua")
            local TTSEngine = dofile(pp .. "ttsengine.lua")
            local HighlightManager = dofile(pp .. "highlightmanager.lua")
            local SyncController = dofile(pp .. "synccontroller.lua")
            self.bt_manager = loadBluetoothManager(pp)
            -- Exposed so the media path can raise the same Bluetooth-vs-silence
            -- advisory without loading a second copy of the module.
            self.bt_ui = BtUI

            self.text_parser = TextParser:new()
            local sano_voice = self:getSetting("sanotts_voice", "amy")
            self.tts_engine = TTSEngine:new{
                plugin = self,
                -- Changing the voice below stops the servers of the old one, with
                -- several shells. Start with the saved voice when no server is left.
                sanotts_voice_name = nothing_left and sano_voice or nil,
                plugin_dir = Utils.normalizeDirPath(pp),
            }
            -- No voice installed: no name either, as without the saved one.
            if not self.tts_engine.sanotts_voice_dir then self.tts_engine.sanotts_voice_name = nil end
            local saved_backend = self:getSetting("tts_backend", nil)
            if saved_backend then
                self.tts_engine:setBackend(saved_backend)
            end
            -- Ensure the native backend has the latest helper path after restore.
            if saved_backend == self.tts_engine.BACKENDS.NATIVE
               and self.tts_engine:_nativeHelperConfigured() then
                self.tts_engine.backend_cmd = self:getSetting("native_helper_path", "")
            end
            self.tts_engine:setRate(self:getSetting("speech_rate", 1.0))
            self.tts_engine:setPitch(self:getSetting("speech_pitch", 50))
            self.tts_engine:setVolume(self:getSetting("speech_volume", 1.0))
            local mbrola_voice = self:getSetting("tts_mbrola_voice", "")
            if mbrola_voice ~= "" then
                self.tts_engine:setVoice("mb-" .. mbrola_voice)
            else
                local voice_base = self:getSetting("tts_voice", "en")
                local voice_variant = self:getSetting("tts_voice_variant", "")
                local full_voice = voice_base
                if voice_variant ~= "" then
                    full_voice = voice_base .. "+" .. voice_variant
                end
                self.tts_engine:setVoice(full_voice)
            end
            self.tts_engine:setWordGap(self:getSetting("word_gap", 2))
            self.tts_engine:setClausePause(self:getSetting("clause_pause", 0))
            local piper_model = self:getSetting("piper_model", nil)
            if piper_model then
                self.tts_engine:setPiperModel(piper_model)
            end
            self.tts_engine:setPiperSpeaker(self:getSetting("piper_speaker", 0))
            -- sanoTTS voice (amy default); applied only when the blobs exist
            if sano_voice then
                self.tts_engine:setSanottsVoice(sano_voice)
            end
            self.tts_engine._gap_test_mode = self:getSetting("gap_test_mode", false)
            -- Aggressive long-sentence splitting for Piper (setting + session
            -- auto-degrade).  Evaluated lazily at every parse() call.
            self.text_parser.max_chunk_fn = function()
                if self.tts_engine and self.tts_engine:_piperAggressiveSplit() then
                    return TextParser.AGGRESSIVE_CHUNK_CHARS
                end
                -- Android system TTS: do not split on ; : — that sent
                -- mid-clause fragments to the engine and broke highlighting.
                local b = self.tts_engine and self.tts_engine.backend
                local B = self.tts_engine and self.tts_engine.BACKENDS
                if B and b == B.ANDROID then
                    return 10000
                end
                return nil  -- default cap
            end
            self.highlight_manager = HighlightManager:new{
                plugin = self,
                ui = self.ui,
                style = self:getSetting("highlight_style", "background"),
            }
            self.sync_controller = SyncController:new{
                plugin = self,
                tts_engine = self.tts_engine,
                highlight_manager = self.highlight_manager,
                text_parser = self.text_parser,
            }
        end)
        if not ok_tts then
            logger.warn("Audiobook: TTS modules failed to load:", err_tts)
        end
    end

    -- ── Bluetooth manager (needed for BT settings even without a document) ──
    if not self.bt_manager then
        pcall(function()
            self.bt_manager = loadBluetoothManager(pp)
            -- Exposed so the media path can raise the same Bluetooth-vs-silence
            -- advisory without loading a second copy of the module.
            self.bt_ui = BtUI
        end)
    end

    -- ── Clean old cached cover art ──
    pcall(function()
        local MetadataParser = dofile(pp .. "m4bparser.lua")
        if MetadataParser then
            MetadataParser:clearOldCoverArt(pp, 30)
        end
    end)

    -- ── Self-cleaning audiobook cache, a minute after start ──
    -- Off the startup path; deletes only caches of books not open now.
    pcall(function()
        self._cache_cleanup = function()
            local ok, err = pcall(self._cleanupCaches, self)
            if not ok then logger.warn("Audiobook: cache cleanup failed:", err) end
        end
        UIManager:scheduleIn(60, self._cache_cleanup)
    end)

    -- ── Media playback modules (always load; works without a document) ──
    local ok_media, err_media = pcall(function()
        local function dofile_v25(name)
            for _, suffix in ipairs({ ".fix31.lua", ".fix30.lua", ".fix29.lua", ".fix28.lua", ".fix27.lua", ".fix26.lua", ".fix25.lua", ".v25.lua", ".lua" }) do
                local path = pp .. name .. suffix
                local f = io.open(path, "r")
                if f then
                    f:close()
                    return dofile(path)
                end
            end
            return dofile(pp .. name .. ".lua")
        end
        local MediaEngine = dofile_v25("mediaengine")
        local MediaSync = dofile_v25("mediasync")
        self.media_engine = MediaEngine:new{plugin = self, plugin_dir = pp:sub(1, -2)}
        self.media_sync = MediaSync:new{
            plugin = self,
            media_engine = self.media_engine,
            highlight_manager = self.highlight_manager, -- may be nil
        }
    end)
    if not ok_media then
        logger.warn("Audiobook: media modules failed to load:", err_media)
        self._media_modules_error = tostring(err_media)
        self.media_engine = nil
        self.media_sync = nil
    end

    -- ── Audiobookshelf modules (always load; works without a document) ──
    local ok_abs, err_abs = pcall(function()
        local ABSSync = dofile(pp .. "abssync.lua")
        if ABSSync then
            self._abs_sync = ABSSync:new{
                plugin = self,
                plugin_dir = pp:sub(1, -2),
            }
            self:_startAbsSyncTimer()
        end
    end)
    if not ok_abs then
        logger.warn("Audiobook: ABS sync module failed to load:", err_abs)
        self._abs_sync = nil
    end

    -- ── Session recorder (always load; works without a document) ──
    if SessionRecorder then
        local ok_rec, err_rec = pcall(function()
            self.session_recorder = SessionRecorder:new{
                plugin = self,
                plugin_dir = pp:sub(1, -2),
            }
            self.session_recorder:init()
        end)
        if not ok_rec then
            logger.warn("Audiobook: session recorder failed to load:", err_rec)
            self.session_recorder = nil
        end
    end
end

--- KOReader's status bar was shown or hidden: the playback bars follow it
--- (above it when it shows, at the very bottom when it does not). Next tick,
--- so ReaderView has its new footer state.
function Audiobook:onReaderFooterVisibilityChange()
    UIManager:nextTick(function()
        for _, owner in ipairs({ self.media_sync, self.sync_controller }) do
            local bar = owner and owner.playback_bar
            if bar and bar.onFooterChanged then pcall(bar.onFooterChanged, bar) end
        end
    end)
end

function Audiobook:onDispatcherRegisterActions()
    local ok, Dispatcher = pcall(require, "dispatcher")
    if not ok then return end
    Dispatcher:registerAction("audiobook_toggle", {
        category = "none",
        event = "AudiobookToggle",
        title = _("Toggle Read-Along"),
        reader = true,
    })
    Dispatcher:registerAction("audiobook_stop", {
        category = "none",
        event = "AudiobookStop",
        title = _("Stop Read-Along"),
        reader = true,
    })
end

local function narrationNotice(title, text, warning)
    local W = fernModule("Window")
    if not W then return false end
    W.notice{ title = title, text = text, icon = warning and "book-action-warning",
        cancel = warning and { label = _("Close") } or nil }
    return true
end

local function unavailable(stripped)
    if stripped then
        return narrationNotice(_("This copy has no narration"),
            _("Download the book again from Storyteller to get the full copy."))
    end
    return narrationNotice(_("No narration in this book"),
        _("Use Play unaligned audiobook to play a separate audio file."))
end

local function resumeRecording(plugin, title, details, restart, resume)
    local W = fernModule("Window")
    if not W then return false end
    local document = plugin.ui and plugin.ui.document
    local function current()
        return not plugin._bt_closed and not plugin._bt_suspended and (plugin.ui and plugin.ui.document) == document
    end
    UIManager:show(W.frame{ title = title, body = table.concat(details, "\n"), actions = {
        { label = _("Cancel"), cancel = true },
        { label = _("From start"), run = function() if current() then restart() end end },
        W.primary(_("Resume"), function() if current() then resume() end end),
    } })
    return true
end

function Audiobook:_showInitError()
    if not UIManager or not InfoMessage then
        logger.warn("Audiobook: init failed:", self._init_error or "Unknown error")
        return
    end
    local W = fernModule("Window")
    if W then
        W.question{ title = _("Audiobook Read-Along did not start"), icon = "book-action-warning", consequence = self._init_error or _("Unknown error"),
            cancel = { label = _("Close") }, primary = W.primary(_("Generate bug report"), function()
                if BugReport then BugReport.menuCallback(self)
                else narrationNotice(_("Bug report unavailable"), _("Run generate-report.sh via SSH or the terminal emulator.")) end
            end) }
        return
    end
    UIManager:show(InfoMessage:new{
        text = _("Audiobook plugin failed to initialize.\n\n") .. (self._init_error or "Unknown error"),
        timeout = 8,
    })
end

--- Corner player: Speed button. The one handler for this switch, here in
--- General settings and on the panel's Playback speed page: saves the
--- setting and lays an open minified player out again at once.
-- speedprefs.lua, loaded once: the menu asks on every repaint.
local speed_prefs
local function speedPrefs()
    if speed_prefs == nil then
        local ok, module = pcall(dofile, PLUGIN_PATH .. "speedprefs.lua")
        if not (ok and type(module) == "table") then logger.warn("Audiobook: speedprefs failed:", module) end
        speed_prefs = ok and type(module) == "table" and module or false
    end
    return speed_prefs or nil
end

function Audiobook:isCornerSpeedShown()
    local SpeedPrefs = speedPrefs()
    if not SpeedPrefs then return true end
    return SpeedPrefs.cornerShown(self)
end

function Audiobook:setCornerSpeedShown(shown)
    local SpeedPrefs = speedPrefs()
    if not SpeedPrefs then return end
    SpeedPrefs.setCornerShown(self, shown)
    local bar = self.media_sync and self.media_sync.playback_bar
    if bar and bar.refreshCornerSpeed then pcall(bar.refreshCornerSpeed, bar) end
end

local function cornerSkipMenu(plugin, title, direction)
    local key = "corner_skip_" .. direction
    return {
        text_func = function()
            return title .. " (" .. T(_("%1 seconds"), plugin:getSetting(key, 15)) .. ")"
        end,
        sub_item_table_func = function()
            local choices = {}
            for _i, seconds in ipairs{ 15, 30 } do
                choices[#choices + 1] = {
                    text = T(_("%1 seconds"), seconds),
                    checked_func = function() return plugin:getSetting(key, 15) == seconds end,
                    radio = true,
                    callback = function()
                        plugin:setSetting(key, seconds)
                        local bar = plugin.media_sync and plugin.media_sync.playback_bar
                        if bar and bar.refreshCornerSkipIcons then
                            bar:refreshCornerSkipIcons()
                            if bar._tiny and bar._minimized then
                                UIManager:setDirty("all", "ui", bar.dimen)
                            end
                        end
                    end,
                }
            end
            return choices
        end,
    }
end

-- Button choices shared with the Fern Audio panel.
local function pageButtonsMenu(plugin, title, name)
    local PB = plugin._page_buttons
    -- Never nil: the row sits in the middle of a menu list.
    if not (PB and PB.selects and PB.selects[name]) then return { text = title, enabled = false } end
    local function on()
        if name == "headphones" then return true end
        -- Nothing happens on a hold while a press acts on button down.
        if name == "hold" and PB.actsOnDown(plugin) then return false end
        return plugin:getSetting("page_buttons_audio", true) ~= false
    end
    return {
        text_func = function()
            return title .. " (" .. PB.choice(plugin, name).text .. ")"
        end,
        enabled_func = on,
        sub_item_table_func = function()
            local choices = {}
            for _, choice in ipairs(PB.selects[name].choices) do
                choices[#choices + 1] = {
                    text = choice.text,
                    help_text = choice.caption,
                    checked_func = function() return PB.choice(plugin, name).id == choice.id end,
                    radio = true,
                    callback = function() PB.setChoice(plugin, name, choice.id) end,
                }
            end
            return choices
        end,
    }
end

function Audiobook:addToMainMenu(menu_items)
    -- If Phase 1 module loading failed, show a minimal error menu.
    -- The full menu references modules (BtUI, MenuBuilder, T) that are nil
    -- when loading fails, so we must not build it.
    -- Check MenuBuilder directly: Phase 1 loads UIManager *before* the
    -- plugin submodules, so UIManager can be set even when loading failed.
    if not MenuBuilder then
        menu_items.audiobook = {
            text = _("Audiobook (Read Aloud) (error)"),
            sorting_hint = "tools",
            sub_item_table = {
                {
                    text = _("Plugin failed to load"),
                    callback = function()
                        logger.warn("Audiobook: init failed:", self._init_error)
                    end,
                    help_text = self._init_error,
                },
                {
                    text = _("Generate bug report"),
                    callback = function()
                        if BugReport then
                            BugReport.menuCallback(self)
                        elseif UIManager and InfoMessage then
                            UIManager:show(InfoMessage:new{
                                text = _("Bug report module failed to load.\n\nRun generate-report.sh via SSH or the terminal emulator instead."),
                                timeout = 10,
                            })
                        end
                    end,
                },
            },
        }
        return
    end

    menu_items.audiobook_bluetooth = {
        text = _("Bluetooth"),
        sorting_hint = "tools",
        help_text_func = function() return BtUI.btMenuLabel(self) end,
        sub_item_table_func = function()
            local controls = BtUI.buildBluetoothMenu(self)
            controls.kobo_title = _("Bluetooth")
            controls[#controls].separator = true
            local options = {
                {
                    text = _("Headset media buttons"),
                    kobo_icon = "play",
                    checked_func = function()
                        return self:getSetting("bt_media_control", true)
                    end,
                    callback = function()
                        self:toggleSetting("bt_media_control", true)
                        if self:getSetting("bt_media_control", true) then
                            BtMediaControl.start(self)
                        else
                            BtMediaControl.stop()
                        end
                    end,
                    help_text = _("When enabled, play/pause/next/prev buttons on a Bluetooth headset or speaker will control playback. The connected device will also show playback status.\n\nOn Kindle, stem clicks are read from Lab126 LIPC (playermgr / audiomgrd) because this firmware has no AVRCP evdev node."),
                },
                {
                    kobo_icon = "timer",
                    kobo_panel_label = _("Disconnect alert"),
                    mandatory_func = function()
                        local val = self:getSetting("bt_disconnect_check", 30)
                        return val == 0 and _("Off") or T(_("%1 s"), val)
                    end,
                    text_func = function()
                        local val = self:getSetting("bt_disconnect_check", 30)
                        if val == 0 then
                            return _("Disconnect alert: off")
                        end
                        return T(_("Disconnect alert: %1s"), val)
                    end,
                    sub_item_table_func = function()
                        return BtUI.buildBTDisconnectMenu(self)
                    end,
                },
            }
            if Device and Device.isKindle and Device:isKindle() then
                table.insert(options, 2, {
                    text = _("Reconnect BT on track change"),
                    kobo_panel_label = _("Reconnect on track change"),
                    checked_func = function()
                        return self:getSetting("kindle_bt_reconnect_on_track", false)
                    end,
                    callback = function()
                        self:toggleSetting("kindle_bt_reconnect_on_track", false)
                    end,
                    help_text = _("Kindle + AirPods: when enabled, each playlist/Storyteller audio-file boundary runs a Bluetooth Disconnect→Connect cycle before the next file starts (~5–10 s gap). Off by default; the plugin still keeps a silent A2DP keepalive across the gap. Turn this on only if audio goes silent at chapter/chunk transitions."),
                })
            end
            if self.bt_manager and self.bt_manager:supportsAutoReadAlongBluetooth() then
                table.insert(options, {
                    text = _("Background Bluetooth wake trial"),
                    kobo_icon = "refresh",
                    checked_func = function()
                        return self:getSetting("bt_background_wake_trial", false) == true
                    end,
                    callback = function()
                        self:toggleSetting("bt_background_wake_trial", false)
                    end,
                    help_text = _("A trial. When the Kobo wakes, Bluetooth turns on in the background, so page turns don't wait for it. It takes effect from the next sleep. If Bluetooth stops answering, turn this off and restart the Kobo."),
                })
            end
            for _, option in ipairs(options) do
                table.insert(controls, option)
            end
            return controls
        end,
    }

    menu_items.audiobook = {
        text = _("Audiobook (Read Aloud)"),
        sorting_hint = "tools",
        sub_item_table = {
            -- ── Media playback (audio files & EPUB overlays) ──
            {
                -- While narration runs in this book: Open the player (R79),
                -- the bottom player over the page; the way back from No player.
                text_func = function()
                    if self:_narrationPlayer() then return _("Open the player") end
                    return _("Play aligned/enriched audiobook")
                end,
                enabled_func = function()
                    return (self._init_ok and self.media_sync ~= nil
                            and ((self.ui and self.ui.document) or self:_isFileManager())) or false
                end,
                callback = function(touchmenu_instance)
                    if touchmenu_instance then touchmenu_instance:closeMenu() end
                    if self:openNarrationPlayer() then return end
                    self:startMediaPlayback()
                end,
            },
            {
                text = _("Start music playlist"),
                enabled_func = function()
                    return (self._init_ok and self.media_sync ~= nil) or false
                end,
                callback = function(touchmenu_instance)
                    if touchmenu_instance then touchmenu_instance:closeMenu() end
                    self:openMusicPlaylist()
                end,
            },
            {
                text = _("Play unaligned audiobook"),
                fern_unaligned_audiobook = true,
                enabled_func = function()
                    return (self._init_ok and self.media_sync ~= nil) or false
                end,
                callback = function(touchmenu_instance)
                    if touchmenu_instance then touchmenu_instance:closeMenu() end
                    self:openAudioFile()
                end,
            },
            -- ── Audiobookshelf ──
            -- Configuration/log-in should be reachable even if the media
            -- player failed to initialize on a particular firmware.  Playback
            -- actions inside the submenu still guard against a missing
            -- media_sync.
            {
                text = _("Audiobookshelf"),
                enabled_func = function()
                    return self._init_ok
                end,
                sub_item_table_func = function()
                    return self:_buildAudiobookshelfMenu()
                end,
            },
            -- ── General settings ──
            {
                text = _("General settings"),
                sub_item_table = {
                    {
                        text = _("Session recorder settings"),
                        sub_item_table = {
                            {
                                text_func = function()
                                    local fps = self:getSetting("session_recorder_video_fps", 1)
                                    return T(_("Video FPS: %1"), fps)
                                end,
                                sub_item_table = {
                                    { text = "1", checked_func = function() return self:getSetting("session_recorder_video_fps", 1) == 1 end, callback = function() self:setSetting("session_recorder_video_fps", 1) end },
                                    { text = "2", checked_func = function() return self:getSetting("session_recorder_video_fps", 1) == 2 end, callback = function() self:setSetting("session_recorder_video_fps", 2) end },
                                    { text = "5", checked_func = function() return self:getSetting("session_recorder_video_fps", 1) == 5 end, callback = function() self:setSetting("session_recorder_video_fps", 5) end },
                                },
                                help_text = _("Frames per second for the video capture. Higher values use more CPU and storage."),
                            },
                            {
                                text_func = function()
                                    local scale = self:getSetting("session_recorder_video_scale", 0.5)
                                    return T(_("Video scale: %1"), scale)
                                end,
                                sub_item_table = {
                                    { text = "25%", checked_func = function() return self:getSetting("session_recorder_video_scale", 0.5) == 0.25 end, callback = function() self:setSetting("session_recorder_video_scale", 0.25) end },
                                    { text = "50%", checked_func = function() return self:getSetting("session_recorder_video_scale", 0.5) == 0.5 end, callback = function() self:setSetting("session_recorder_video_scale", 0.5) end },
                                    { text = "75%", checked_func = function() return self:getSetting("session_recorder_video_scale", 0.5) == 0.75 end, callback = function() self:setSetting("session_recorder_video_scale", 0.75) end },
                                    { text = "100%", checked_func = function() return self:getSetting("session_recorder_video_scale", 0.5) == 1.0 end, callback = function() self:setSetting("session_recorder_video_scale", 1.0) end },
                                },
                                help_text = _("Resolution scaling for the video. Lower values reduce file size and CPU load."),
                            },
                            {
                                text_func = function()
                                    local q = self:getSetting("session_recorder_video_quality", 8)
                                    return T(_("Video quality: %1"), q)
                                end,
                                sub_item_table = {
                                    { text = "4", checked_func = function() return self:getSetting("session_recorder_video_quality", 8) == 4 end, callback = function() self:setSetting("session_recorder_video_quality", 4) end },
                                    { text = "8", checked_func = function() return self:getSetting("session_recorder_video_quality", 8) == 8 end, callback = function() self:setSetting("session_recorder_video_quality", 8) end },
                                    { text = "12", checked_func = function() return self:getSetting("session_recorder_video_quality", 8) == 12 end, callback = function() self:setSetting("session_recorder_video_quality", 12) end },
                                    { text = "16", checked_func = function() return self:getSetting("session_recorder_video_quality", 8) == 16 end, callback = function() self:setSetting("session_recorder_video_quality", 16) end },
                                    { text = "24", checked_func = function() return self:getSetting("session_recorder_video_quality", 8) == 24 end, callback = function() self:setSetting("session_recorder_video_quality", 24) end },
                                },
                                help_text = _("MJPEG quality (2 = best, 31 = worst). Lower values produce larger files."),
                            },
                            {
                                text = _("Include audio in video file"),
                                enabled_func = function()
                                    return false
                                end,
                                checked_func = function()
                                    return self:getSetting("session_recorder_video_include_audio", false)
                                end,
                                callback = function()
                                    self:toggleSetting("session_recorder_video_include_audio", false)
                                end,
                                help_text = _("When enabled, the recorder tries to mux ALSA audio into the video file in real time. This requires a working ALSA capture device and fails on most e-ink devices, so it is disabled."),
                            },
                            {
                                text = _("Save separate audio files"),
                                checked_func = function()
                                    return self:getSetting("session_recorder_save_separate_audio", true)
                                end,
                                callback = function()
                                    self:toggleSetting("session_recorder_save_separate_audio", true)
                                end,
                                help_text = _("When enabled, playback audio is saved as WAV files in the audio/ folder. When disabled, only the video file is kept."),
                            },
                            {
                                text_func = function()
                                    local max_s = self:getSetting("session_recorder_max_interval_s", 5)
                                    return T(_("Screenshot max interval: %1s"), max_s)
                                end,
                                sub_item_table = {
                                    { text = "5s", checked_func = function() return self:getSetting("session_recorder_max_interval_s", 5) == 5 end, callback = function() self:setSetting("session_recorder_max_interval_s", 5) end },
                                    { text = "10s", checked_func = function() return self:getSetting("session_recorder_max_interval_s", 5) == 10 end, callback = function() self:setSetting("session_recorder_max_interval_s", 10) end },
                                    { text = "30s", checked_func = function() return self:getSetting("session_recorder_max_interval_s", 5) == 30 end, callback = function() self:setSetting("session_recorder_max_interval_s", 30) end },
                                    { text = "60s", checked_func = function() return self:getSetting("session_recorder_max_interval_s", 5) == 60 end, callback = function() self:setSetting("session_recorder_max_interval_s", 60) end },
                                },
                                help_text = _("Maximum time between forced screenshot frames when the screen is static."),
                            },
                        },
                    },
                    {
                        text_func = function()
                            if not self._init_ok or not self.tts_engine or not self.tts_engine._wav_play_bin then
                                return _("Audio output (PocketBook): N/A")
                            end
                            local pb_default = self.tts_engine._pb_has_tts_sm and "tts_sm" or ""
                            local dev = self:getSetting("pb_alsa_device", pb_default)
                            local labels = {
                                ["tts_sm"] = _("PocketBook pipeline"),
                                [""] = _("Auto"),
                            }
                            return T(_("Audio output (PocketBook): %1"), labels[dev] or dev)
                        end,
                        sub_item_table_func = function()
                            return MenuBuilder.buildAlsaDeviceMenu(self)
                        end,
                        enabled_func = function()
                            return (self._init_ok and self.tts_engine and self.tts_engine._wav_play_bin ~= nil) or false
                        end,
                        help_text = _("PocketBook devices route audio through different paths depending on firmware. The default works on most devices. Change this only if you hear no sound, distorted sound, or playback at 2-3x speed (known issue on PB631). Each option in the submenu has its own help text describing what to try."),
                    },
                    {
                        text = _("Allow speaker playback without Bluetooth"),
                        checked_func = function()
                            return self:getSetting("pb_speaker_without_bt", false)
                        end,
                        callback = function()
                            self:toggleSetting("pb_speaker_without_bt", false)
                        end,
                        enabled_func = function()
                            return (self._init_ok and self.tts_engine and self.tts_engine._wav_play_bin ~= nil) or false
                        end,
                        help_text = _("By default, PocketBooks with a Bluetooth adapter only play through Bluetooth audio, because direct hardware access can damage the amplifier. This toggle lifts the Bluetooth requirement ONLY for daemon-routed devices (tts_sm, hwout_mix), which go through the PocketBook audio daemon like the system's own TTS and never touch the hardware directly. Direct-hardware choices (plughw:0) remain blocked without Bluetooth. Use at your own risk."),
                    },
                    {
                        text = _("Keep playing when lid is closed"),
                        checked_func = function()
                            return self:getSetting("keep_playing_on_lid_close", false)
                        end,
                        callback = function()
                            self:toggleSetting("keep_playing_on_lid_close", false)
                        end,
                        help_text = _("When enabled, closing the case/cover keeps audio playing: the device stays awake while something is playing and suspends on its own within 30 seconds once playback stops or pauses. When disabled (default), playback pauses on lid close and resumes when reopened. Disabling prevents device crashes caused by audio processes running during hardware suspend."),
                    },
                    {
                        text_func = function()
                            local styles = {
                                yellow = _("Yellow background"),
                                background = _("Background"),
                                underline = _("Underline"),
                                box = _("Box"),
                                invert = _("Invert"),
                            }
                            return T(_("Highlight style: %1"), styles[self:getSetting("highlight_style", "background")] or _("Background"))
                        end,
                        enabled_func = function() return (self.ui and self.ui.document) or false end,
                        sub_item_table_func = function()
                            return MenuBuilder.buildHighlightStyleMenu(self)
                        end,
                    },
                    {
                        -- Same setting as the Fern panel's Audio › Surrounding text
                        -- (focusdim.lua: shown as visibility, stored as dim).
                        text_func = function()
                            local FocusDim = dofile(PLUGIN_PATH .. "focusdim.lua")
                            return T(_("Surrounding text: %1"), FocusDim.label(self))
                        end,
                        -- R18 U9: the editor opens over the menu, and Set
                        -- returns to it with the new value in this row.
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local FocusDim = dofile(PLUGIN_PATH .. "focusdim.lua")
                            local N = fernModule("Number")
                            local wait = fernModule("Wait")
                            if N and wait and wait.editor(N, {
                                label = _("Surrounding text"), help = _("100% keeps normal text."),
                                min = 0, max = 100, step = 5, format = function(v) return v.." %" end,
                                get = function() return FocusDim.visible(self) end,
                                set = function(v)
                                    FocusDim.setVisible(self, v)
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            }) then return end
                            local SpinWidget = require("ui/widget/spinwidget")
                            UIManager:show(SpinWidget:new{
                                title_text = _("Surrounding text"),
                                -- R17: only what 100 % means (K3); the title says the rest.
                                info_text = _("100% keeps normal text."),
                                value = FocusDim.visible(self),
                                value_min = 0, value_max = 100, value_step = 5, value_hold_step = 10,
                                unit = "%", ok_text = _("Set"),
                                callback = function(spin)
                                    FocusDim.setVisible(self, spin.value)
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            })
                        end,
                    },
                    {
                        text_func = function()
                            local labels = {
                                bottom = _("Bottom player"), minified = _("Minified player"),
                                none = _("No player"), last = _("Last used"),
                            }
                            return T(_("Player opens as: %1"), labels[self:_playerOpensAs()])
                        end,
                        sub_item_table_func = function()
                            local items = {}
                            for _i, row in ipairs{
                                { "bottom", _("Bottom player") }, { "minified", _("Minified player") },
                                { "none", _("No player") }, { "last", _("Last used") },
                            } do
                                items[#items + 1] = {
                                    text = row[2],
                                    radio = true,
                                    checked_func = function() return self:_playerOpensAs() == row[1] end,
                                    callback = function()
                                        local kept = self:_keepsPlayerSpace()
                                        self:setSetting("player_opens_as", row[1])
                                        self:_applyPlayerOpensAs(kept)
                                    end,
                                }
                            end
                            return items
                        end,
                        help_text = _("The player narration starts with. With No player, open it from Open the player in this menu."),
                    },
                    {
                        text = _("Keep player space"),
                        enabled_func = function() return not self:_noPlayer() end,
                        checked_func = function() return self:_keepsPlayerSpace() end,
                        callback = function()
                            local kept = self:_keepsPlayerSpace()
                            self:toggleSetting("keep_player_space", false)
                            self:_applyPlayerSpaceChange(kept)
                        end,
                        help_text = _("Keeps the minified player's strip free at the bottom of read-along books, so Play and Stop don't re-lay out the page."),
                    },
                    {
                        text_func = function()
                            return T(_("Corner player opacity: %1%"), self:getSetting("corner_player_opacity", 40))
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local SpinWidget = require("ui/widget/spinwidget")
                            UIManager:show(SpinWidget:new{
                                -- R17: no info text; the title says what it sets.
                                title_text = _("Corner player opacity"),
                                value = self:getSetting("corner_player_opacity", 40),
                                value_min = 10, value_max = 100, value_step = 5, value_hold_step = 10,
                                unit = "%", ok_text = _("Set"),
                                callback = function(spin)
                                    self:setSetting("corner_player_opacity", spin.value)
                                    local bar = self.media_sync and self.media_sync.playback_bar
                                    if bar and bar._tiny and bar._minimized then
                                        bar:refreshCornerOpacity()
                                        UIManager:setDirty("all", "ui", bar.dimen)
                                    end
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            })
                        end,
                    },
                    cornerSkipMenu(self, _("Corner player: Back"), "back"),
                    cornerSkipMenu(self, _("Corner player: Skip"), "forward"),
                    {
                        text = _("Corner player: Speed button"),
                        checked_func = function() return self:isCornerSpeedShown() end,
                        callback = function()
                            self:setCornerSpeedShown(not self:isCornerSpeedShown())
                        end,
                        help_text = _("Shows the narration speed button on the corner player, left of the skip buttons. Tap it for the next quick speed; hold it for the speed dial. Off brings the corner player back to skip and play only."),
                    },
                    {
                        -- Same setting as the Fern panel's Audio › Page buttons control audio.
                        text = _("Page buttons control audio"),
                        checked_func = function() return self:getSetting("page_buttons_audio", true) ~= false end,
                        callback = function() self:toggleSetting("page_buttons_audio", true) end,
                        help_text = _("While the narration player is in front. The upper button (right in landscape) is volume up."),
                    },
                    pageButtonsMenu(self, _("Page buttons: press"), "press"),
                    {
                        -- Same setting as the Fern panel's Audio › Act on button down; page turns follow it too.
                        text = _("Page buttons: act on button down"),
                        checked_func = function() return self:getSetting("page_buttons_on_down", true) ~= false end,
                        callback = function() self:toggleSetting("page_buttons_on_down", true) end,
                        help_text = _("Page turns and audio, without waiting for a hold. While this is on, holding a page button does nothing."),
                    },
                    pageButtonsMenu(self, _("Page buttons: hold"), "hold"),
                    pageButtonsMenu(self, _("Headphone buttons"), "headphones"),
                    {
                        text = _("Group short cues (e-ink)"),
                        enabled_func = function() return (self.ui and self.ui.document) or false end,
                        checked_func = function()
                            return self:getSetting("highlight_group_cues", false)
                        end,
                        callback = function()
                            self:toggleSetting("highlight_group_cues", false)
                        end,
                        help_text = _("For EPUB Media Overlay read-aloud books: merge consecutive short phrases into one highlight that stays on screen at least half a second, so slow e-ink refreshes are not skipped between words. Audio is unaffected. Takes effect on the next audio part or after restarting read-aloud."),
                    },
                    {
                        text = _("Double tap a word to play its narration"),
                        checked_func = function() return self:getSetting("double_tap_aligned_play", false) end,
                        callback = function() self:toggleSetting("double_tap_aligned_play", false) end,
                        help_text = _("Applies the next time an EPUB with embedded narration is opened."),
                    },
                    {
                        text = _("Follow narration page (aligned)"),
                        enabled_func = function() return (self.ui and self.ui.document) or false end,
                        checked_func = function()
                            return self:getSetting("media_follow_page_turn", true)
                        end,
                        callback = function()
                            self:toggleSetting("media_follow_page_turn", true)
                        end,
                        help_text = _("When enabled (default), the book view auto-turns to keep the current narration sentence on screen while you stay with the read-aloud. Manually turning a page never seeks or restarts audio: highlighting pauses and a “Return to read-aloud” cue appears until you jump back or the narration catches up."),
                    },
                    {
                        text = _("Keep the audiobook bar"),
                        enabled_func = function() return (self.ui and self.ui.document) or false end,
                        checked_func = function()
                            return self:getSetting("keep_media_overlay_bar", false)
                        end,
                        callback = function()
                            self:toggleSetting("keep_media_overlay_bar", false)
                            local now = self:getSetting("keep_media_overlay_bar", false)
                            local ms = self.media_sync
                            if not ms then return end
                            if now then
                                if self:_hasMediaOverlays() then
                                    pcall(function() ms:pinOverlayChrome() end)
                                end
                            else
                                pcall(function()
                                    if ms.playback_bar then
                                        ms.playback_bar:hide()
                                        ms.playback_bar = nil
                                    end
                                    ms:_releaseMiniBarSpace()
                                end)
                            end
                        end,
                        help_text = _("When enabled, the mini audiobook bar stays on screen after you stop narration. When disabled (default), the bar hides when idle."),
                    },
                    {
                        text = _("Lock Fern page margins"),
                        enabled_func = function()
                            return (self.ui and self.ui.document) and true or false
                        end,
                        checked_func = function()
                            return self:getSetting("lock_koreader_page_margins", false)
                        end,
                        callback = function()
                            self:toggleSetting("lock_koreader_page_margins", false)
                            local now = self:getSetting("lock_koreader_page_margins", false)
                            local ms = self.media_sync
                            if not ms then return end
                            if now then
                                if self:_hasMediaOverlays() then
                                    pcall(function() ms:pinOverlayChrome() end)
                                end
                            else
                                pcall(function() ms:_releaseMiniBarSpace() end)
                            end
                        end,
                        help_text = _("When enabled, the plugin writes this book’s bottom page margin into Fern’s own settings before CRE typesets. The next open rebuilds the layout once (text stays above the audiobook bar); after that, Fern reuses that layout, so starting a read-along no longer re-lays out the page. Works with or without the persistent bar. Disable to restore your original margins and edit them with Fern’s usual controls."),
                    },
                    {
                        text = _("Keep status bars during read-aloud"),
                        enabled_func = function() return (self.ui and self.ui.document) or false end,
                        checked_func = function()
                            return self:getSetting("keep_reader_status_bars", false)
                        end,
                        callback = function()
                            self:toggleSetting("keep_reader_status_bars", false)
                        end,
                        help_text = _("When enabled, the minimized read-aloud mini player sits above Fern’s bottom status bar / progress bar (alt status bar at the top is unchanged). The page always reflows so book text ends above the mini player — the player never covers readable text. When disabled (default), the mini player sits at the bottom of the screen (may cover the status bar) but text is still reflowed above it."),
                    },
                    {
                        text = _("Sleep timer"),
                        -- Home has no other place that shows the time left.
                        mandatory_func = function()
                            local left = self:getSleepTimerRemaining()
                            return left > 0 and T(_("%1 min"), math.ceil(left / 60)) or nil
                        end,
                        -- The marked row is the timer that runs, whoever started or stopped it.
                        sub_item_table = {
                            {
                                text = _("Off"),
                                checked_func = function()
                                    return not self._sleep_timer_minutes
                                end,
                                callback = function()
                                    self:_cancelSleepTimer()
                                end,
                            },
                            {
                                text = _("15 min"),
                                checked_func = function()
                                    return self._sleep_timer_minutes == 15
                                end,
                                callback = function()
                                    self:_startSleepTimer(15)
                                end,
                            },
                            {
                                text = _("30 min"),
                                checked_func = function()
                                    return self._sleep_timer_minutes == 30
                                end,
                                callback = function()
                                    self:_startSleepTimer(30)
                                end,
                            },
                            {
                                text = _("45 min"),
                                checked_func = function()
                                    return self._sleep_timer_minutes == 45
                                end,
                                callback = function()
                                    self:_startSleepTimer(45)
                                end,
                            },
                            {
                                text = _("60 min"),
                                checked_func = function()
                                    return self._sleep_timer_minutes == 60
                                end,
                                callback = function()
                                    self:_startSleepTimer(60)
                                end,
                            },
                            {
                                text = _("2 hours"),
                                checked_func = function()
                                    return self._sleep_timer_minutes == 120
                                end,
                                callback = function()
                                    self:_startSleepTimer(120)
                                end,
                            },
                            {
                                text = _("3 hours"),
                                checked_func = function()
                                    return self._sleep_timer_minutes == 180
                                end,
                                callback = function()
                                    self:_startSleepTimer(180)
                                end,
                            },
                            {
                                text = _("Custom..."),
                                keep_menu_open = true,
                                callback = function(touchmenu_instance)
                                    self:_showCustomSleepTimerDialog(touchmenu_instance)
                                end,
                            },
                        },
                        help_text = _("Automatically pause playback after the selected time. Useful for listening before sleep."),
                    },
                    {
                        text = _("Put device to sleep when timer ends"),
                        checked_func = function()
                            return self:getSetting("sleep_timer_suspend_device", false)
                        end,
                        callback = function()
                            self:toggleSetting("sleep_timer_suspend_device", false)
                        end,
                        help_text = _("When enabled, the device will suspend after the sleep timer stops playback."),
                    },
                    {
                        text_func = function()
                            local off = self:getSetting("smil_sync_offset_ms", 0)
                            return T(_("Overlay sync offset: %1 s"), string.format("%+.1f", off / 1000))
                        end,
                        keep_menu_open = true,
                        callback = function(touchmenu_instance)
                            local N = fernModule("Number")
                            local wait = fernModule("Wait")
                            if N and wait and wait.editor(N, {
                                label = _("Narration timing offset"), help = _("+ delays the highlight."),
                                min = -60, max = 60, step = 0.5, default = 0,
                                format = function(v) return string.format("%+.1f s", v) end,
                                get = function() return self:getSetting("smil_sync_offset_ms", 0) / 1000 end,
                                set = function(v)
                                    self:setSetting("smil_sync_offset_ms", math.floor(v * 1000))
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            }) then return end
                            local SpinWidget = require("ui/widget/spinwidget")
                            local cur = self:getSetting("smil_sync_offset_ms", 0)
                            UIManager:show(SpinWidget:new{
                                title_text = _("Overlay sync offset"),
                                info_text = _("+ delays the highlight"),
                                value = cur / 1000,
                                value_min = -60,
                                value_max = 60,
                                value_step = 0.5,
                                value_hold_step = 5,
                                precision = "%.1f",
                                ok_text = _("Set"),
                                callback = function(spin)
                                    self:setSetting("smil_sync_offset_ms", math.floor(spin.value * 1000))
                                    if touchmenu_instance then touchmenu_instance:updateItems() end
                                end,
                            })
                        end,
                        help_text = _("Shifts EPUB Media Overlay sentence highlighting relative to the audio. Some audiobooks (e.g. with publisher intros) have timing tables offset from the embedded audio."),
                    },
                    {
                        text = _("Back and Skip on the classic bar"),
                        keep_menu_open = true,
                        checked_func = function()
                            return self:getSetting("classic_player_skips", false)
                        end,
                        callback = function()
                            self:toggleSetting("classic_player_skips", false)
                        end,
                    },
                },
            },
            -- ── Diagnostics ──
            {
                text_func = function()
                    if self.session_recorder and self.session_recorder:isRecording() then
                        return _("Stop session recorder")
                    end
                    return _("Start session recorder")
                end,
                enabled_func = function()
                    return self.session_recorder ~= nil
                end,
                callback = function(touchmenu_instance)
                    if not self.session_recorder then return end
                    if self.session_recorder:isRecording() then
                        self.session_recorder:stop()
                    else
                        self.session_recorder:start()
                    end
                    if touchmenu_instance then
                        touchmenu_instance:updateItems()
                    end
                end,
                help_text = _("Records the current audiobook session. Audio, video/screenshots, and optional touch events are saved to a folder on device storage."),
            },
            {
                text = _("Generate bug report"),
                callback = function()
                    BugReport.menuCallback(self)
                end,
                help_text = _("Saves a diagnostic report to your device storage. The report contains device model, TTS engine status, and audio configuration — no personal data or book content. Share it when reporting issues on GitHub."),
            },
            {
                text_func = function()
                    local usage = self:_overlayCacheUsage()
                    if not usage then return _("Audiobook cache") end
                    return T(_("Audiobook cache: %1 MB in %2 book(s)"),
                        math.floor((usage.bytes or 0) / 1048576), usage.books or 0)
                end,
                keep_menu_open = true,
                callback = function(touchmenu_instance)
                    -- R18 U2/U9: the row's new size is the answer; no
                    -- "freed N MB" message over the menu.
                    self:_cleanupCaches({ dry_run = false })
                    if touchmenu_instance then touchmenu_instance:updateItems() end
                end,
                help_text = _("Extracted audiobook audio is kept here so a book reopens quickly. Cleanup runs automatically for books unused for 60 days, when the caches exceed 2 GB in total, or when the card is low on space. The open book is never removed. Tap to clean up now."),
            },
            {
                text = _("Check for updates"),
                fern_updater = true, -- removed below in Fern's fork
                callback = function()
                    if not Updater then
                        -- PLUGIN_PATH already ends with a slash; adding
                        -- another one gives updater.lua a "//" chunk path,
                        -- which breaks its parent-directory derivation.
                        local ok, mod = pcall(dofile, PLUGIN_PATH .. "updater.lua")
                        if not ok then
                            local UIManager = require("ui/uimanager")
                            local InfoMessage = require("ui/widget/infomessage")
                            UIManager:show(InfoMessage:new{
                                text = _("Could not load updater module."),
                            })
                            return
                        end
                        Updater = mod
                    end
                    Updater.checkForUpdate(self)
                end,
                help_text = _("Checks GitHub for a newer release. If an update is available, downloads and installs it. Requires Wi-Fi."),
            },
            {
                text = _("About / Debug info"),
                callback = function()
                    local lines = {}
                    -- Plugin version
                    local ok, meta = pcall(dofile, PLUGIN_PATH .. "_meta.lua")
                    if ok and meta then
                        table.insert(lines, T(_("Plugin: Audiobook Read-Along %1"), meta.version or "unknown"))
                    end
                    -- KOReader version
                    local rev = "unknown"
                    local ok_v, Version = pcall(require, "version")
                    if ok_v and Version and Version.getCurrentRevision then
                        rev = Version:getCurrentRevision() or rev
                    else
                        local rev_file = io.open("git-rev", "r")
                        if rev_file then
                            rev = rev_file:read("*l") or rev
                            rev_file:close()
                        end
                    end
                    table.insert(lines, T(_("Fern: %1"), rev))
                    -- Device info
                    local model = (Device.getDeviceModel and Device:getDeviceModel())
                        or (Device.model or "unknown")
                    local platform = (Device.getPlatform and Device:getPlatform())
                        or (Device.platform or "unknown")
                    table.insert(lines, T(_("Device: %1 (%2)"), model, platform))
                    -- TTS backend
                    local engine = self.tts_engine
                    if engine then
                        local backend_name = engine.backend or "none"
                        local backend_labels = {
                            espeak = "espeak-ng",
                            piper = "Piper",
                            pico = "Pico",
                            flite = "Flite",
                            festival = "Festival",
                            android = "Android",
                        }
                        table.insert(lines, T(_("TTS backend: %1"), backend_labels[backend_name] or backend_name))
                        -- Audio player
                        -- findAudioPlayer() only runs at first playback, so
                        -- before that the type is unset; on Android the JNI
                        -- bridge alone tells us the player is MediaPlayer.
                        local player = engine.audio_player_type
                            or (engine._android_tts and "android" or "none")
                        table.insert(lines, T(_("Audio player: %1"), player))
                    end
                    -- Plugin directory
                    table.insert(lines, T(_("Plugin path: %1"), PLUGIN_PATH or "unknown"))
                    UIManager:show(InfoMessage:new{
                        text = table.concat(lines, "\n"),
                        timeout = 10,
                    })
                end,
                help_text = _("Shows plugin version, Fern version, device model, active TTS backend, and audio player. Useful when reporting issues."),
            },
        },
    }
    -- Fern's fork updates with Fern: the upstream updater would install the
    -- upstream plugin over it. Also without Fern's theme loaded.
    if package.loaded.kobo_theme or self:_isFernFork() then
        local items = menu_items.audiobook.sub_item_table
        for i = #items, 1, -1 do
            if items[i].fern_updater then table.remove(items, i) end
        end
    end
end

--- True in Fern's fork of the plugin (_meta.lua: fern = true). Read once:
--- _meta.lua adds the plugin folder to package.path each time it runs.
local fern_fork
function Audiobook:_isFernFork()
    if fern_fork == nil then
        local ok, meta = pcall(dofile, (PLUGIN_PATH or "") .. "_meta.lua")
        fern_fork = ok and type(meta) == "table" and meta.fern == true
    end
    return fern_fork
end

--- Legacy hook: dictionary popup "DictButtonsReady" event (KOReader <= 2026.03).
--- KOReader 2026.07 removed the broadcast; _registerDictButtons() covers the
--- new addToDictButtons API instead.  Keep this handler so older releases
--- still get the buttons.
function Audiobook:onDictButtonsReady(dict_popup, buttons)
    if not self._init_ok then return end
    if dict_popup.is_wiki_fullpage then
        return
    end
    
    local plugin = self
    
    table.insert(buttons, {{
        id = "audiobook_play_aligned",
        text = _("Play aligned audiobook from here"),
        font_bold = false,
        callback = function()
            local selected_text = nil
            if dict_popup.highlight and dict_popup.highlight.selected_text then
                selected_text = plugin:_snapshotSelectedText(dict_popup.highlight.selected_text)
            end
            UIManager:close(dict_popup)
            plugin:_playAfterSelectionCloses(selected_text)
        end,
    }})
end

function Audiobook:startReadAlong(text, start_pos, anchor_xp)
    if not self._init_ok then self:_showInitError(); return end
    if not self:_audioOutputReady() then return end
    local page_text = text or self:getCurrentPageText()
    if not page_text or page_text == "" then
        UIManager:show(InfoMessage:new{
            text = _("Could not extract text from this page.\n\nThe document format may not be fully supported."),
            timeout = 3,
        })
        return
    end
    
    logger.dbg("Audiobook: Starting read-along with text length:", #page_text)
    
    -- If start position provided, start at that sentence (not the page top).
    local keep_text = false
    if start_pos and start_pos > 1 then
        -- Prefer the parser's sentence boundaries over a raw punctuation
        -- scan: abbreviations ("M.", "Fig. 3") fooled the scan.
        local sentence_start = start_pos
        local parser = self.text_parser
        if parser and parser.parseSentences then
            local sents = parser:parseSentences(page_text)
            for _, sent in ipairs(sents or {}) do
                local a, b = sent.start_pos or 0, sent.end_pos or 0
                if a > 0 and start_pos >= a and start_pos <= b then
                    sentence_start = a
                    break
                end
            end
        else
            for i = start_pos, 1, -1 do
                local char = page_text:sub(i, i)
                if char:match("[%.%?!]") then
                    sentence_start = i + 1
                    break
                end
                if i == 1 then
                    sentence_start = 1
                end
            end
        end

        -- Trim leading whitespace
        while sentence_start <= #page_text
                and page_text:sub(sentence_start, sentence_start):match("%s") do
            sentence_start = sentence_start + 1
        end

        page_text = page_text:sub(sentence_start)
        keep_text = true
        logger.dbg("Audiobook: Starting from position", sentence_start)
    end
    
    -- Check if TTS engine has a backend
    if not self.tts_engine.backend then
        UIManager:show(InfoMessage:new{
            text = self.tts_engine.backend_error
                or _("No TTS engine found.\n\nPlease install espeak-ng."),
            timeout = 8,
        })
        return
    end

    -- If we're using Bluetooth audio, start a lightweight watcher that
    -- will notify the user if all audio BT devices disconnect while
    -- read-along is active.  This runs infrequently and only while the
    -- plugin is in use to avoid extra battery drain.
    --
    -- Also probe for an audio player now, before synthesis starts, so we
    -- can warn the user immediately if no audio output is available instead
    -- of making them wait through TTS synthesis only to get an error.
    pcall(function()
        if not self.tts_engine.audio_player_type then
            self.tts_engine:findAudioPlayer()
        end
        if self.tts_engine.audio_player_type == "gst-bt" then
            BtUI.startWatcher(self)
            -- Start listening for BT headset media buttons (play/pause/next/prev)
            if self:getSetting("bt_media_control", true) then
                BtMediaControl.start(self)
            end
        end
        -- Kept separate from the watcher above so its start condition does not
        -- change, and widened to bluealsa.  A device that is paired but not
        -- connected is silent with no other symptom, so say so before
        -- synthesis rather than letting the user wait it out.
        BtUI.warnIfBtRouteSilent(self,
            self.tts_engine.audio_player_type == "gst-bt"
                or self.tts_engine.audio_player_type == "bluealsa")
    end)

    -- v0.1.9.6: Pre-synthesis warning when Piper (or another WAV-producing
    -- backend) is selected on a stripped-GStreamer Kindle.  The fallback to
    -- native Ivona TTS happens automatically, but users should know *before*
    -- synthesis starts so they aren't surprised by the voice change.
    if self.tts_engine._kindle_wav_playback_limited
        and self.tts_engine.backend == self.tts_engine.BACKENDS.PIPER then
        UIManager:show(InfoMessage:new{
            text = _(
                "Piper TTS is selected, but this Kindle model cannot play WAV files.\n\n"
                .. "Audio will use the built-in Kindle voice instead. "
                .. "Word highlighting may be slightly less precise."
            ),
            timeout = 6,
        })
    end

    -- Early no-audio warning: if the probe found no usable audio player
    -- and there is no BT device connected, warn before synthesis runs.
    if self.tts_engine._no_real_audio_output and not self.tts_engine._cached_player then
        if Device.isKindle and Device:isKindle() and not Utils.isLegacyKindleModel() then
            -- A speakerless Kindle can only play over Bluetooth, routed through
            -- the Amazon audio framework (audiomgrd) or the native Ivona voice.
            -- When no path is found, "Start anyway" would synthesize into a dead
            -- aplay device (pure silence), so show actionable guidance instead of
            -- a misleading Start button.  This matches the runtime refusal in
            -- ttsengine.lua and avoids suggesting the non-existent "native voice"
            -- menu entry (the Ivona path is selected automatically when usable).
            UIManager:show(InfoMessage:new{
                text = _("No audio output available.\n\nThis Kindle has no built-in speaker, so audio must play over Bluetooth, and the plugin could not find a working audio route.\n\nTry this:\n1. Pair and connect a Bluetooth audio device from the Kindle top-swipe menu (Settings), then start read-along again.\n2. If they are already connected, restart Fern so the plugin re-detects the audio output.\n\nIf it still fails, generate a bug report (Audiobook > Generate bug report) and share it on the GitHub issue."),
                timeout = 12,
            })
            return
        end
        local ConfirmBox = require("ui/widget/confirmbox")
        UIManager:show(ConfirmBox:new{
            text = _("No audio output. Start anyway?"),
            ok_text = _("Start"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                pcall(function() BtMediaControl.sendPlaybackStatus("playing") end)
                if self.media_sync then
                    pcall(function()
                        self.media_sync:stop(nil, { drop_chrome = true })
                    end)
                end
                self.sync_controller:start(page_text, { keep_text = keep_text, anchor_xp = anchor_xp })
            end,
        })
        return
    end

    -- Notify BT device that playback is starting
    pcall(function() BtMediaControl.sendPlaybackStatus("playing") end)

    -- Built-in audiobook chrome (mini bar) must not stay on screen: the TTS
    -- sync loop treats extra window-stack widgets as a menu and auto-pauses
    -- forever (UI appears frozen).
    if self.media_sync then
        pcall(function()
            self.media_sync:stop(nil, { drop_chrome = true })
        end)
    end

    self.sync_controller:start(page_text, { keep_text = keep_text, anchor_xp = anchor_xp })
end

-- ---------------------------------------------------------------------------
-- Media playback functions (audio files & EPUB Media Overlays)
-- ---------------------------------------------------------------------------

function Audiobook:_documentHasMediaOverlays(doc_path)
    if not doc_path then return false end
    local ext = doc_path:match("%.([^.]+)$") or ""
    if ext:lower() ~= "epub" then return false end
    -- Found once in this file, as long as it is the same one: a start asks
    -- three times. Another answer can be a failed look, so it is asked again.
    local ok, lfs = pcall(require, "libs/libkoreader-lfs")
    local attr = ok and lfs and lfs.attributes and lfs.attributes(doc_path)
    local file = attr and attr.size and attr.modification
        and table.concat({ attr.size, attr.modification, doc_path }, " ")
    if file and self._narrated_file == file then return true end
    -- Stop at the first matching entry. No second process or list of matches.
    local h = io.popen("exec unzip -l " .. require("util").shell_escape({doc_path}) .. " 2>/dev/null")
    if h then
        while true do
            local line = h:read("*l")
            if not line then break end
            if line:sub(-5):lower() == ".smil" then
                h:close()
                self._narrated_file = file
                return true
            end
        end
        h:close()
    end
    return false
end

function Audiobook:_hasMediaOverlays()
    if not self.ui or not self.ui.document then return false end
    if not self.ui.rolling then return false end
    local doc_path = self.ui.document.file_path or self.ui.document.file
    return self:_documentHasMediaOverlays(doc_path)
end

--- Storyteller-style read-along EPUBs ship a storyteller-readaloud.css
--- stylesheet. BookOrbit's text-only delivery keeps that stylesheet and the
--- sentence markup but removes the audio and the SMIL overlays, so a book
--- with the stylesheet and no SMIL is a read-along that arrived without its
--- narration. Used only to give a targeted hint on the "no audio" paths.
function Audiobook:_documentIsStrippedReadalong(doc_path)
    if not doc_path then return false end
    local ext = doc_path:match("%.([^.]+)$") or ""
    if ext:lower() ~= "epub" then return false end
    if self:_documentHasMediaOverlays(doc_path) then return false end
    local h = io.popen('unzip -l "' .. doc_path:gsub('"', '\\"') .. '" 2>/dev/null | grep -i "storyteller-readaloud.css"')
    if h then
        local out = h:read("*a") or ""
        h:close()
        return out:lower():find("storyteller-readaloud.css", 1, true) ~= nil
    end
    return false
end

--- Shared body of the narration-stripped hint shown by the three
--- "this book has no audio" code paths.
function Audiobook:_strippedReadalongNotice()
    return _("This book is a read-along copy without narration: its audio was stripped at delivery, most likely by BookOrbit.\n\nIn BookOrbit, set this device's read-along delivery to “Original” and download the book again to get the recorded narration.")
end

--- On Kindle there is no speaker/ALSA: audio only plays over Bluetooth A2DP.
--- Returns true if playback can proceed; otherwise prompts and returns false.
--- Non-Kindle devices always pass (their audio paths differ).  The 2007-2011
--- speaker Kindles are the exception: they have a real ALSA codec and no
--- Bluetooth at all, so they pass as soon as an ALSA card is visible.
function Audiobook:_audioOutputReady()
    if not (Device.isKindle and Device:isKindle()) then return true end
    if Utils.isLegacyKindleModel() then
        if Utils.probeKindleAlsaCard() then
            return true
        end
        -- No ALSA card: fall through so the BT probe produces its usual
        -- message rather than silently blocking with no explanation.
    end
    local connected = false
    local h = io.popen("lipc-get-prop com.lab126.audiomgrd audioOutputConnected 2>/dev/null")
    if h then
        local out = h:read("*a") or ""
        h:close()
        connected = tonumber(out:match("(%d+)")) == 1
    end
    if not connected then
        -- Nudge the Kindle BT stack to (re)connect the last-used device
        -- (KinAMP trick), then ask the user to retry once it is up.
        os.execute("lipc-set-prop com.lab126.btfd ensureBTconnection 1 2>/dev/null")
        os.execute("lipc-set-prop com.lab126.btfd BTenable '1:1' 2>/dev/null")
        UIManager:show(InfoMessage:new{
            text = _("No Bluetooth audio device connected.\n\nReconnecting your audio device\226\128\166 once connected, try again."),
            timeout = 5,
        })
        return false
    end
    return true
end

local function livePlayer(plugin)
    local bar = plugin.media_sync and plugin.media_sync.playback_bar
    if not bar or bar.suppressed or bar._none then return end
    if not (bar.visible or (bar.isVisible and bar:isVisible())) then return end
    local d=bar.dimen
    if bar.isExpanded and bar:isExpanded() then
        local tall=bar.getTallBar and bar:getTallBar()
        d=tall and tall.dimen or d
    end
    if d and d.w>0 and d.h>0 and d.y>0 then return d end
end

-- The panel reads this same request. A Cancel or Retry from an old
-- card cannot affect a new request, even for the same book.
function Audiobook:narrationWait()
    local request = self._audiobook_start_notice or self._start_failure
    if not (request and request.fern and not request.quiet) then return end
    return request
end

function Audiobook:_clearStartFailure()
    local failed = self._start_failure
    if not failed then return end
    self._start_failure = nil
    failed.fern.show(failed, "closed")
    self:_refreshNarrationCard()
end

-- Stop through the existing timer path even between its five-second checks.
function Audiobook:_startExpired()
    if not self._sleep_timer_end or self._sleep_timer_end > os.time() then return false end
    if self._sleep_timer_check then self._sleep_timer_check() end
    self:_closeAudiobookStartNotice()
    return true
end

function Audiobook:_startFailed(kind, cause, request)
    request = request or self._audiobook_start_notice
    if not (request and request.fern) then return false end
    if request == self._audiobook_start_notice then
        if self._overlay_job and not self._overlay_job.prepare_only then self:_cancelOverlayLoad("failed") end
        self:_closeAudiobookStartNotice()
    elseif self._audiobook_start_notice or self._audiobook_pending_start then
        return false
    end
    local failed = { kind = "start", fern = request.fern, retry = true,
        player = function() return livePlayer(self) end, document = request.document,
        help = cause or _("Try again."),
        failure = kind == "audio" and _("Audio playback failed.")
            or kind == "load" and _("Could not load the built-in audiobook.") or _("Could not start the audiobook.") }
    if request.choose then
        failed.failure, failed.retry_label = request.choose, _("Choose a device")
    end
    self._start_failure = failed
    failed.run = function(id)
        if self._start_failure ~= failed then return end
        self:_clearStartFailure()
        if id == "retry" and not self._bt_suspended and not self._bt_closed
                and (self.ui and self.ui.document) == request.document then request.restart() end
    end
    -- The panel's card tells it, and marks it as seen. When the panel closes before that, the book does.
    failed.reveal = function()
        if self._start_failure ~= failed or failed.seen or failed.window then return end
        failed.fern.show(failed, "failed", failed.run)
    end
    local panel = self.ui and self.ui._kobo_panel
    if not (request.panel and request.panel.visible
            or panel and panel.visible and panel.showsNarrationCard and panel:showsNarrationCard()) then
        failed.reveal()
    end
    self:_refreshNarrationCard()
    return true
end

-- A decoder error can arrive after the start notice has already closed.
-- The caller checks the stream generation before handing us the failure.
function Audiobook:showAudioFailure(cause, retry, current)
    local wait = fernModule("Wait")
    if not wait or self._bt_suspended or self._bt_closed then return false end
    self:_clearStartFailure()
    local detail = tostring(cause or _("Try again.")):gsub("KOReader", "Fern")
    local choose
    if detail:find("No Bluetooth audio device connected",1,true) or detail:find("No audio device connected",1,true) then
        choose,detail = _("Audio playback failed: No Bluetooth audio device connected."), _("Choose a device to listen.")
    elseif detail:find("Reconnecting the audio device",1,true) then
        choose,detail = _("The audio device isn’t connected."), _("Fern is reconnecting it for you. Play works again once it’s connected.")
    elseif detail:find("Turning Bluetooth on",1,true) then
        choose,detail = _("No audio device chosen yet."), _("Fern is turning Bluetooth on. Choose a device to listen.")
    end
    return self:_startFailed("audio", detail, {
        fern = wait, document = self.ui and self.ui.document, choose = choose,
        restart = function()
            if current and not current() then return end
            if choose then self:openHeadphonePicker() else self:_startReaderAudiobook(retry, true) end
        end,
    })
end

-- A worker can accept Play and then fail in silence. Bind the change to
-- this part and start. The read-along sync tick already calls
-- _replaceFinishedMark on first sound. Files have no such callback.
local function currentMark(plugin, ms)
    local mark = plugin._on_sound
    if mark and mark.sync == ms and mark.gen == ms._chain_generation
            and mark.engine == ms.media_engine and mark.path == mark.engine.current_path then
        return mark
    end
end

function Audiobook:_markOnSound(clear, doc, chapter)
    local ms = self.media_sync
    local engine = ms.media_engine
    if not engine or not engine.heardFrom then return end
    local mark = {sync=ms, gen=ms._chain_generation, engine=engine, path=engine.current_path,
        clear=clear, doc=doc, chapter=chapter}
    self._on_sound = mark
    if not clear then return end
    local function check()
        if self._on_sound ~= mark then return end
        if currentMark(self, self.media_sync) and ms.state ~= ms.STATE.STOPPED
                and not self._bt_closed and not self._bt_suspended then
            if engine:heardFrom() then
                self._on_sound = nil
                self:_clearPosition(clear)
                return
            end
            if ms.state == ms.STATE.PAUSED then return end
            if ms.state == ms.STATE.PLAYING then
                UIManager:scheduleIn(0.1, check)
                return
            end
        end
        self._on_sound = nil
    end
    mark.check = check
    UIManager:scheduleIn(0.1, check)
end

-- Stop still needs the identity of an unheard start to protect the old
-- checkpoint. Retire the pending action without losing that guard.
local function cancelPausedMark(plugin)
    local mark = currentMark(plugin, plugin.media_sync)
    if mark and mark.sync.state == mark.sync.STATE.PAUSED then
        mark.canceled = true
    end
end

-- An immediate failure can call back inside play(), before it returns.
-- Keep the requested change available to Retry during that call too.
local function startWithMark(plugin, mark, start)
    local notice = plugin._audiobook_start_notice
    if notice then notice.progress_intent = mark end
    local started = start()
    if notice then notice.progress_intent = nil end
    if started and mark then plugin:_markOnSound(mark.clear, mark.doc, mark.chapter) end
    return started
end

-- Capture the failed part before Stop resets the engine and playlist.
function Audiobook:decoderFailed(ms, gen, cause)
    if ms ~= self.media_sync or gen ~= ms._chain_generation or not fernModule("Wait")
            or self._bt_suspended or self._bt_closed then return false end
    local engine = ms.media_engine
    local path = engine and engine.current_path
    local timing, chapters, cover, files = ms.timing_data, ms.chapters, ms.cover_path, ms.playlist_files
    if not path or not timing then return false end
    local part = files and files[ms.current_playlist_idx]
    local original = part and part.path or path
    local notice = self._audiobook_start_notice
    local mark = currentMark(self, ms) or (notice and notice.progress_intent)
    local ok, sample = pcall(engine.getPosition, engine)
    local clock = engine._pulse_clock
    local heard = engine.heardFrom and engine:heardFrom()
    local at = heard and (clock and clock.last or ok and tonumber(sample))
        or (clock and clock.start) or ms._start_position or ms._seek_mark or engine._seek_offset or 0
    self._decoder_stop = {heard=heard, at=at}
    local stopped_ok, err = pcall(ms.stop, ms)
    self._decoder_stop = nil
    if not stopped_ok then error(err, 0) end
    if mark and mark.clear and heard then self:_clearPosition(mark.clear) end
    self._on_sound = nil
    local stopped = ms._chain_generation
    local function current()
        return self.media_sync == ms and ms.media_engine == engine
            and ms._chain_generation == stopped and ms.state == ms.STATE.STOPPED
    end
    return self:showAudioFailure(cause, function()
        if not current() then return end
        return startWithMark(self, not heard and mark, function()
            return ms:start(path, timing, chapters, cover, files, original, at)
        end)
    end, current)
end

-- The Libra Colour has no fallback speaker for the native PulseAudio path.
-- Gate explicit reader starts before EPUB inspection, extraction and decoding.
function Audiobook:_startReaderAudiobook(start, resume_after_connect, required_address, new_media, panel, replace)
    self:_clearStartFailure()
    local bt = self.bt_manager
    if not (bt and bt:supportsAutoReadAlongBluetooth()) then
        return start()
    end
    finishWakeWrite("Play") -- a wake that fails ends the read-along it found, not this one
    if self._bt_closed or self._bt_suspended then return end
    self._selection_start = nil -- also on a second Play during the copy
    local previous = self._audiobook_start_notice
    local retained
    if previous then
        if not previous.fern then return end
        if not (replace or new_media) then
            previous.fern.show(previous, "again")
            return
        end
        local job = self._overlay_job
        if replace and not new_media and job and not job.prepare_only
                and job.document == (self.ui and self.ui.document) and job.doc_path == self:_openDocPath()
                and (not job.epub_fp or job.parser.sameFingerprint(
                    job.epub_fp, job.parser:_epubFingerprint(job.doc_path))) then
            -- Keep the work and its Cancel control while the new word checks
            -- the route. A completion in that gap cannot start the old word.
            cancelPausedMark(self)
            retained = previous
            job.retargeting = true
            job.on_state_changed = nil
        else
            previous.run("cancel")
        end
    end
    self._audiobook_pending_start = nil
    -- A start after wake is the reader's own choice: the wake check no longer ends the session.
    self._wake_readalong = nil
    -- A newer request invalidates any picker still holding an older sentence.
    self:_closeHeadphonePicker("superseded")
    -- Explicit Play replaces the old playback intent. Keep the shared route request.
    if resume_after_connect then self._bt_wake_request = nil end

    local function showNotice(text)
        local notice
        local function cancel()
            if self._audiobook_start_notice == notice then self._audiobook_start_notice = nil end
        end
        if package.loaded.kobo_theme then
            local ButtonDialog = require("ui/widget/buttondialog")
            notice = ButtonDialog:new{
                title = text,
                modal = true,
                dismissable = true,
                honor_silent_mode = false,
                onCloseWidget = function(dialog)
                    UIManager:setDirty(nil, "ui", dialog.movable.dimen)
                end,
                tap_close_callback = cancel,
                buttons = {{ { text = _("Cancel"), callback = function() notice:onClose() end } }},
            }
        else
            notice = InfoMessage:new{
                text = text, icon = "lucide-fine/hourglass", dismissable = true,
                honor_silent_mode = false, dismiss_callback = cancel,
            }
        end
        self._audiobook_start_notice = notice
        UIManager:show(notice)
        return notice
    end
    local document = self.ui and self.ui.document
    local action = self:currentReadAlongBluetoothAction()
    local route_request = {}
    local function valid(notice)
        if self._audiobook_start_notice ~= notice or notice.route_request ~= route_request then return false end
        if self._bt_closed or self._bt_suspended or (self.ui and self.ui.document) ~= document
                or action ~= self:currentReadAlongBluetoothAction() then
            self:_closeAudiobookStartNotice()
            return false
        end
        return true
    end
    local resume = start
    local function chooseDevice(power_failure, for_list)
        local play = self._audiobook_start_notice
        self:_closeAudiobookStartNotice()
        if power_failure then
            -- The radio did not come up: no sentence stays queued behind this notice.
            BtUI.showPlaybackDevicePicker(self, nil, { initial = "power", failure = power_failure })
            return
        end
        -- Play has Bluetooth now: a scan that is canceled later no longer turns it off.
        local note = bluetooth_for_list
        self:keepBluetoothOn(false, note and (note == for_list or note.canceled or play and note.play == play))
        if note then note.canceled, note.play = nil, nil end
        local on_connected, opts
        if resume_after_connect then
            local request = {}
            self._audiobook_pending_start = request
            local function current()
                return self._audiobook_pending_start == request and not self._bt_closed
                    and not self._bt_suspended and (self.ui and self.ui.document) == document
            end
            request.valid = current
            on_connected = function(address)
                if not current() then
                    if self._audiobook_pending_start == request then self._audiobook_pending_start = nil end
                    return
                end
                self._audiobook_pending_start = nil
                self:_startReaderAudiobook(resume, true, address, new_media, panel, replace)
                return true
            end
            opts = {
                valid = current,
                -- Cancel, × or invalidation drops this exact sentence.
                on_dismissed = function()
                    if self._audiobook_pending_start == request then self._audiobook_pending_start = nil end
                end,
            }
        end
        local picker = BtUI.showPlaybackDevicePicker(self, on_connected, opts)
        -- Play may arrive during the automatic check or after it left the
        -- AirPods alone. The dialog still owns the one queued start.
        if picker and on_connected and not required_address then
            local saved = self:getSetting("bt_device_addr")
            local pending = bt._restore_request
            if saved and ((pending and pending.addr == saved and pending.reconnect_saved and not pending.manual)
                    or (not pending and bt._airpods_busy_addr == saved)) then
                bt:restoreReadAlongBluetooth(self, nil, nil, true, opts.valid)
            end
        end
    end
    -- Re-positioning inside a live session (playing or paused) only re-probes
    -- the route: no "Loading audiobook…" box. A quiet token still guards
    -- re-entry and validity until the probe runs.
    -- Loading different media (a plain audio file) is a real load and keeps the notice.
    local wait = fernModule("Wait")
    local quiet = not new_media and self:_readerSessionActive(document)
    local time = wait and require("ui/time")
    local began = time and time.now()
    local function fernNotice()
        local notice = { kind = "start", quiet = quiet, fern = wait, document = document, panel = panel,
            player = function() return livePlayer(self) end }
        self._audiobook_start_notice = notice
        notice.run = function(id)
            if self._audiobook_start_notice ~= notice or id ~= "cancel" then return end
            cancelPausedMark(self)
            if self._overlay_job and not self._overlay_job.prepare_only then
                self:_cancelOverlayLoad("canceled")
            end
            self:_closeAudiobookStartNotice()
        end
        -- A prepared start completes on the first tick, before paint.
        -- Only a real wait needs Cancel. Its clock runs from Play.
        notice.reveal = function()
            if quiet or notice.window or self._audiobook_start_notice ~= notice then return end
            if notice.panel and notice.panel.visible then return self:_refreshNarrationCard() end
            notice.elapsed = time.to_s(time.now() - began)
            wait.show(notice, "waiting", notice.run)
        end
        return notice
    end
    local notice
    if retained then
        notice = retained
        notice.panel = panel
    elseif wait then
        local preparing = self._overlay_job
        if preparing and preparing.preparation then
            wait.show(preparing.preparation, "closed")
            preparing.preparation = nil
        end
        notice = fernNotice()
    elseif quiet then
        notice = { quiet = true }
        self._audiobook_start_notice = notice
    else
        notice = showNotice(_("Loading audiobook…"))
    end
    local guarded
    local function route()
        if self:_startExpired() then return end
        local address = required_address or self:getSetting("bt_device_addr")
        local output = bt:readAlongPulseSink(type(address) == "string" and address or nil, required_address ~= nil)
        if output then
            self:keepBluetoothOn()
            if self:_startExpired() then return end
            -- Only this synchronous start may consume the verified sink.
            -- An async copy returns here for a fresh check before it plays.
            if wait and type(output) == "string" then self._play_sink = output end
            self._playback_failure_shown = nil
            local ok, err = pcall(resume)
            self._play_sink = nil
            if not ok or err == false then
                logger.warn("Audiobook: could not start reader playback:", err)
                if self._start_failure or self:_startFailed("start") then return end
                self:_closeAudiobookStartNotice()
                -- Without FernWait.lua, the player's own message already gives the cause.
                if not wait and self._playback_failure_shown then return end
                UIManager:show(InfoMessage:new{ text = _("Could not start the audiobook."), timeout = 4 })
            elseif self._audiobook_start_notice == notice and not (wait and self._overlay_job
                    and not self._overlay_job.prepare_only and not self._overlay_job.retargeting) then
                self:_closeAudiobookStartNotice()
            end
        elseif bt:isPowered() and not bt._readalong_power then -- one under way may still end in a late off: join it
            chooseDevice()
        else
            local function powerOn()
                local function active() return valid(notice) end
                local note = bluetooth_for_list -- of a list that closed a moment ago
                local for_list = note and note.canceled and note or not self:_bluetoothAskedFor() and {} or nil
                if for_list and self:bluetoothTurnedOffByUser() then for_list.was_off = true end
                bluetooth_for_list = for_list
                bt:powerOnReadAlong(active, function(powered)
                    if not active() then return end
                    if powered then
                        chooseDevice(nil, for_list)
                    else
                        chooseDevice(_("Could not turn Bluetooth on. Check Bluetooth on Kobo Home and try again."))
                    end
                end)
            end
            -- Powering the radio is a real wait: show the box even mid-session,
            -- and let it paint before the first power-on step.
            if notice.quiet and not wait then
                notice = showNotice(_("Loading audiobook…"))
                notice.route_request = route_request
                return guarded(powerOn)
            end
            powerOn()
        end
    end
    local function bindRoute(request)
        request.route_request = route_request
        if not wait then return end
        request.restart = function() self:_startReaderAudiobook(start, resume_after_connect, nil, new_media, panel, replace) end
        -- Reuse the ordinary Play route without another tick. A manual
        -- device change supersedes the address used before the copy.
        request.afterWait = function(continue)
            if self._audiobook_start_notice ~= request or request.route_request ~= route_request then return end
            action, required_address = self:currentReadAlongBluetoothAction(), nil
            resume = continue
            route()
        end
    end
    bindRoute(notice)
    if retained then
        -- Once the new sentence needs a different copy, the old window's
        -- Cancel belongs to the old work. The new wait gets its own control.
        notice.replace_wait = function()
            self:_closeAudiobookStartNotice()
            notice = fernNotice()
            bindRoute(notice)
        end
    end
    -- A failing route step must not leave the (possibly invisible) start token
    -- behind, or every later Play in this book would be ignored.
    guarded = function(step)
        local schedule = wait and UIManager.nextTick or UIManager.tickAfterNext
        schedule(UIManager, function()
            if not valid(notice) then return end
            local ok, err = pcall(step)
            if ok and notice.reveal then notice.reveal() end
            if not ok then
                logger.warn("Audiobook: could not check the audio route:", err)
                if self._audiobook_start_notice ~= notice or self:_startFailed("start") then return end
                self:_closeAudiobookStartNotice()
                UIManager:show(InfoMessage:new{ text = _("Could not start the audiobook."), timeout = 4 })
            end
        end)
    end
    guarded(route)
end

-- The book's full refresh, with Fern's close-refresh patch. A closing window
-- and a new narration session owe one. It is kept while this returns true,
-- because the page is still changing, and paid at the next clean paint.
-- Whatever makes this false closes a window or calls _payPageRefresh, except
-- a pause: nothing flashes by itself then, and Play goes on with the wait.
-- With `or_paused`, a start that waits in a pause counts too.
function Audiobook:isNarrationStartPending(or_paused)
    local ms = self.media_sync
    return (self._selection_start or self._audiobook_start_notice or self._audiobook_pending_start
        or (self._overlay_job and not self._overlay_job.prepare_only)
        or (ms and ms._start_wait and (or_paused or ms.state == ms.STATE.PLAYING))) and true or false
end

function Audiobook:_payPageRefresh()
    if UIManager.fernPayRefresh then UIManager:fernPayRefresh(self.ui) end
end

function Audiobook:_closeAudiobookStartNotice()
    local notice = self._audiobook_start_notice
    if notice then
        self._selection_start = nil
        self._audiobook_start_notice = nil
        if self._overlay_job and self._overlay_job.retargeting then
            self:_cancelOverlayLoad("canceled")
        end
        if notice.fern then
            notice.fern.show(notice, "closed")
            if notice.panel then self:_refreshNarrationCard() end
            self:_payPageRefresh()
        elseif notice.quiet then self:_payPageRefresh() else UIManager:close(notice) end
    end
end

--- True while this book's read-along session is playing or paused, so a
--- re-position (double tap, play from here) needs no loading notice.
--- STOPPED covers first play, an armed-but-unplayed restore and a hard stop.
function Audiobook:_readerSessionActive(document)
    local ms = self.media_sync
    if not (ms and ms.overlay_mode and ms.STATE) then return false end
    if ms.state ~= ms.STATE.PLAYING and ms.state ~= ms.STATE.PAUSED then return false end
    if not (ms.media_engine and ms.media_engine.current_path) then return false end
    local doc_path = document and (document.file_path or document.file)
    return doc_path ~= nil and self._smil_doc_path == doc_path
end

function Audiobook:startMediaPlayback(options)
    options = options or {}
    if not self._init_ok or not self.media_sync then
        self:_showInitError()
        return
    end
    if not self:_audioOutputReady() then return end

    local doc_path = self.ui and self.ui.document and (self.ui.document.file_path or self.ui.document.file)
    if doc_path then
        -- Reader mode: keep existing auto-detection behavior.
        self:_startReaderAudiobook(function()
            local panel = options.underneath
            if panel and UIManager:isWidgetShown(panel) then
                -- Keep the newly opened bar below the panel that started it.
                local modal = panel.modal
                panel.modal = true
                local ok, err = pcall(self._startMediaPlaybackForDocument, self, doc_path, options.on_state_changed)
                panel.modal = modal
                if not ok then error(err, 0) end
            else
                self:_startMediaPlaybackForDocument(doc_path, options.on_state_changed)
            end
        end, true, nil, nil, options.on_state_changed and self.ui._kobo_panel)
        return
    end

    -- FileManager / browser mode
    if self:_isFileManager() then
        self:_startAlignedPlaybackFromFileManager(self.ui)
        return
    end

    UIManager:show(InfoMessage:new{
        text = _("No document is currently open."),
        timeout = 3,
    })
end

function Audiobook:_startMediaPlaybackForDocument(doc_path, on_state_changed)
    -- Try SMIL Media Overlays first
    if self:_hasMediaOverlays() then
        self:_startSmilPlayback(doc_path, nil, true, { on_state_changed = on_state_changed })
        return
    end

    -- No SMIL: try to auto-detect a matching audiobook file
    local settings = self.ui and self.ui.doc_settings
    local remembered = settings and settings:readSetting("audiobook_matching_audio")
    local matching_audio = self:_findMatchingAudiobook(doc_path, remembered)
    if matching_audio then
        if settings and matching_audio ~= remembered then
            settings:saveSetting("audiobook_matching_audio", matching_audio)
        end
        -- The route check has already succeeded for this Play action.
        local saved = self:_getSavedPosition(matching_audio)
        local started = self:_startAudioFile(matching_audio, nil, saved and saved > 30 and saved or 0)
        if started == false then self:_startFailed("start") end
        if on_state_changed then on_state_changed() end
        return
    end

    -- Nothing found
    local stripped = self:_documentIsStrippedReadalong(doc_path)
    if unavailable(stripped) then return end
    if stripped then
        UIManager:show(InfoMessage:new{
            text = self:_strippedReadalongNotice(),
            timeout = 8,
        })
        return
    end
    UIManager:show(InfoMessage:new{
        text = _("No narration in this book."),
        timeout = 5,
    })
end

function Audiobook:_isFileManager()
    return self.ui and self.ui.file_chooser and not self.ui.document
end

function Audiobook:_getFileManagerSelectedFile(file_manager)
    local ok, selected = pcall(function()
        if file_manager.file_chooser and file_manager.file_chooser.getSelectedFile then
            return file_manager.file_chooser:getSelectedFile()
        end
        if file_manager.file_chooser and file_manager.file_chooser.selected then
            local sel = file_manager.file_chooser.selected
            if type(sel) == "table" then
                return sel[1] or sel.path
            end
            return sel
        end
        return nil
    end)
    if ok then return selected end
    return nil
end

function Audiobook:_isBookFile(path)
    local ext = (path:match("%.([^.]+)$") or ""):lower()
    local book_exts = {
        epub = true, mobi = true, azw = true, azw3 = true, prc = true,
        fb2 = true, pdf = true, djvu = true, cbz = true, cbr = true,
        cbt = true, txt = true, html = true, htm = true, xhtml = true,
        rtf = true, doc = true, docx = true,
    }
    return book_exts[ext] == true
end

function Audiobook:_startAlignedPlaybackFromFileManager(file_manager)
    local selected = self:_getFileManagerSelectedFile(file_manager)
    if selected then
        self:_startAlignedPlaybackFromBrowserPath(file_manager, selected)
        return
    end

    -- No file selected: ask the user to pick one.
    local home_dir = require("datastorage").getDataDir() or "/mnt"
    self:_choosePath{
        title = _("Select a book"),
        path = home_dir,
        select_file = true,
        onConfirm = function(file_path)
            self:_startAlignedPlaybackFromBrowserPath(file_manager, file_path)
        end,
    }
end

local playable = { mp3=true, m4a=true, m4b=true, ogg=true, opus=true, flac=true, wav=true, aac=true, wma=true }
local function audioFile(name)
    return playable[(name:match("%.([^.]+)$") or ""):lower()] == true
end

function Audiobook:_choosePath(options)
    if options.fern_kind == "audio" then options.file_filter = audioFile end
    -- Every caller here opens one file. A folder only leads to its contents.
    options.select_directory = false
    local files = package.loaded.fern_file_actions
    if files and files.choose then return files.choose(options) end
    UIManager:show(require("ui/widget/pathchooser"):new(options))
end

function Audiobook:_startAlignedPlaybackFromBrowserPath(file_manager, path)
    if not path then return end
    local ext = (path:match("%.([^.]+)$") or ""):lower()

    if not self:_isBookFile(path) then
        if narrationNotice(_("Could not open the book"), T(_("Unsupported file type for aligned audiobook: %1"), ext), true) then return end
        UIManager:show(InfoMessage:new{
            text = T(_("Unsupported file type for aligned audiobook: %1"), ext),
            timeout = 4,
        })
        return
    end

    -- Check for SMIL overlays before opening the book so we can decide
    -- cleanly whether to start playback or show the missing-metadata warning
    -- once ReaderUI loads.
    local has_overlays = (ext == "epub") and self:_documentHasMediaOverlays(path)

    -- Open the book. The FileManager plugin instance is about to be torn
    -- down and replaced by a ReaderUI plugin instance, so we cannot poll
    -- self:_hasMediaOverlays() here. Store a pending request and let the
    -- ReaderUI instance handle it after its document loads.
    -- Opening can pause at the metadata prompt. Register Play first so
    -- sleep can cancel it even before the reader instance exists.
    local pending = { path = path, action = has_overlays and "start" or "warn" }
    Audiobook._pending_aligned_start = pending
    local ok, err = pcall(function()
        file_manager:openFile(path)
    end)
    if not ok then
        if Audiobook._pending_aligned_start == pending then Audiobook._pending_aligned_start = nil end
        if narrationNotice(_("Could not open the book"), path:match("([^/]+)$") or path, true) then return end
        UIManager:show(InfoMessage:new{
            text = T(_("Could not open the book: %1"), tostring(err)),
            timeout = 4,
        })
    end
end

function Audiobook:_checkPendingAlignedStart()
    local pending = Audiobook._pending_aligned_start
    if not pending then return end
    if not self._init_ok or not self.media_sync then return end
    if not self.ui or not self.ui.document then return end

    local doc_path = self.ui.document.file_path or self.ui.document.file
    if not doc_path or doc_path ~= pending.path then return end

    Audiobook._pending_aligned_start = nil
    -- Sleep invalidates the action even if Fern wakes before this delay ends.
    local action, document = self:currentReadAlongBluetoothAction(), self.ui.document
    UIManager:scheduleIn(0.5, function()
        if pending.action == "start" then
            if self:currentReadAlongBluetoothAction() ~= action or not self.ui or self.ui.document ~= document then return end
            if self:_openDocPath() == doc_path then
                self:_startReaderAudiobook(function() self:_startMediaPlaybackForDocument(doc_path) end, true)
            end
        else
            local text
            local stripped = self:_documentIsStrippedReadalong(doc_path)
            if unavailable(stripped) then return end
            if stripped then
                text = self:_strippedReadalongNotice() .. "\n\n" .. _("Play unaligned audiobook or Start music playlist can still play a separate audio file.")
            else
                text = _("This book has no built-in audiobook. Use Play unaligned audiobook or Start music playlist to play a separate audio file.")
            end
            UIManager:show(InfoMessage:new{
                text = text,
                timeout = 8,
            })
        end
    end)
end

function Audiobook:addToFileManager(file_manager, menu_items)
    if not menu_items.audiobook_browser then
        menu_items.audiobook_browser = {
            text = _("Play aligned/enriched audiobook"),
            enabled_func = function()
                return (self._init_ok and self.media_sync ~= nil) or false
            end,
            callback = function()
                self:_startAlignedPlaybackFromFileManager(file_manager)
            end,
        }
    end
end

function Audiobook:onShowFileDialog(file_manager, file)
    local ok = pcall(function()
        local dialog = file_manager.file_dialog or file_manager.dialog
        local buttons = dialog and dialog.buttons
        if not buttons then return end
        table.insert(buttons, {{
            id = "audiobook_aligned_browser",
            text = _("Play aligned/enriched audiobook"),
            callback = function()
                UIManager:close(dialog)
                self:_startAlignedPlaybackFromBrowserPath(file_manager, file)
            end,
        }})
    end)
    if not ok then
        logger.warn("Audiobook: failed to add browser aligned-audiobook button")
    end
end

--- Session diagnostic snapshot for the built-in audiobook (EPUB Media
--- Overlay) load path.  Surfaced in bug reports; user-facing UI never
--- shows these strings.
function Audiobook:_noteOverlayDiag(fields)
    self._overlay_diag = self._overlay_diag or {}
    for k, v in pairs(fields) do
        self._overlay_diag[k] = v
    end
    if fields.ok == true then
        self._overlay_diag.error = nil
    end
    self._overlay_diag.at = os.date("!%Y-%m-%dT%H:%M:%SZ")
end

--- User-facing progress only; SMIL filenames and counts go to debug.log.
function Audiobook:_smilProgressUi(loading_msg)
    local displayed_step
    return function(prog)
        if not prog then return end
        if prog.phase == "smil" and prog.total then
            local name = prog.detail and tostring(prog.detail):match("([^/]+)$")
                or tostring(prog.detail or "")
            dlog("overlay SMIL", tostring(prog.current) .. "/" .. tostring(prog.total), name)
            if not (type(prog.total) == "number" and prog.total > 0 and type(prog.current) == "number"
                    and prog.current >= 0 and prog.current <= prog.total) then return end
            local step = math.floor(10 * prog.current / prog.total)
            if step == displayed_step then return end
            displayed_step = step
            if loading_msg.kind == "percentage" then
                loading_msg.percent = step * 10
                package.loaded.fern_wait.show(loading_msg, "waiting")
                UIManager:forceRePaint()
                return
            end
            loading_msg.text = T(_("Loading audiobook… %1%"), step * 10)
        elseif prog.phase == "done" then
            dlog("overlay parse done", tostring(prog.detail or ""),
                "n=", tostring(prog.current))
            return
        else
            return
        end
        loading_msg:free()
        loading_msg:init()
        -- Refresh at visible progress steps during the blocking parse.
        UIManager:setDirty(loading_msg, "ui")
        UIManager:forceRePaint()
    end
end

-- ── Background overlay load ─────────────────────────────────────────

--- Where the reader is. KOReader's own note of it: it changes when the reader
--- moves, not when a reflow, as for the player's space, moves the page's start.
function Audiobook:_readerXPointer()
    local ok, xp = pcall(function() return self.ui.rolling.xpointer or self.ui.document:getXPointer() end)
    return ok and xp or nil
end

--- Whether the reader went somewhere else since `from` (_readerXPointer). A
--- page turned and turned back is no move: KOReader then names its first line.
function Audiobook:_readerMoved(from)
    if from == self:_readerXPointer() then return false end
    local ok, here = pcall(function() return self.ui.document:isXPointerInCurrentPage(from) end)
    return not (ok and here)
end

function Audiobook:_openDocPath()
    local doc = self.ui and self.ui.document
    return doc and (doc.file_path or doc.file) or nil
end

--- True when text_doc, a timing entry's content document, is the spine's n-th
--- one. Two chapter files can have one name in different folders, so the path
--- in the book decides where it is known (a timing cache from an older build
--- has none), else the name.
function Audiobook:_isSpineDoc(parser, n, text_doc)
    local base = (parser._spine_hrefs or {})[n]
    if not base or not text_doc or text_doc:match("([^/]+)$") ~= base then return false end
    local paths = parser._spine_paths or {}
    if paths[n] == text_doc then return true end
    for _, path in ipairs(paths) do
        if path == text_doc then return false end -- another file of that name
    end
    return true
end

--- A content document's title in the book's contents, or nil.
function Audiobook:_smilChapterTitle(parser, text_doc)
    local titles = parser._chapter_titles
    if not (titles and text_doc) then return nil end
    return titles[text_doc] or titles[text_doc:match("([^/]+)$")]
end

--- First narrated sentence on the page the reader is on (the sentence that
--- runs onto it when none starts there). nil when the page's content
--- document has no narration or its ids cannot be resolved.
function Audiobook:_entryOnCurrentPage(parser, timing_data)
    local doc = self.ui and self.ui.document
    if not (doc and parser and timing_data and doc.getXPointer
            and doc.getPageFromXPointer and doc.getNormalizedXPointer) then
        return nil
    end
    local cur_xp = doc:getXPointer()
    local frag_idx = cur_xp and tonumber(cur_xp:match("DocFragment%[(%d+)%]"))
    local base = frag_idx and (parser._spine_hrefs or {})[frag_idx]
    if not base then return nil end
    -- The answer belongs to this page lookup, including negative matches.
    local list, matches = {}, {}
    for _, e in ipairs(timing_data) do
        local path = e.text_doc
        if e.audio_path and e.fragment_id and path then
            if matches[path] == nil then matches[path] = self:_isSpineDoc(parser, frag_idx, path) end
            if matches[path] then list[#list + 1] = e end
        end
    end
    if #list == 0 then return nil end
    local cur_page = doc:getPageFromXPointer(cur_xp)
    if not cur_page then return nil end
    local frag_tag = "DocFragment[" .. frag_idx .. "]"
    -- crengine namespaces ids of merged content documents as
    -- "_doc_fragment_<n-1>_ <id>"; try that first, then the raw id.
    local ns = string.format("#_doc_fragment_%d_ ", frag_idx - 1)
    local function resolve(id)
        local ok, xp = pcall(doc.getNormalizedXPointer, doc, ns .. id)
        if ok and xp and xp ~= false then return xp end
        ok, xp = pcall(doc.getNormalizedXPointer, doc, "#" .. id)
        if ok and xp and xp ~= false then return xp end
        return nil
    end
    local function page_of(e)
        local xp = resolve(e.fragment_id)
        -- Ids can repeat across chapters: only trust a hit in this document.
        if not xp or not xp:find(frag_tag, 1, true) then
            return nil
        end
        local ok2, pg = pcall(doc.getPageFromXPointer, doc, xp)
        return ok2 and pg or nil
    end
    -- Binary search: first entry on or after the current page.
    local lo, hi, found, found_pg = 1, #list, nil, nil
    while lo <= hi do
        local mid = math.floor((lo + hi) / 2)
        local pg = page_of(list[mid])
        if not pg then return nil end
        if pg >= cur_page then
            found, found_pg, hi = mid, pg, mid - 1
        else
            lo = mid + 1
        end
    end
    if not found then
        found, found_pg = #list, cur_page -- page is past the last sentence
    end
    if found_pg > cur_page and found > 1 then
        found = found - 1 -- nothing starts here: the sentence running onto it
    end
    return list[found]
end

--- Remove a book's overlay cache directory. Used before a background parse
--- and when one is cancelled: a killed unzip can leave a partial audio file,
--- and the extractor trusts any file that exists. The background path runs
--- when no stored timing parse exists, and then nothing is lost here. It also
--- runs when the stored timing has no chapter paths and the book has two
--- chapter files of one name: the unpacked audio goes too, and is unpacked
--- again.
function Audiobook:_removeOverlayCacheFor(doc_path)
    if not (doc_path and PLUGIN_PATH) then return end
    local EMO = self:_overlayCacheModule()
    if not (EMO and EMO._simpleHash) then return end
    local dir = PLUGIN_PATH:gsub("/$", "") .. "/cache/overlays/"
        .. EMO:_simpleHash(doc_path)
    os.execute("rm -rf '" .. dir:gsub("'", "'\\''") .. "'")
    logger.warn("Audiobook: cleared overlay cache", dir)
end

function Audiobook:_showOverlayLoadUnavailable(on_state_changed, prepare_only)
    if not prepare_only and self:_startFailed("load") then return end
    if not prepare_only then self:_closeAudiobookStartNotice() end
    if on_state_changed then on_state_changed() end
    UIManager:show(InfoMessage:new{
        text = _("Could not load the built-in audiobook. Try again."),
        timeout = 4,
    })
end

-- Let overlay jobs and media state changes settle before updating the card.
function Audiobook:_refreshNarrationCard()
    local panel = self.ui and self.ui._kobo_panel
    if not (panel and panel.visible and panel.refreshNarrationCard) or self._narration_card_refresh == panel then return end
    self._narration_card_refresh = panel
    UIManager:nextTick(function()
        if self._narration_card_refresh ~= panel then return end
        self._narration_card_refresh = nil
        if self.ui and self.ui._kobo_panel == panel then panel:refreshNarrationCard() end
    end)
end

function Audiobook:_setLoadingLine(text)
    local ms = self.media_sync
    local bar = ms and ms.playback_bar
    if not (bar and bar.setLoadingText and (text or bar._loading_text)) then return end
    pcall(bar.setLoadingText, bar, text)
    -- The line stood in the clock's place, also on a prepared player.
    if not text and ms.media_engine and ms.media_engine.current_path then
        pcall(ms._refreshPlaybackTimeUi, ms)
    end
end

--- Show the player with its loading line, for a job that starts loading.
function Audiobook:_showLoadingPlayer(job)
    local wait = fernModule("Wait")
    if wait then
        if job.prepare_only and not self._audiobook_start_notice then
            job.preparation = { kind = "prepare" }
            wait.show(job.preparation, "waiting")
        end
        -- Leave the page and its player in place until audio is ready.
        job.shown_bar = false
        return
    end
    local ms = self.media_sync
    pcall(function()
        ms.overlay_mode = true
        ms:showPlaybackBar()
        -- Nothing plays yet: show ▶ (a tap says it is still loading).
        if ms.playback_bar then ms.playback_bar:setPlaying(false) end
    end)
    self:_setLoadingLine(_("Loading audiobook…"))
    -- Preparing the idle player can overlap Play from Home. Only the
    -- playback request owns the Cancel dialog while Bluetooth turns on.
    if not job.prepare_only then self:_closeAudiobookStartNotice() end
end

local function endPreparation(job)
    if job.preparation then
        package.loaded.fern_wait.show(job.preparation, "closed")
        job.preparation = nil
    end
end

function Audiobook:_dropLoadingPlayer(job)
    endPreparation(job)
    self:_setLoadingLine(nil)
    if job.shown_bar and self.media_sync
            and not self.media_sync:_shouldKeepOverlayBar() then
        pcall(function() self.media_sync:stop() end)
    end
end

function Audiobook:_sayStillLoading(opts)
    local request = self._audiobook_start_notice
    if request and request.fern then return end
    if opts.on_state_changed then return opts.on_state_changed() end
    UIManager:show(InfoMessage:new{
        text = _("Still loading. Playback starts when ready."),
        timeout = 2,
    })
end

--- Parse overlays in a cancellable child process, then pass the result
--- to the latest playback request for the book.
function Audiobook:_loadOverlayInBackground(doc_path, parser, opts, resume)
    local plugin_dir = PLUGIN_PATH:sub(1, -2)
    local fern = package.loaded.kobo_theme
    if not self.media_sync then return false end
    if not fern and (self._overlay_bg_no_cache == doc_path or parser:hasTimingCache(doc_path, plugin_dir)) then
        return false
    end
    if not pcall(require, "string.buffer") then return false end -- worker result format
    local ok_l, OverlayLoader = pcall(dofile, PLUGIN_PATH .. "overlayloader.lua")
    if not (ok_l and OverlayLoader and OverlayLoader.available()) then
        logger.warn("Audiobook: background load unavailable:", tostring(OverlayLoader))
        return false
    end

    local job = self._overlay_job
    if job and job.loader and job.doc_path == doc_path then
        -- Already loading this book. Play during a quiet arm upgrades it.
        if opts.replace_selection or ((job.prepare_only or job.retargeting) and not opts.prepare_only) then
            endPreparation(job)
            job.prepare_only = false
            job.resume = resume
            job.on_state_changed = opts.on_state_changed
            if job.retargeting then self._audiobook_start_notice.replace_wait = nil end
            job.retargeting = nil
            self:_refreshNarrationCard()
            if job.deliver then
                job.deliver()
                return true
            end
        end
        if not opts.prepare_only then self:_sayStillLoading(opts) end
        return true
    end
    -- Preparing the player must leave a pending Play in Choose a device.
    if job or not opts.prepare_only then self:_cancelOverlayLoad("another load started") end

    -- Start from a clean directory: a cancelled or crashed parse may have
    -- left a truncated audio file, which the extractor would otherwise
    -- reuse because it only checks that the path exists.
    self:_removeOverlayCacheFor(doc_path)

    local ms = self.media_sync
    job = {
        doc_path = doc_path,
        document = self.ui and self.ui.document,
        parser = parser,
        epub_fp = parser._epubFingerprint and parser:_epubFingerprint(doc_path),
        prepare_only = opts.prepare_only and true or false,
        resume = resume,
        on_state_changed = opts.on_state_changed,
        shown_bar = not (ms.playback_bar and ms.playback_bar:isVisible()),
    }
    self:_showLoadingPlayer(job)

    local function onComplete(done)
        return function(result, err)
            if self._overlay_job ~= job then return end
            if job.retargeting then
                job.deliver = function() done(result, err) end
            else
                done(result, err)
            end
        end
    end
    job.loader = OverlayLoader.start(parser, doc_path, plugin_dir,
        function(cur, total)
            if self._overlay_job ~= job then return end
            if package.loaded.fern_wait then
                local request = self:narrationWait()
                if request and request.panel then
                    request.current, request.total = cur, total
                    self:_refreshNarrationCard()
                end
                return
            end
            -- Short, so it fits the clock line on any bar; the title line
            -- above already names the book.
            self:_setLoadingLine(T(_("Loading %1 / %2"), cur, total))
        end,
        onComplete(function(result, err)
            self._overlay_job = nil
            endPreparation(job)
            self:_payPageRefresh()
            self:_refreshNarrationCard()
            if self:_openDocPath() ~= doc_path or job.document ~= (self.ui and self.ui.document)
                    or self._bt_closed or self._bt_suspended then
                if not job.prepare_only then self:_closeAudiobookStartNotice() end
                self:_setLoadingLine(nil)
                return
            end
            if not result then
                local why = tostring(err or "no timing data")
                logger.warn("Audiobook: no media overlays:", why)
                dlog("overlay load failed:", why, "book=", doc_path:match("([^/]+)$") or "?")
                self:_noteOverlayDiag({
                    ok = false, stage = "loadFromEpub", error = why,
                    book = doc_path:match("([^/]+)$"),
                })
                -- Legacy installs may retry in-process. On Fern a retry
                -- still uses the worker so the reader can cancel it.
                if not fern then self._overlay_bg_no_cache = doc_path end
                self:_removeOverlayCacheFor(doc_path)
                self:_dropLoadingPlayer(job)
                if job.on_state_changed then job.on_state_changed() end
                if not job.prepare_only and self:_startFailed("load") then return end
                UIManager:show(InfoMessage:new{
                    text = _("This book has no built-in audiobook."),
                    timeout = 4,
                })
                return
            end
            if result.epub_fp and not parser.sameFingerprint(
                    result.epub_fp, parser:_epubFingerprint(doc_path)) then
                self:_dropLoadingPlayer(job)
                self:_showOverlayLoadUnavailable(job.on_state_changed, job.prepare_only)
                return
            end
            parser._epub_path = doc_path
            parser._cache_dir = result.cache_dir
            parser._chapter_titles = result.chapter_titles
            parser._spine_hrefs = result.spine_hrefs or {}
            parser._spine_paths = result.spine_paths
            parser._part_sizes = result.part_sizes
            result.parser = parser
            local request = not job.prepare_only and self._audiobook_start_notice
            local function resume() return job.resume(job.prepare_only, result) end
            local ok_r, r_err
            if request and request.afterWait then
                ok_r, r_err = pcall(request.afterWait, resume)
            else
                ok_r, r_err = pcall(resume)
            end
            if not self._overlay_job then self:_setLoadingLine(nil) end
            if not ok_r then
                logger.warn("Audiobook: start after background load failed:", r_err)
                if not job.prepare_only then self:_startFailed("start") end
                self:_dropLoadingPlayer(job)
                if job.on_state_changed then job.on_state_changed() end
            end
            if request and not request.afterWait and not self._overlay_job then self:_closeAudiobookStartNotice() end
        end))
    if not job.loader then
        self:_dropLoadingPlayer(job)
        return false
    end
    self._overlay_job = job
    self:_refreshNarrationCard()
    if job.on_state_changed then job.on_state_changed() end
    return true
end

-- Both narration entry points open only a validated timing cache on the
-- UI thread on Fern. A missing or unusable cache needs the cancellable worker.
function Audiobook:_loadOverlayTiming(doc_path, parser, opts, resume)
    local plugin_dir = PLUGIN_PATH:sub(1, -2)
    local fern = package.loaded.kobo_theme
    local job = self._overlay_job
    -- A worker can publish the cache before its completion callback runs.
    -- Let a second Play upgrade that job instead of starting playback twice.
    if fern and not (job and job.doc_path == doc_path) then
        local cached = parser:loadFromEpub(doc_path, plugin_dir, nil, true)
        if cached then return cached end
    end
    if self:_loadOverlayInBackground(doc_path, parser, opts, resume) then return end
    if fern then
        self:_showOverlayLoadUnavailable(opts.on_state_changed, opts.prepare_only)
        return
    end

    local loading_msg
    if not parser:hasTimingCache(doc_path, plugin_dir) then
        local wait = fernModule("Wait")
        if not opts.prepare_only and not wait then self:_closeAudiobookStartNotice() end
        if wait then
            loading_msg = { kind = "percentage", document = self.ui and self.ui.document, player = function() return livePlayer(self) end }
            wait.show(loading_msg, "waiting")
        else
            loading_msg = InfoMessage:new{
                text = _("Loading the built-in audiobook…"),
                timeout = 3600,
            }
            UIManager:show(loading_msg)
        end
        UIManager:forceRePaint()
    end
    local ok, timing, err = pcall(parser.loadFromEpub, parser, doc_path, plugin_dir,
        loading_msg and self:_smilProgressUi(loading_msg) or nil)
    if loading_msg then
        if loading_msg.kind == "percentage" then package.loaded.fern_wait.show(loading_msg, "closed")
        else UIManager:close(loading_msg) end
        UIManager:forceRePaint()
    end
    if loading_msg and loading_msg.kind == "percentage" and (not ok or not timing) then
        -- Automatic preparation has no Play token. Retry the preparation
        -- only, without borrowing a concurrent Play or starting audio.
        local request = not opts.prepare_only and self._audiobook_start_notice
        if not request then
            request = { fern = package.loaded.fern_wait, document = loading_msg.document,
                restart = function()
                    local function retry()
                        local loaded = self:_loadOverlayTiming(doc_path, parser, opts, resume)
                        if loaded then resume(opts.prepare_only, {parser=parser, timing=loaded}) end
                    end
                    if opts.prepare_only then retry() else self:_startReaderAudiobook(retry, true) end
                end }
        end
        local cause = ok and err or not ok and timing
        local detail = cause and tostring(cause):gsub("KOReader", "Fern")
        self:_startFailed("load", detail, request)
        return
    end
    if not ok then error(timing, 0) end
    return timing, err or (not timing and "no timing data")
end

--- Stop a background overlay load (✕, stop, book closed).
function Audiobook:_cancelOverlayLoad(reason)
    if reason == "canceled" or reason == "document closed" then cancelPausedMark(self) end
    self._audiobook_pending_start = nil
    self:_stopPartCopy()
    local job = self._overlay_job
    if not job then
        if reason == "stopped" and self._audiobook_start_notice and self._audiobook_start_notice.fern then
            self:_closeAudiobookStartNotice()
        end
        return
    end
    self._overlay_job = nil
    endPreparation(job)
    if not job.prepare_only and reason ~= "another load started" and reason ~= "a newer request" then
        self:_closeAudiobookStartNotice()
    end
    self:_payPageRefresh()
    self:_refreshNarrationCard()
    if job.loader then pcall(job.loader.cancel, job.loader) end
    -- Drop the partial extraction now that the child is killed; the next
    -- play starts from a clean directory either way. A wait for one audio
    -- part leaves nothing partial: the timing and the whole parts stay.
    if not job.part then self:_removeOverlayCacheFor(job.doc_path) end
    self:_setLoadingLine(nil)
    if job.on_state_changed then job.on_state_changed() end
end

-- ---------------------------------------------------------------------------
-- Audio parts copied when narration needs them
-- ---------------------------------------------------------------------------
-- A read-along book's audio is many files. Narration starts once its own part
-- is out of the EPUB; the others are copied while it plays or is paused, the
-- next one first. One child process at a time, never one while a book opens.
local LARGE_PART = 30 * 1024 * 1024 -- bytes: from about here a copy takes a second

--- Copy parts in a child process, instead of the copy that runs now.
function Audiobook:_startPartCopy(parser, paths, behind, on_done)
    self:_stopPartCopy()
    local ok, OverlayLoader = pcall(dofile, PLUGIN_PATH .. "overlayloader.lua")
    if not (ok and OverlayLoader) then return false end
    local copy
    copy = OverlayLoader.copy(parser, paths, behind, function()
        if not copy or self._part_copy ~= copy then return end
        self._part_copy = nil
        if on_done then on_done() end
    end)
    self._part_copy = copy
    return copy ~= nil
end

function Audiobook:_stopPartCopy()
    local copy = self._part_copy
    self._part_copy = nil
    if copy then copy:cancel() end
end

function Audiobook:_playlistIndex(path)
    for i, file in ipairs(self.media_sync.playlist_files or {}) do
        if file.path == path then return i end
    end
end

--- Copy the parts still missing, in listening order from the one after the
--- part that is loaded. A copy that is already at the next one goes on.
function Audiobook:_copyPartsBehind()
    local ms, parser = self.media_sync, self._smil_parser
    local current = ms and ms.overlay_mode and ms.media_engine and ms.media_engine.current_path
    if not (parser and current and self._smil_by_file and self._smil_by_file[current]) then return end
    local files, at = ms.playlist_files or {}, self:_playlistIndex(current)
    local missing = {}
    for i = 1, at and #files - 1 or 0 do
        local path = files[(at + i - 1) % #files + 1].path
        if not parser:partReady(path) then missing[#missing + 1] = path end
    end
    if not missing[1] then return end
    for _i, path in ipairs(self._part_copy and self._part_copy.paths or {}) do
        if not parser:partReady(path) then
            if path == missing[1] then return end
            break
        end
    end
    self:_startPartCopy(parser, missing, true)
end

--- Before narration goes to a part: true once it is out of the EPUB.
--- A missing one is taken out here and now, and the caller goes on as if it
--- had always been there. No jump is kept waiting, so none can be lost.
--- Only a book's first start passes `again`: it waits behind the loading line
--- with Cancel, and `again` starts it. Another sentence can keep the same copy.
function Audiobook:_takePart(path, on_state_changed, again)
    local parser = self._smil_parser
    local job = self._overlay_job
    if job and job.part then
        if job.retargeting and again and job.part == path and job.parser == parser then
            job.again, job.on_state_changed = again, on_state_changed
            self._audiobook_start_notice.replace_wait = nil
            job.retargeting = nil
            if job.deliver then job.deliver() end
            return false
        end
        self:_cancelOverlayLoad("a newer request")
    end
    if parser:partReady(path) then
        self:_setLoadingLine(nil)
        return true
    end
    if again then
        self:_waitForFirstPart(path, on_state_changed, again)
        return false
    end
    local behind = self._part_copy
    self:_stopPartCopy()
    -- Fern stands still meanwhile. For a large part, say so first: with the
    -- loading line, unless a start's notice on the display says it already.
    if not fernModule("Wait") and ((parser._part_sizes or {})[path] or 0) > LARGE_PART then
        local notice = self._audiobook_start_notice
        if not notice or notice.quiet then self:_setLoadingLine(_("Loading audiobook…")) end
        UIManager:forceRePaint()
    end
    local taken = parser:copyPart(path)
    self:_setLoadingLine(nil)
    -- The copy behind the narration goes on from where the jump leads, but
    -- not when sleep began before the next tick.
    if behind then
        UIManager:nextTick(function()
            if not self._bt_suspended and self:_readerSessionActive(self.ui and self.ui.document) then
                self:_copyPartsBehind()
            end
        end)
    end
    if not taken then self:_showOverlayLoadUnavailable(on_state_changed) end
    return taken
end

function Audiobook:_waitForFirstPart(path, on_state_changed, again)
    local notice = self._audiobook_start_notice
    if notice and notice.replace_wait then notice.replace_wait() end
    local parser = self._smil_parser
    local job = { doc_path = self._smil_doc_path, document = self.ui and self.ui.document,
        part = path, parser = parser, again = again, on_state_changed = on_state_changed, shown_bar = true }
    self._overlay_job = job
    local function copied()
        if self._overlay_job ~= job then return end
        if job.retargeting then
            job.deliver = copied
            return
        end
        if self._bt_closed or self._bt_suspended or (self.ui and self.ui.document) ~= job.document then
            return self:_cancelOverlayLoad("book changed")
        end
        self._overlay_job = nil
        self:_payPageRefresh()
        self:_refreshNarrationCard()
        local ok, err = parser:partReady(path), "it could not be copied"
        local request = self._audiobook_start_notice
        if ok and self:_startExpired() then return end
        if ok and request and request.afterWait then
            ok, err = pcall(request.afterWait, job.again)
            if ok then return end
        elseif ok then
            ok, err = pcall(job.again)
        end
        if ok then
            if not self._overlay_job then
                self:_setLoadingLine(nil)
                self:_closeAudiobookStartNotice()
            end
            return
        end
        logger.warn("Audiobook: no start with the audio part:", err)
        self:_dropLoadingPlayer(job)
        self:_showOverlayLoadUnavailable(job.on_state_changed)
    end
    if not self:_startPartCopy(parser, { path }, false, copied) then
        parser:copyPart(path) -- no child process here
        return copied()
    end
    local bar = self.media_sync.playback_bar
    if not (bar and bar._loading_text) then self:_showLoadingPlayer(job) end
    self:_refreshNarrationCard()
    if on_state_changed then on_state_changed() end
end

--- Same EPUB by "size:mtime", allowing the 2 s mtime slack of the Kobo's
--- FAT storage (see EpubMediaOverlay.sameFingerprint).
local function sameEpubFp(a, b)
    if a == b then return true end
    local sa, ta = tostring(a):match("^(%d+):(%d+)$")
    local sb, tb = tostring(b):match("^(%d+):(%d+)$")
    return sa ~= nil and sa == sb and math.abs(tonumber(ta) - tonumber(tb)) <= 2
end

--- @param opts table|nil  { prepare_only = true } arms the overlay (bar, SMIL,
--- Reading position) without starting audio; Play continues from the mark.
--- `start_xp`: where the reader was at the request, which holds while they are
--- there and else gives way to their page; false: it holds anywhere.
function Audiobook:_startSmilPlayback(doc_path, start_entry, allow_resume, opts, overlay)
    opts = opts or {}
    allow_resume = (allow_resume == true)
    -- Play once more while the first start waits for its audio part.
    if allow_resume and not opts.prepare_only and self._overlay_job and self._overlay_job.part then
        return self:_sayStillLoading(opts)
    end

    -- After a wait: the same request again, with the sentence already chosen.
    local start_xp = opts.start_xp
    if start_xp == nil then start_xp = self:_readerXPointer() end
    local asked_entry, asked_resume = start_entry, allow_resume
    local function again(prepare_only, loaded, entry)
        self:_startSmilPlayback(doc_path, entry or asked_entry, not entry and asked_resume, {
            prepare_only = prepare_only, on_state_changed = opts.on_state_changed, start_xp = start_xp }, loaded)
    end
    -- The reader turned pages meanwhile: start at the page they are on now.
    local moved = start_xp and self:_readerMoved(start_xp)
    if moved then start_entry, allow_resume = nil, false end

    -- Reuse a just-loaded cache (e.g. "Play aligned from here") so we don't
    -- re-parse the whole EPUB and invalidate start_entry.audio_path keys.
    -- Drop the in-memory cache when the EPUB was replaced in-place (Storyteller
    -- re-export keeps the same path but changes size/mtime).
    local function epub_fp(path)
        local ok, lfs = pcall(require, "libs/libkoreader-lfs")
        if ok and lfs and lfs.attributes then
            local attr = lfs.attributes(path)
            if attr and attr.size and attr.modification then
                return string.format("%d:%d", attr.size, attr.modification)
            end
        end
        return nil
    end
    local cur_fp = epub_fp(doc_path)
    if self._smil_doc_path == doc_path and cur_fp and self._smil_epub_fp
        and not sameEpubFp(self._smil_epub_fp, cur_fp) then
        logger.warn("Audiobook: EPUB replaced on disk — clearing SMIL memory cache")
        self._smil_parser = nil
        self._smil_timing_data = nil
        self._smil_by_file = nil
        self._smil_page_index = nil
    end

    local parser = self._smil_parser
    local timing_data = self._smil_timing_data
    if overlay then
        parser, timing_data = overlay.parser, overlay.timing
    elseif not (parser and timing_data and self._smil_doc_path == doc_path) then
        local ok, EpubMediaOverlay = pcall(dofile, PLUGIN_PATH .. "epubmediaoverlay.lua")
        if not ok or not EpubMediaOverlay then
            local why = tostring(EpubMediaOverlay)
            logger.warn("Audiobook: EpubMediaOverlay module failed:", why)
            dlog("overlay parser module failed:", why)
            self:_noteOverlayDiag({
                ok = false,
                stage = "parser_module",
                error = why,
                book = doc_path and doc_path:match("([^/]+)$") or nil,
            })
            if self:_startFailed("load") then return end
            UIManager:show(InfoMessage:new{
                text = _("Could not load the built-in audiobook."),
                timeout = 3,
            })
            return
        end

        parser = EpubMediaOverlay:new()
        local err
        timing_data, err = self:_loadOverlayTiming(doc_path, parser, opts, again)
        if not timing_data and not err then return end
        if not timing_data then
            local why = tostring(err or "no timing data")
            logger.warn("Audiobook: no media overlays:", why)
            dlog("overlay load failed:", why, "book=", doc_path and doc_path:match("([^/]+)$") or "?")
            self:_noteOverlayDiag({
                ok = false,
                stage = "loadFromEpub",
                error = why,
                book = doc_path and doc_path:match("([^/]+)$") or nil,
            })
            if unavailable(false) then return end
            UIManager:show(InfoMessage:new{
                text = _("This book has no built-in audiobook."),
                timeout = 4,
            })
            return
        end
    end

    -- Group timing entries by audio file
    -- Clip times restart at zero for every audio file, so each file plays
    -- with its own timing slice; the playlist mechanism chains the files
    -- and _playAudioFile installs the matching slice on every switch.
    local files, by_file = {}, {}
    for _, entry in ipairs(timing_data) do
        local p = entry.audio_path
        if p then
            if not by_file[p] then
                by_file[p] = { timing = {}, chapters = {} }
                table.insert(files, p)
            end
            table.insert(by_file[p].timing, entry)
        end
    end

    if #files == 0 then
        logger.warn("Audiobook: overlay timing has no audio_path entries")
        dlog("overlay has timing entries but no audio files, n=", #timing_data)
        self:_noteOverlayDiag({
            ok = false,
            stage = "extract_audio",
            error = "no audio_path on timing entries",
            timing_entries = #timing_data,
            book = doc_path and doc_path:match("([^/]+)$") or nil,
        })
        local wait = fernModule("Wait")
        if wait then
            wait.show({ kind="start", document=self.ui and self.ui.document, player=function() return livePlayer(self) end,
                failure=_("Could not find the built-in audiobook audio."), help=_("Download the book again.") }, "failed")
            return
        end
        UIManager:show(InfoMessage:new{
            text = _("Could not find the built-in audiobook audio."),
            timeout = 3,
        })
        return
    end

    -- Chapters: a boundary wherever the source content document changes,
    -- titled from the NCX when available.
    for _, p in ipairs(files) do
        local slot = by_file[p]
        local last_doc = nil
        for _, e in ipairs(slot.timing) do
            if e.text_doc and e.text_doc ~= last_doc then
                last_doc = e.text_doc
                local base = e.text_doc:match("([^/]+)$") or e.text_doc
                table.insert(slot.chapters, {
                    title = self:_smilChapterTitle(parser, e.text_doc) or base,
                    start_time = e.start_time,
                    fragment_id = e.fragment_id,
                    text_doc = e.text_doc,
                })
            end
        end
    end

    local playlist = {}
    for _, p in ipairs(files) do
        local slot = by_file[p]
        local nm = (slot.chapters[1] and slot.chapters[1].title)
            or p:match("([^/]+)$") or p
        table.insert(playlist, { name = nm, path = p })
    end
    -- Cache parser/timing for page-follow and selection restarts, before any
    -- wait: a double tap or a chapter chosen then needs them.
    -- If we are switching to a different EPUB, drop the resolved-xpointer
    -- cache we built for the previous book.
    if self._smil_doc_path and self._smil_doc_path ~= doc_path and self.media_sync then
        self.media_sync._xpointer_cache = {}
    end
    self._smil_parser = parser
    self._smil_timing_data = timing_data
    self._smil_by_file, self._smil_playlist = by_file, playlist
    self._smil_page_index = nil
    self._smil_doc_path = doc_path
    self._smil_epub_fp = cur_fp or epub_fp(doc_path)

    -- Flat chapter list for the Chapters menu / scrubber.  One row per
    -- (audio_file × content-doc boundary).  The UI dedupes by text_doc so a
    -- chapter that spans many ~4 min MP4 parts appears once with its full duration.
    self._smil_overlay_chapters = {}
    for _, p in ipairs(files) do
        for _, ch in ipairs(by_file[p].chapters) do
            table.insert(self._smil_overlay_chapters, {
                title = ch.title,
                start_time = ch.start_time,
                audio_path = p,
                fragment_id = ch.fragment_id,
                text_doc = ch.text_doc,
            })
        end
    end

    local unique_n = 0
    do
        local seen = {}
        for _, ch in ipairs(self._smil_overlay_chapters) do
            local key = ch.text_doc or ch.title
            if key and not seen[key] then
                seen[key] = true
                unique_n = unique_n + 1
            end
        end
    end

    dlog("overlay ready:", #timing_data, "timing entries,",
        unique_n, "chapters,", #files, "audio parts",
        "book=", doc_path and doc_path:match("([^/]+)$") or "?")
    self:_noteOverlayDiag({
        ok = true,
        stage = "ready",
        error = nil,
        book = doc_path and doc_path:match("([^/]+)$") or nil,
        timing_entries = #timing_data,
        chapters = unique_n,
        audio_parts = #files,
    })

    -- Common startup logic used both for direct starts and after the resume prompt.
    local function do_start(chosen_entry)
        -- Start from the reader's current position, unless a specific entry was
        -- requested (e.g., "Play aligned audiobook from here").
        local start_file, start_time
        if not (chosen_entry and chosen_entry.audio_path) and not opts.prepare_only then
            -- The first sentence on the page the reader is looking at now,
            -- rather than the start of its chapter.
            local ok_pg, page_entry = pcall(self._entryOnCurrentPage, self, parser, timing_data)
            if ok_pg and page_entry then
                chosen_entry = page_entry
            elseif not ok_pg then
                logger.warn("Audiobook: current-page entry lookup failed:", page_entry)
            end
        end
        if chosen_entry and chosen_entry.audio_path then
            start_file = chosen_entry.audio_path
            start_time = chosen_entry.start_time
        else
            -- Map the current crengine DocFragment index through the spine to a
            -- content document, then to that document's first timing entry
            -- (scanning forward past front matter that has no narration).
            local cur_xp = self.ui and self.ui.document
                and self.ui.document:getXPointer()
            local frag_idx = cur_xp and tonumber(cur_xp:match("DocFragment%[(%d+)%]"))
            local spine = parser._spine_hrefs or {}
            if frag_idx and spine[frag_idx] then
                for si = frag_idx, #spine do
                    for _, e in ipairs(timing_data) do
                        if e.audio_path and self:_isSpineDoc(parser, si, e.text_doc) then
                            start_file, start_time = e.audio_path, e.start_time
                            break
                        end
                    end
                    if start_file then break end
                end
            end
            logger.warn("Audiobook: SMIL start-position cur_xp=", tostring(cur_xp),
                "frag_idx=", frag_idx, "#spine=", #spine,
                "start_file=", start_file and start_file:match("([^/]+)$") or "nil",
                "start_time=", start_time)
        end
        local first = start_file or files[1]
        -- Guard against a saved resume audio_path that no longer matches the
        -- parsed timing data (e.g., path normalization differences).
        if first and not by_file[first] then
            first = files[1]
        end
        if not opts.prepare_only then
            -- Play, or a start before there is a player, may wait for its part.
            local engine = self.media_sync.media_engine
            local waits = asked_resume or not (engine and by_file[engine.current_path or false])
            if not self:_takePart(first, opts.on_state_changed, waits and function()
                again(nil, nil, not moved and chosen_entry or nil)
            end) then return end
            if self:_startExpired() then return end
            -- The start happens now: until here the page and Return to
            -- narration are the reader's.
            self._readaloud_browsing_away = false
            pcall(function() self:_hideReturnToReadAloudButton() end)
        end
        if not opts.prepare_only then
            pcall(function() self:_ensureBtMediaControl() end)
        end

        -- If a specific start entry was requested, resume playback directly at
        -- that time instead of starting at 0:00 and seeking after a delay.
        local start_position = nil
        if start_time then
            start_position = start_time
        end
        -- Suppress page-crawl auto-follow until we have jumped to the target
        -- sentence.  Without this, a late seek / failed #id scroll triggers
        -- GotoViewRel(1) on every sentence and freezes the Kindle touch UI.
        if Time then
            self._suppress_media_sync_auto_page_follow = Time.now() + Time.s(4.0)
        end

        local mark
        if not opts.prepare_only and chosen_entry and chosen_entry.audio_path then
            mark = {doc=doc_path, chapter=self:_smilChapterTitle(parser, chosen_entry.text_doc)}
        end
        local started = startWithMark(self, mark, function()
            return self.media_sync:start(first, by_file[first].timing,
                by_file[first].chapters, nil, playlist, first, start_position, opts)
        end)
        if not opts.prepare_only and started == false then self:_startFailed("start") end
        if opts.on_state_changed then opts.on_state_changed() end
        if started and start_position then
            logger.warn("Audiobook: SMIL", opts.prepare_only and "prepared" or "playback started",
                "at", start_position)
        end
        -- Jump the book view straight to the chosen SMIL entry (by fragment),
        -- not a page-by-page crawl and not a fragile start_time lookup.
        if started and self.media_sync.overlay_mode then
            logger.warn("Audiobook: navigating view to entry",
                chosen_entry and chosen_entry.fragment_id, "t=", start_position)
            local ok_nav, nav_err = pcall(function()
                if chosen_entry and chosen_entry.fragment_id then
                    self.media_sync:navigateToSentenceEntry(chosen_entry)
                else
                    self.media_sync:navigateToSentenceAtTime(start_position or 0)
                end
            end)
            if not ok_nav then
                logger.warn("Audiobook: navigate to entry error:", nav_err)
            end
            if opts.prepare_only then
                pcall(function() self.media_sync:_refreshPlaybackTimeUi() end)
            end
            -- Extra seek after start: some Kindle backends ignore #t= on the
            -- first play(); seekToTime restarts at the correct clip time.
            -- Skip when MediaEngine already started at start_position — a
            -- redundant seek-by-restart kills A2DP (AirPods: brief sound then silence).
            -- Skip entirely when we only armed the overlay (no audio yet).
            if not opts.prepare_only
                and Device.isKindle and Device:isKindle()
                and start_position and start_position > 0 and self.media_sync.seekToTime then
                local sync = self.media_sync
                local eng = sync.media_engine
                local generation = eng and eng.play_generation
                UIManager:scheduleIn(0.8, function()
                    pcall(function()
                        if self.media_sync ~= sync or not eng or sync.media_engine ~= eng
                                or eng.play_generation ~= generation then return end
                        if not eng.is_playing or eng.is_paused then return end
                        local pos = eng:getPosition() or 0
                        local started_at = eng._seek_offset or 0
                        if math.abs(pos - start_position) < 1.0
                            or math.abs(started_at - start_position) < 0.25 then
                            logger.warn("Audiobook: skip post-start seek (already near",
                                start_position, "pos=", pos, "seek_offset=", started_at, ")")
                            return
                        end
                        self.media_sync:seekToTime(start_position)
                    end)
                end)
            end
            if Time then
                self._suppress_media_sync_auto_page_follow = Time.now() + Time.s(2.0)
            end
            self:_hideReturnToReadAloudButton()
        end
    end

    if opts.prepare_only then
        -- Arming the pinned bar on book open: resume the saved mark silently
        -- (no prompt, no audio); Play continues from there.
        if allow_resume and not (start_entry and start_entry.audio_path) then
            local saved_pos = self:_getSavedAlignedPosition(doc_path)
            if saved_pos and saved_pos > 10 then
                start_entry = self:_resumeEntryFromSave(doc_path, timing_data, by_file)
            end
        end
        -- A first start that waits keeps the player it has.
        if self._overlay_job or not (start_entry and start_entry.audio_path) then
            pcall(function() self.media_sync:pinOverlayChrome() end)
            return
        end
        do_start(start_entry)
        return
    end

    -- An explicit Play resumes from the last saved position.
    if allow_resume then
        self:_promptResumeAlignedPlayback(doc_path, timing_data, start_entry, function(chosen_entry)
            do_start(chosen_entry)
        end, by_file)
    else
        do_start(start_entry)
    end
end

function Audiobook:_findMatchingAudiobook(doc_path, preferred)
    if not doc_path then return nil end
    local folder = doc_path:match("^(.*)/[^/]+$") or "."
    local basename = doc_path:match("([^/]+)%.[^./]+$") or ""
    if basename == "" then return nil end

    local audio_exts = { "m4b", "mp3", "m4a", "ogg", "opus", "flac", "wav" }
    local first
    for _, ext in ipairs(audio_exts) do
        local candidate = folder .. "/" .. basename .. "." .. ext
        if not first or candidate == preferred then
            local f = io.open(candidate, "r")
            if f then
                f:close()
                if candidate == preferred then return candidate end
                first = candidate
            end
        end
    end
    return first
end

function Audiobook:openAudioFile()
    if not self._init_ok or not self.media_sync then
        self:_showInitError()
        return
    end
    if not self:_audioOutputReady() then return end
    local home_dir = require("datastorage").getDataDir() or "/mnt"
    self:_choosePath{
        title = _("Select audio file"),
        fern_kind = "audio",
        path = home_dir,
        select_file = true,
        onConfirm = function(file_path)
            self:_playAudioFile(file_path)
        end,
    }
end

--- Show audio files in a folder as a playable playlist.
--- Pick an audio file via PathChooser, then immediately play it
-- along with all other audio files in the same folder as a playlist.
function Audiobook:openMusicPlaylist()
    if not self._init_ok or not self.media_sync then
        self:_showInitError()
        return
    end
    if not self:_audioOutputReady() then return end
    local home_dir = require("datastorage").getDataDir() or "/mnt"
    self:_choosePath{
        title = _("Select audio file"),
        fern_kind = "audio",
        path = home_dir,
        select_file = true,
        onConfirm = function(file_path)
            local folder = file_path:match("^(.*)/[^/]+$")
            if not folder then return end
            self:setSetting("playlist_last_folder", folder)

            local lfs = require("libs/libkoreader-lfs")
            local files = {}
            for entry in lfs.dir(folder) do
                if entry ~= "." and entry ~= ".." then
                    local full = folder .. "/" .. entry
                    local attr = lfs.attributes(full)
                    if attr and attr.mode == "file" and audioFile(entry) then
                        table.insert(files, { name = entry, path = full })
                    end
                end
            end

            table.sort(files, function(a, b) return a.name:lower() < b.name:lower() end)

            if #files == 0 then
                UIManager:show(InfoMessage:new{
                    text = T(_("No audio files found in\n%1"), folder),
                    timeout = 3,
                })
                return
            end

            self:_playAudioFile(file_path, files)
        end,
    }
end

--- @param opts table|nil  { paused_at = seconds } installs an overlay part paused there;
---   { start_at = seconds } starts it playing there
function Audiobook:_playAudioFile(file_path, playlist_files, start_position_override, opts)
    if not file_path or not self.media_sync then return end

    -- Explicit position (chapter jump onto another part, mapped resume):
    -- skip the saved-position prompt entirely.
    if start_position_override then
        self:_doPlayAudioFile(file_path, playlist_files, start_position_override)
        return
    end

    -- EPUB Media Overlay playlist transition: install this file's timing
    -- slice and chapters directly, skipping the resume prompt so chained
    -- chapter files flow without interruption.
    if self._smil_by_file and self._smil_by_file[file_path] then
        local slot = self._smil_by_file[file_path]
        local ms = self.media_sync
        local pending = self._overlay_job and self._overlay_job.part and self._audiobook_start_notice
        if pending and pending.afterWait then
            -- Replace the old target before extraction can fail. Retrying
            -- must take the requested part again, even if it is still missing.
            pending.restart = function()
                self:_startReaderAudiobook(function()
                    self:_playAudioFile(file_path, playlist_files, nil, opts)
                end, true)
            end
        end
        if not self:_takePart(file_path) then
            -- Narration stays at the part it has. After one that ended, it can't go on.
            ms.current_playlist_idx = self:_playlistIndex(ms.media_engine.current_path) or ms.current_playlist_idx
            if ms._track_advance_pending then ms:stop() end
            return
        end
        -- Before the first start the player has no list, or another one.
        if not self:_playlistIndex(file_path) then playlist_files = self._smil_playlist end
        local paused_at = opts and opts.paused_at
        -- A jump can replace a first part that was still being copied.
        -- The new part then owns the route check, Retry and the wait.
        local function jump()
            if not paused_at and self:_startExpired() then return end
            local started = self.media_sync:start(file_path, slot.timing, slot.chapters, nil,
                playlist_files or self.media_sync.playlist_files, file_path,
                paused_at or (opts and opts.start_at), paused_at and { start_paused = true } or nil)
            if started == false then return false end
            self:_closeAudiobookStartNotice()
            pcall(function() self:_ensureBtMediaControl() end)
            return started
        end
        if pending and pending.afterWait and not paused_at then
            return pending.afterWait(jump)
        end
        if jump() == false then self:_startFailed("start") end
        return
    end

    -- Check for a saved position and offer to resume.
    local saved_pos, saved_time = self:_getSavedPosition(file_path)
    if saved_pos and saved_pos > 30 then
        local ConfirmBox = require("ui/widget/confirmbox")
        local book_title = file_path:match("([^/]+)%.[^./]+$") or file_path:match("([^/]+)$") or _("Unknown book")
        local chapters = {}
        local ok_mp, MetadataParser = pcall(dofile, PLUGIN_PATH .. "m4bparser.lua")
        if ok_mp and MetadataParser then
            local parser = MetadataParser:new{plugin_dir = PLUGIN_PATH}
            local parsed = parser:parse(file_path)
            if parsed then chapters = parsed end
        end
        local chapter_title = self:_findChapterTitle(chapters, saved_pos)
        local lines = {
            T(_("Resume from %1?"), self:_formatAudioTime(saved_pos)),
            "",
            T(_("Book: %1"), book_title),
        }
        if chapter_title then
            table.insert(lines, T(_("Chapter: %1"), chapter_title))
        end
        local details = {book_title, chapter_title}
        if resumeRecording(self, lines[1], details, function()
            self:_doPlayAudioFile(file_path, playlist_files, 0, nil, nil, file_path)
        end, function() self:_doPlayAudioFile(file_path, playlist_files, saved_pos) end) then return end
        table.insert(lines, "")
        table.insert(lines, T(_("Last played: %1"), os.date("%Y-%m-%d %H:%M", saved_time)))
        UIManager:show(ConfirmBox:new{
            text = table.concat(lines, "\n"),
            ok_text = _("Resume"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                self:_doPlayAudioFile(file_path, playlist_files, saved_pos)
            end,
            cancel_callback = function() end,
            other_buttons = {{
                {
                    text = _("From start"),
                    callback = function()
                        self:_doPlayAudioFile(file_path, playlist_files, 0, nil, nil, file_path)
                    end,
                },
            }},
        })
        return
    end

    self:_doPlayAudioFile(file_path, playlist_files, 0)
end

function Audiobook:_doPlayAudioFile(file_path, playlist_files, start_position, abs_item_id, abs_item_metadata, clear_path)
    if not file_path or not self.media_sync then return end
    return self:_startReaderAudiobook(function()
        return startWithMark(self, clear_path and {clear=clear_path}, function()
            return self:_startAudioFile(file_path, playlist_files, start_position, abs_item_id, abs_item_metadata)
        end)
    end, true, nil, true)
end

function Audiobook:_startAudioFile(file_path, playlist_files, start_position, abs_item_id, abs_item_metadata)
    local playable_path = file_path

    -- Probe duration and chapters from the audio file
    local duration = self.media_engine:probeDuration(playable_path)
    local chapters = {}
    local cover_path = nil
    local ok, MetadataParser = pcall(dofile, PLUGIN_PATH .. "m4bparser.lua")
    if ok and MetadataParser then
        logger.warn("Audiobook: parser loaded, creating instance")
        local parser = MetadataParser:new{plugin_dir = PLUGIN_PATH}
        chapters = parser:parse(playable_path)
        cover_path = parser:extractCoverArt(playable_path, PLUGIN_PATH)
        logger.warn("Audiobook: parser returned", chapters and #chapters or "nil", "chapters")
    else
        logger.warn("Audiobook: parser load FAILED:", ok, MetadataParser)
    end

    -- If this is an ABS item, use ABS metadata when local extraction fails
    if abs_item_id and abs_item_metadata then
        if (not chapters or #chapters == 0) and abs_item_metadata.chapters then
            chapters = abs_item_metadata.chapters
            logger.warn("Audiobook: using ABS chapters for", abs_item_id, "(" .. #chapters .. " chapters)")
        end
        if not cover_path and abs_item_metadata.cover_path then
            local cf = io.open(abs_item_metadata.cover_path, "r")
            if cf then
                cf:close()
                cover_path = abs_item_metadata.cover_path
            end
        end
        -- Store ABS tracking on media_sync.  For a multi-file item the
        -- synced duration is the whole book, not the single part being
        -- played.
        self.media_sync._abs_item_id = abs_item_id
        self._abs_playlist_durations = nil
        self.media_sync._playlist_durations = nil
        self.media_sync._chapters_global = false
        local total_duration = duration
        if playlist_files and #playlist_files > 1 then
            local durs = {}
            local cache_item = nil
            pcall(function()
                local ABSCache = dofile(self.path .. "/abscache.lua")
                local cache = ABSCache:new{ plugin_dir = Utils.normalizeDirPath(self.path) }
                cache_item = cache:getItem(abs_item_id)
            end)
            local sum = 0
            local complete = true
            if cache_item and cache_item.audio_durations
                    and #cache_item.audio_durations == #playlist_files then
                for i = 1, #playlist_files do
                    local d = cache_item.audio_durations[i]
                    durs[i] = d
                    if d then sum = sum + d else complete = false end
                end
            else
                complete = false
            end
            -- Book time uses the verified lengths. Leave chapter jumps as before.
            local book = playlist_files.abs_resume
            self._abs_playlist_durations = book and book.durations or durs
            self.media_sync._playlist_durations = durs
            -- ABS metadata chapters are global book times; per-file parser
            -- output would be local.  Flag them as global only when the
            -- fallback above actually attached the ABS table.
            self.media_sync._chapters_global = (chapters == abs_item_metadata.chapters)
            total_duration = book and book.total or (complete and sum > 0 and sum)
                or abs_item_metadata.duration
                or total_duration
        end
        self.media_sync._abs_duration = total_duration or abs_item_metadata.duration or 0
    else
        -- Clear ABS tracking for non-ABS playback
        self.media_sync._abs_item_id = nil
        self.media_sync._abs_duration = nil
        self._abs_playlist_durations = nil
        self.media_sync._playlist_durations = nil
        self.media_sync._chapters_global = false
    end

    -- For standalone audio without text alignment, we create a single
    -- synthetic timing entry covering the whole file.
    -- Use ABS metadata duration when ffprobe fails (common on Kobo).
    local known_duration = duration
    if not known_duration and abs_item_metadata and abs_item_metadata.duration then
        known_duration = abs_item_metadata.duration
    end
    local timing_data = {{
        start_time = 0,
        end_time = known_duration or 3600,
        text = _("Audio playback"),
    }}
    if self:_startExpired() then return end
    local started = self.media_sync:start(playable_path, timing_data, chapters, cover_path, playlist_files, file_path, start_position)
    if not started then return started end
    if self._abs_sync then self._abs_sync:beginPlayback(self.media_sync._abs_item_id) end

    -- Start BT media button listener if enabled
    pcall(function()
        if self:getSetting("bt_media_control", true) and BtMediaControl then
            BtMediaControl.start(self)
        end
    end)
    return started
end

function Audiobook:_formatAudioTime(seconds)
    seconds = math.floor(seconds or 0)
    local mins = math.floor(seconds / 60)
    local secs = seconds % 60
    if mins >= 60 then
        local hours = math.floor(mins / 60)
        mins = mins % 60
        return string.format("%d:%02d:%02d", hours, mins, secs)
    end
    return string.format("%d:%02d", mins, secs)
end

function Audiobook:_findChapterTitle(chapters, position)
    if not chapters or #chapters == 0 or not position then
        return nil
    end
    local title = nil
    for _, ch in ipairs(chapters) do
        if ch.start_time and position >= ch.start_time then
            title = ch.title or title
        else
            break
        end
    end
    return title
end

-- ---------------------------------------------------------------------------
-- Playback position persistence
-- ---------------------------------------------------------------------------

function Audiobook:_getAudioPositionKey(file_path)
    -- Use a simple hash of the path as the key to avoid special chars
    local hash = 5381
    for i = 1, #file_path do
        hash = ((hash * 32) + hash) + file_path:byte(i)
        hash = hash % 4294967296
    end
    return string.format("pos_%08x", hash)
end

function Audiobook:_getSavedPosition(file_path)
    local positions = self:getSetting("audio_positions", {})
    local key = self:_getAudioPositionKey(file_path)
    local entry = positions[key]
    if entry and entry.path == file_path then
        return entry.position, entry.timestamp
    end
    return nil, nil
end

-- The original per-file record stays authoritative. A manual pull writes
-- file one, so it must supersede a previous part just like From start.
local function rememberAbsPart(self, path, key, positions, playlist)
    local book = playlist and playlist.abs_resume
    local hints = self:getSetting("abs_resume_parts", {})
    local changed = false
    for owner, hint in pairs(hints) do
        if hint.first == path or hint.path == path or not positions[hint.file_key] then
            hints[owner], changed = nil, true
        end
    end
    local part = book and book.parts[path]
    local sample = positions[key]
    if part and book.key and part.start > 0 and sample and sample.position >= 0 and sample.position < part.duration then
        local first = positions[self:_getAudioPositionKey(book.first)]
        hints[book.key] = { first = book.first, path = path, file_key = key, signature = book.signature,
            position = sample.position, timestamp = sample.timestamp,
            first_pos = first and first.position, first_time = first and first.timestamp }
        changed = true
    end
    if changed then self:setSetting("abs_resume_parts", hints, true) end
end

--- @param no_flush boolean|nil  the caller writes the settings file
function Audiobook:_savePosition(file_path, position, no_flush, playlist)
    if not file_path or not position then return end
    local positions = self:getSetting("audio_positions", {})
    local key = self:_getAudioPositionKey(file_path)
    positions[key] = {
        path = file_path,
        position = position,
        timestamp = os.time(),
    }
    -- Prune old entries (keep last 50)
    local count = 0
    for _ in pairs(positions) do count = count + 1 end
    if count > 50 then
        local oldest_key, oldest_time = nil, math.huge
        for k, v in pairs(positions) do
            if v.timestamp and v.timestamp < oldest_time then
                oldest_time = v.timestamp
                oldest_key = k
            end
        end
        if oldest_key then positions[oldest_key] = nil end
    end
    rememberAbsPart(self, file_path, key, positions, playlist)
    self:setSetting("audio_positions", positions, no_flush)
end

function Audiobook:_clearPosition(file_path)
    if not file_path then return end
    local positions = self:getSetting("audio_positions", {})
    local key = self:_getAudioPositionKey(file_path)
    positions[key] = nil
    rememberAbsPart(self, file_path, key, positions)
    self:setSetting("audio_positions", positions)
end

function Audiobook:_getSavedAlignedPosition(doc_path)
    if not doc_path then return nil, nil, nil, nil, nil, nil end
    local positions = self:getSetting("aligned_positions", {})
    local key = self:_getAudioPositionKey(doc_path)
    local entry = positions and positions[key]
    if entry and entry.path == doc_path then
        return entry.position, entry.timestamp, entry.audio_path, entry.chapter_title,
            entry.fragment_id, entry.text_doc, entry.finished
    end
    return nil, nil, nil, nil, nil, nil
end

--- True when the Reading position is the end of a book heard to its end.
function Audiobook:_isFinishedMark(doc_path)
    return (select(7, self:_getSavedAlignedPosition(doc_path))) == true
end

--- A finished book is heard again, from `from`: the start takes the place of
--- its end. Until then no start, Stop or failure does.
function Audiobook:_replaceFinishedMark(from)
    local mark = currentMark(self, self.media_sync)
    if not from then return end
    local finished = self:_isFinishedMark(self._smil_doc_path)
    if mark and mark.doc and mark.doc == self._smil_doc_path then
        self._on_sound = nil
        if not finished then
            return self:_saveAlignedPosition(mark.doc, mark.path, from, mark.chapter)
        end
    end
    if finished then self:_saveCurrentAlignedProgress(from) end
end

--- finished: true when narration ended by itself at the end of the recording.
function Audiobook:_saveAlignedPosition(doc_path, audio_path, position, chapter_title, fragment_id, text_doc, finished)
    if not doc_path or not audio_path then return end
    position = tonumber(position)
    if not position or position < 0 then return end
    local positions = self:getSetting("aligned_positions", {})
    local key = self:_getAudioPositionKey(doc_path)
    positions[key] = {
        path = doc_path,
        audio_path = audio_path,
        position = position,
        chapter_title = chapter_title,
        fragment_id = fragment_id,
        text_doc = text_doc,
        finished = finished or nil,
        timestamp = os.time(),
    }
    -- Prune old entries (keep last 50)
    local count = 0
    for _ in pairs(positions) do count = count + 1 end
    if count > 50 then
        local oldest_key, oldest_time = nil, math.huge
        for k, v in pairs(positions) do
            if v.timestamp and v.timestamp < oldest_time then
                oldest_time = v.timestamp
                oldest_key = k
            end
        end
        if oldest_key then positions[oldest_key] = nil end
    end
    self:setSetting("aligned_positions", positions)
end

--- Snapshot the current overlay sentence so the next open can restore it
--- without a resume dialog.
function Audiobook:_saveCurrentAlignedProgress(pos, finished)
    local ms = self.media_sync
    if not ms or not ms.overlay_mode then return end
    local eng = ms.media_engine
    if not eng then return end
    local path = eng.current_path
    if not path then return end
    if self._decoder_stop then
        if not self._decoder_stop.heard then return self._decoder_stop.at end
        pos = self._decoder_stop.at
    end
    if pos == nil then
        local ok_pos, p = pcall(function() return eng:getPosition() end)
        pos = ok_pos and p or nil
    end
    -- The stream belongs to the book that started it, even during close.
    local doc_path = self._smil_doc_path or (self.ui and self.ui.document
        and (self.ui.document.file_path or self.ui.document.file))
    if not doc_path then return end
    pos = tonumber(pos)
    if not pos then
        -- A missing sample is not permission to overwrite a later checkpoint
        -- with zero or the original start offset.
        local saved, _, audio = self:_getSavedAlignedPosition(doc_path)
        if audio == path then return saved end
        return
    end
    local notice = self._audiobook_start_notice
    if not finished and (currentMark(self, ms) or (notice and notice.progress_intent)
            or self:_isFinishedMark(doc_path))
            and not (eng.heardFrom and eng:heardFrom()) then
        return pos
    end
    local chapter_title
    if ms.getCurrentChapter then
        local ok_ch, ch = pcall(function() return ms:getCurrentChapter() end)
        if ok_ch and ch then chapter_title = ch.title end
    end
    local fragment_id, text_doc
    -- Stop can fall between the audio crossing a boundary and the next highlight.
    local idx = ms._current_sentence_idx
    if idx and idx > 0 and ms._findSentenceAtTime then idx = ms:_findSentenceAtTime(pos) end
    local sent = idx and ms.timing_data and ms.timing_data[idx]
    if sent then
        fragment_id = sent.fragment_id
        text_doc = sent.text_doc
    end
    self:_saveAlignedPosition(doc_path, path, pos, chapter_title, fragment_id, text_doc, finished)
    return pos
end

--- Rebuild a SMIL start entry from the last saved overlay position. nil when
--- there is nothing to go on with, also after a finished book.
function Audiobook:_resumeEntryFromSave(doc_path, timing_data, by_file)
    local saved_pos, _, saved_audio, _, frag, text_doc, finished = self:_getSavedAlignedPosition(doc_path)
    saved_pos = tonumber(saved_pos)
    if finished or not saved_pos or saved_pos < 0 then return nil end
    if not saved_audio and not frag then return nil end

    local function match_file(path)
        if not path then return nil end
        if by_file and by_file[path] then return path end
        if by_file then
            local base = path:match("([^/]+)$")
            for p, _ in pairs(by_file) do
                if p == path or (base and p:match("([^/]+)$") == base) then
                    return p
                end
            end
        end
        return path
    end

    local audio = match_file(saved_audio)

    -- Prefer the exact SMIL fragment (sentence-precision resume), but only
    -- when the saved time is in that line: the line can be saved at another
    -- moment than the time (it was seen 26 lines behind), and the time is
    -- what plays, so the page must follow the time.
    if frag and timing_data then
        for _, e in ipairs(timing_data) do
            if e.fragment_id == frag
                and (not audio or not by_file or not by_file[audio] or e.audio_path == audio)
                and (not text_doc or not e.text_doc or e.text_doc == text_doc)
                and (not e.start_time or not e.end_time
                    or (saved_pos >= e.start_time and saved_pos < e.end_time)) then
                return {
                    audio_path = e.audio_path or audio,
                    start_time = saved_pos,
                    fragment_id = e.fragment_id,
                    text_doc = e.text_doc,
                }
            end
        end
    end

    -- Fall back to file+time: find the clip with the Reading position. In
    -- a gap between clips that is the last one that has started, and before the
    -- first clip that one, as MediaSync:_findSentenceAtTime has it.
    if audio and by_file and by_file[audio] then
        local first, started
        for _, e in ipairs(by_file[audio].timing or {}) do
            local t0 = e.start_time or 0
            local t1 = e.end_time or math.huge
            if saved_pos >= t0 and saved_pos < t1 then
                return {
                    audio_path = audio,
                    start_time = saved_pos,
                    fragment_id = e.fragment_id,
                    text_doc = e.text_doc,
                }
            end
            if t0 <= saved_pos and (not started or t0 >= started.start_time) then started = e end
            if not first or t0 < first.start_time then first = e end
        end
        local near = started or first
        if near then
            return {
                audio_path = audio,
                start_time = saved_pos,
                fragment_id = near.fragment_id,
                text_doc = near.text_doc,
            }
        end
    end

    return {
        audio_path = audio,
        start_time = saved_pos,
        fragment_id = frag,
        text_doc = text_doc,
    }
end

function Audiobook:_promptResumeAlignedPlayback(doc_path, timing_data, default_start_entry, on_start_entry, by_file)
    if not doc_path then
        on_start_entry(default_start_entry)
        return
    end
    local saved_pos = self:_getSavedAlignedPosition(doc_path)
    -- Resume when more than 10 s of progress is saved.
    if not saved_pos or saved_pos <= 10 then
        on_start_entry(default_start_entry)
        return
    end

    local resume = self:_resumeEntryFromSave(doc_path, timing_data, by_file)

    on_start_entry(resume or default_start_entry)
end

-- ---------------------------------------------------------------------------
-- Sleep timer
-- ---------------------------------------------------------------------------

function Audiobook:_startSleepTimer(minutes)
    if not minutes or minutes <= 0 then return end
    self:_cancelSleepTimer()
    self._sleep_timer_minutes = minutes
    self._sleep_timer_end = os.time() + (minutes * 60)
    -- Such a timer outlives the books opened meanwhile (_takeUpSleepTimer).
    self._sleep_timer_from_home = not (self.ui and self.ui.document)
    -- The picker opens at this value next time (R18: choices are kept).
    self:setSetting("sleep_timer_last_minutes", minutes)
    -- No "set" message: the Audio row, the bottom player's Sleep timer control
    -- and the bars show the timer.
    self:_updateSleepTimerBars(minutes * 60, true)
    self:_scheduleSleepTimerCheck()
end

--- Put a stopped timer back with its earlier end time (the Undo after
--- stopping it). `minutes` is what it was started with, which the Sleep
--- timer rows mark, and `from_home` whether that was on Home. The picker's
--- remembered value is left alone. A time that has already passed starts
--- nothing. Returns true when the timer runs.
function Audiobook:_resumeSleepTimer(end_time, minutes, from_home)
    local remaining = (tonumber(end_time) or 0) - os.time()
    if remaining <= 0 then return false end
    self:_cancelSleepTimer()
    self._sleep_timer_end = end_time
    self._sleep_timer_minutes = minutes
    self._sleep_timer_from_home = from_home
    self:_updateSleepTimerBars(remaining, true)
    self:_scheduleSleepTimerCheck()
    return true
end

function Audiobook:_showCustomSleepTimerDialog(touchmenu_instance)
    self:_showSleepTimerDialog(touchmenu_instance)
end

--- Stop a running timer at once and offer the shared Undo, which puts the
--- same end time back (R18 U1). `spec.after` runs after the stop and after
--- the Undo (the Audio tab's row reads "Off", then the time left again);
--- `spec.above` keeps the Undo above a bar at that screen y. Without Fern's
--- Undo the timer just stops: Stop was the reader's own explicit choice.
function Audiobook:_stopSleepTimerWithUndo(spec)
    spec = spec or {}
    local end_time, minutes, from_home = self._sleep_timer_end, self._sleep_timer_minutes, self._sleep_timer_from_home
    if not end_time then return false end
    local remaining = math.max(0, end_time - os.time())
    self:_cancelSleepTimer()
    if spec.after then spec.after() end
    local Undo = package.loaded.kobo_undo
    if Undo and Undo.show then
        local m = math.max(1, math.ceil(remaining / 60))
        local left = m >= 60 and T(_("%1 h %2 min"), math.floor(m / 60), m % 60) or T(_("%1 min"), m)
        Undo.show{
            text = T(_("Timer stopped · %1 left"), left),
            above = spec.above,
            undo = function()
                self:_resumeSleepTimer(end_time, minutes, from_home)
                if spec.after then spec.after() end
            end,
        }
    end
    return true
end

-- R18 U9: the panel row that opened the picker stays under it and redraws
-- in place when the picker closes (or when the Undo puts the timer back),
-- unless the panel has been closed meanwhile.
local function refreshMenu(touchmenu_instance)
    if not (touchmenu_instance and touchmenu_instance.updateItems) then return end
    local top = touchmenu_instance.show_parent or touchmenu_instance
    if UIManager:isWidgetShown(top) or UIManager:isWidgetShown(touchmenu_instance) then
        touchmenu_instance:updateItems()
    end
end

function Audiobook:_showSleepTimerDialog(touchmenu_instance, on_set_callback)
    -- Fern's window. The pickers below stay for when its patches are missing.
    local ok, FernTimer = pcall(function() return dofile(PLUGIN_PATH .. "ferntimer.lua") end)
    if ok and FernTimer.show(self, {
        start = on_set_callback,
        after = function() refreshMenu(touchmenu_instance) end,
    }) then return end
    -- Opens at the last timer set (15 min the first time), on the picker's
    -- 5-minute grid and within its 3 h 55 min.
    local last = tonumber(self:getSetting("sleep_timer_last_minutes", 15)) or 15
    last = math.max(5, math.min(3 * 60 + 55, math.floor(last / 5 + 0.5) * 5))
    -- Prefer DateTimeWidget because it shows hour + minute pickers at once.
    local ok_dt, DateTimeWidget = pcall(require, "ui/widget/datetimewidget")
    if ok_dt and DateTimeWidget then
        -- While a timer runs, the picker can also stop it (the Audio tab's
        -- row opens this picker; Set starts it again at the new length).
        local running = self:getSleepTimerRemaining() > 0
        UIManager:show(DateTimeWidget:new{
            extra_text = running and _("Stop timer") or nil,
            extra_callback = running and function(picker)
                UIManager:close(picker)
                self:_stopSleepTimerWithUndo{ after = function() refreshMenu(touchmenu_instance) end }
            end or nil,
            title_text = _("Sleep timer"),
            hour = math.floor(last / 60),
            min = last % 60,
            hour_min = 0,
            hour_max = 3,
            min_min = 0,
            min_max = 55,
            min_step = 5,
            min_hold_step = 5,
            ok_text = _("Set"),
            cancel_text = _("Cancel"),
            callback = function(time)
                local total = (time.hour or 0) * 60 + (time.min or 0)
                if total > 0 then
                    if on_set_callback then
                        on_set_callback(total)
                    else
                        self:_startSleepTimer(total)
                    end
                else
                    if on_set_callback then
                        on_set_callback(0)
                    elseif running then
                        return self:_stopSleepTimerWithUndo{ after = function() refreshMenu(touchmenu_instance) end }
                    end
                end
                refreshMenu(touchmenu_instance)
            end,
        })
        return
    end

    -- Fallback for older KOReader builds: sequential SpinWidgets.
    local SpinWidget = require("ui/widget/spinwidget")
    UIManager:show(SpinWidget:new{
        title_text = _("Sleep timer: hours"),
        value = math.floor(last / 60),
        value_min = 0,
        value_max = 3,
        value_step = 1,
        value_hold_step = 1,
        ok_text = _("Next"),
        callback = function(hours_spin)
            UIManager:show(SpinWidget:new{
                title_text = _("Sleep timer: minutes"),
                value = last % 60,
                value_min = 0,
                value_max = 55,
                value_step = 5,
                value_hold_step = 5,
                ok_text = _("Set"),
                callback = function(minutes_spin)
                    local total = hours_spin.value * 60 + minutes_spin.value
                    if total > 0 then
                        if on_set_callback then
                            on_set_callback(total)
                        else
                            self:_startSleepTimer(total)
                        end
                    else
                        if on_set_callback then
                            on_set_callback(0)
                        else
                            self:_cancelSleepTimer()
                        end
                    end
                    refreshMenu(touchmenu_instance)
                end,
            })
        end,
    })
end

function Audiobook:_cancelSleepTimer()
    if sleep_timer_holder == self then sleep_timer_holder = nil end
    self._sleep_timer_end = nil
    self._sleep_timer_minutes = nil
    if self._sleep_timer_check then
        UIManager:unschedule(self._sleep_timer_check)
        self._sleep_timer_check = nil
    end
    self:_updateSleepTimerBars(0, false)
end

-- Both playback bars (aligned overlay and TTS read-along) show the timer.
function Audiobook:_updateSleepTimerBars(remaining_seconds, active)
    local bars = {}
    if self.media_sync and self.media_sync.playback_bar then
        table.insert(bars, self.media_sync.playback_bar)
    end
    if self.sync_controller and self.sync_controller.playback_bar then
        table.insert(bars, self.sync_controller.playback_bar)
    end
    for _, bar in ipairs(bars) do
        if bar.updateSleepTimer then
            pcall(function()
                bar:updateSleepTimer(remaining_seconds, active)
            end)
        end
    end
end

--- A Sleep timer whose end passes while the Kobo sleeps is gone at the wake (the
--- maintainer's choice). It used to show its sign, stop narration and put the
--- Kobo to sleep again right after the wake: this is why the sleep and wake path
--- is touched here. Stock's two steps are followed, not the plugin's events: no
--- window gets those while a book waits to open, and at the wake the timer must
--- be gone before any window hears of the wake (Resume). By then stock has set the
--- clock. Not on Android: leaving the app is no sleep (onSuspend), and coming back
--- never takes the second step.
local function followSleep()
    if follows_sleep or Device:isAndroid() then return end
    follows_sleep = true
    local before_suspend, after_resume = Device._beforeSuspend, Device._afterResume
    function Device:_beforeSuspend(...)
        asleep_since = asleep_since or os.time()
        return before_suspend(self, ...)
    end
    function Device:_afterResume(...)
        local since, now = asleep_since, os.time()
        asleep_since = nil
        local function slept(end_time) return since and end_time > since and end_time <= now end
        pcall(function() -- whatever happens here, the Kobo wakes
            if closed_sleep_timer and slept(closed_sleep_timer.end_time) then closed_sleep_timer = nil end
            if sleep_timer_holder and slept(sleep_timer_holder._sleep_timer_end) then sleep_timer_holder:_cancelSleepTimer() end
        end)
        return after_resume(self, ...)
    end
end

function Audiobook:_scheduleSleepTimerCheck()
    if not self._sleep_timer_end then return end
    followSleep()
    local function check()
        if self._sleep_timer_check ~= check or not self._sleep_timer_end then return end
        if asleep_since and self._sleep_timer_end > asleep_since then -- the wake decides
            UIManager:scheduleIn(5, check)
            return
        end
        local remaining = self._sleep_timer_end - os.time()
        if remaining <= 0 then
            self:_cancelSleepTimer()
            self:stopReadAlong()
            -- R18 OW6: an ending timer is a status-bar sign ("Timer ended"),
            -- not a popup over the page; the popup stays without Fern.
            local Sign = package.loaded.kobo_status_sign
            if Sign and Sign.show then
                Sign.show{ kind = "timer" }
            else
                UIManager:show(InfoMessage:new{
                    text = _("Sleep timer: playback paused."),
                    timeout = 3,
                })
            end
            if self:getSetting("sleep_timer_suspend_device", false) then
                -- The full sleep path: the Suspend event, the sleep screen and
                -- the frontlight, as the power button. Device:suspend() is only
                -- the kernel step and skips every Suspend handler.
                pcall(function()
                    UIManager:suspend()
                end)
            end
            return
        end
        -- Update playback bars / overlay if they show the timer
        self:_updateSleepTimerBars(remaining, true)
        UIManager:scheduleIn(5, check)
    end
    self._sleep_timer_check = check
    UIManager:scheduleIn(5, check)
    sleep_timer_holder = self
end

--- The book closes, and its Sleep timer ends here: it used to run on unseen,
--- and at its end put the Kobo to sleep from Home or the next book. What is set
--- aside is plain values, so nothing keeps the closed book in memory, and
--- nothing is scheduled until the next Home or book takes them up.
function Audiobook:_setSleepTimerAside()
    if not self._sleep_timer_end then return end
    closed_sleep_timer = {
        file = self.ui and self.ui.document and self.ui.document.file,
        end_time = self._sleep_timer_end,
        minutes = self._sleep_timer_minutes,
        from_home = self._sleep_timer_from_home,
    }
    self:_cancelSleepTimer()
end

--- A book is ready or Home starts, after a book closed. A timer started on Home
--- goes on in either: the reader did not start it for that book, so the sleep
--- path is touched here to let it end as set. A timer started in the book goes
--- on only when KOReader reloaded that book (after a font change), which is the
--- same reading; ReaderUI marks a reload with `reloading`. The end time stays,
--- and one that passed meanwhile comes at the next check. No player exists yet
--- to be told: each reads the time left when it is created.
function Audiobook:_takeUpSleepTimer()
    local timer = closed_sleep_timer
    closed_sleep_timer = nil
    if not timer then return end
    local reloaded = timer.file and self.ui and self.ui.reloading and self.ui.document
        and self.ui.document.file == timer.file
    if not (timer.from_home or reloaded) then return end
    self._sleep_timer_end = timer.end_time
    self._sleep_timer_minutes = timer.minutes
    self._sleep_timer_from_home = timer.from_home
    self:_scheduleSleepTimerCheck()
end

--- A Sleep timer started on Home goes on in the book that opens, or in the next
--- Home when the book does not open. It used to run on in the closed Home: the
--- book showed Off, narration did not stop at its end, and the Kobo still went to
--- sleep. This is why the sleep path is touched here. The closed Home keeps the
--- timer until this moment, so it also ends on time while the opening waits for a
--- password; then it ends there, and only the one taken up here runs. An end that
--- passed while the book loaded comes at the next check. An opening can also fail
--- once the book is ready and has the timer: stock leaves that book unclosed, and
--- the next Home takes the timer from it. A book that closes has set its own aside.
function Audiobook:_takeUpRunningSleepTimer()
    local holder = sleep_timer_holder
    if not holder then return end -- a reloaded book holds its own by now: it gets the same timer back
    local end_time, minutes, from_home = holder._sleep_timer_end, holder._sleep_timer_minutes, holder._sleep_timer_from_home
    holder:_cancelSleepTimer()
    self._sleep_timer_end, self._sleep_timer_minutes, self._sleep_timer_from_home = end_time, minutes, from_home
    self:_scheduleSleepTimerCheck()
end

function Audiobook:getSleepTimerRemaining()
    if not self._sleep_timer_end then return 0 end
    return math.max(0, self._sleep_timer_end - os.time())
end

--- Copy selection fields before ReaderHighlight:onClose() unlinks the table.
--- Positions are frozen as xpointer strings: the live pos table is unlinked
--- on close, and a stale table reference is unusable in the deferred start.
function Audiobook:_snapshotSelectedText(selected_text)
    if not selected_text then return nil end
    return {
        text = selected_text.text,
        pos0 = self:_xpointerString(selected_text.pos0) or selected_text.pos0,
        pos1 = self:_xpointerString(selected_text.pos1) or selected_text.pos1,
    }
end

function Audiobook:_xpointerString(xp)
    if type(xp) == "string" then return xp end
    if type(xp) == "table" then
        return xp.xpointer or xp.pos0 or xp.xPointer
    end
    return nil
end

function Audiobook:_fragmentFromXPointer(xp)
    xp = self:_xpointerString(xp)
    if type(xp) ~= "string" then return nil end
    -- CRe selections rarely carry a trailing #id; Storyteller spans show up as
    -- [@id='html39-s12'] inside the internal xpointer.
    return xp:match("#([^#]+)$")
        or xp:match("%[@id%s*=%s*['\"]([^'\"]+)['\"]%]")
        or xp:match("%[@id%s*=%s*([^%]]+)%]")
end

function Audiobook:_normalizeSelText(text)
    return Utils.normalizeForMatching(text)
end

--- Element path of the node addressed by a CRe internal xpointer.
-- "/body/DocFragment[2]/body/p[3]/span/text().31" -> "body/p[3]/span".
-- The path identifies the tapped element inside its content document, which
-- stays unique even when several sentences repeat the same words (issue #64).
function Audiobook:_elementPathFromXPointer(xp)
    xp = self:_xpointerString(xp)
    if type(xp) ~= "string" then return nil end
    local path = xp:match("DocFragment%[%d+%]([^#]*)") or xp:match("DocFragment(/[^#]*)")
    if not path then return nil end
    path = path:gsub("^/", ""):gsub("/$", "")
    path = path:gsub("/text%(%).*$", "") -- text().4 or text()[2].4 after inline markup
    return path ~= "" and path or nil
end

function Audiobook:_matchSmilEntryFromSelection(selected_text, timing_data, parser)
    -- Resolve the SMIL timing entry that best matches a user selection.
    -- Prefer fragment id from the CRe xpointer, then scored text matches in
    -- the current DocFragment (never the first hit earlier in the book).
    if not selected_text or not timing_data then return nil end

    -- A selection can be in the next chapter on the same page.
    local cur_xp = self:_xpointerString(selected_text.pos0) or self:_xpointerString(selected_text.pos1)
    if not cur_xp or not cur_xp:find("/DocFragment", 1, true) then
        cur_xp = self.ui and self.ui.document and self.ui.document:getXPointer()
    end
    local frag_idx = cur_xp and tonumber(cur_xp:match("DocFragment%[(%d+)%]"))
    if cur_xp and not frag_idx and cur_xp:find("/DocFragment/", 1, true) then frag_idx = 1 end
    local spine = parser and parser._spine_hrefs or {}
    local cur_base = frag_idx and spine[frag_idx]

    if selected_text.tapped_word then
        if not cur_base then return nil end
        -- Another chapter file of that name is told apart by its path, where the timing has it.
        local paths = parser._spine_paths or {}
        local own = paths[frag_idx]
        for i, base in ipairs(spine) do
            if i ~= frag_idx and base == cur_base and not (own and paths[i] and paths[i] ~= own) then return nil end
        end
    end

    local function in_current_doc(e)
        if not cur_base then return true end
        return self:_isSpineDoc(parser, frag_idx, e.text_doc)
    end

    local frag = self:_fragmentFromXPointer(selected_text.pos0)
        or self:_fragmentFromXPointer(selected_text.pos1)
    if frag then
        for _, e in ipairs(timing_data) do
            if e.fragment_id == frag and in_current_doc(e) then
                logger.warn("Audiobook: matched selection via fragment id", frag)
                return e
            end
        end
    end

    local sel_text = self:_normalizeSelText(selected_text.text)
    if sel_text == "" then return nil end

    -- Expand short selections with nearby on-screen text.
    local word_count = 0
    for _ in sel_text:gmatch("%S+") do word_count = word_count + 1 end
    if not selected_text.tapped_word and word_count <= 3 and selected_text.pos0 and self.ui and self.ui.document
        and self.ui.document.getScreenPositionFromXPointer
        and self.ui.document.getTextFromPositions then
        local ok_y, screen_y = pcall(
            self.ui.document.getScreenPositionFromXPointer,
            self.ui.document, selected_text.pos0)
        if ok_y and screen_y then
            local ScreenDev = Device.screen
            local y0 = math.max(0, screen_y - 60)
            local y1 = math.min(ScreenDev:getHeight(), screen_y + 100)
            local ok_t, res = pcall(
                self.ui.document.getTextFromPositions,
                self.ui.document,
                {x = 0, y = y0},
                {x = ScreenDev:getWidth(), y = y1},
                true)
            if ok_t and res and res.text and #res.text > #sel_text then
                local expanded = self:_normalizeSelText(res.text)
                if expanded:find(sel_text, 1, true) then
                    sel_text = expanded
                end
            end
        end
    end

    -- Structural identity first: the tapped element's path pins the sentence
    -- even when several entries repeat the same words.  Text containment
    -- cannot tell twins apart, and the on-screen distance bonus below is
    -- unreliable because resolving a bare "#id" xpointer can return a
    -- position that does not correspond to the element (observed clustered
    -- near the top of the page on CRe, issue #64).
    local tap_path = self:_elementPathFromXPointer(selected_text.pos0)
        or self:_elementPathFromXPointer(selected_text.pos1)
    if tap_path then
        tap_path = tap_path:gsub("%[1%]", "")
    end
    local candidates = timing_data
    if tap_path then
        local matches, best_len = {}, -1
        for _, e in ipairs(timing_data) do
            if in_current_doc(e) and e.elem_path then
                local same = tap_path == e.elem_path
                    or tap_path:sub(1, #e.elem_path + 1) == e.elem_path .. "/"
                if same then
                    table.insert(matches, e)
                    if #e.elem_path > best_len then best_len = #e.elem_path end
                end
            end
        end
        if best_len >= 0 then
            local best_matches = {}
            for _, e in ipairs(matches) do
                if #e.elem_path == best_len then
                    table.insert(best_matches, e)
                end
            end
            if #best_matches == 1 then
                logger.warn("Audiobook: matched selection via element path",
                    tap_path, "->", best_matches[1].fragment_id)
                return best_matches[1]
            end
            if #best_matches > 1 then
                -- One element carries several audio entries: let text
                -- scoring pick among them below.
                candidates = best_matches
            end
        end
    end

    -- A double tap may hit unrecorded text. Guessing by common words can seek
    -- to an unrelated sentence; require a chapter-scoped ID or unique element.
    if selected_text.tapped_word then return nil end

    -- Needle: prefer a distinctive prefix of the selection.
    local needle = sel_text
    if #needle > 80 then needle = needle:sub(1, 80) end

    local sel_y = nil
    if selected_text.pos0 and self.ui and self.ui.document
        and self.ui.document.getScreenPositionFromXPointer then
        local ok_y, y = pcall(
            self.ui.document.getScreenPositionFromXPointer,
            self.ui.document, selected_text.pos0)
        if ok_y then sel_y = y end
    end

    local best, best_score = nil, -1
    for _, e in ipairs(candidates) do
        if in_current_doc(e) and e.text and e.text ~= "" then
            local et = self:_normalizeSelText(e.text)
            local score = 0
            if et == sel_text then
                score = 10000
            elseif et:find(sel_text, 1, true) then
                score = 5000 + math.min(#sel_text, 200)
            elseif sel_text:find(et, 1, true) then
                score = 4000 + math.min(#et, 200)
            elseif et:find(needle, 1, true) then
                score = 2000 + math.min(#needle, 80)
            elseif needle:find(et:sub(1, math.min(40, #et)), 1, true) then
                score = 1000
            end
            if score > 0 and sel_y and e.fragment_id and self.ui.document.getScreenPositionFromXPointer then
                local ok_fy, fy = pcall(
                    self.ui.document.getScreenPositionFromXPointer,
                    self.ui.document, "#" .. e.fragment_id)
                if ok_fy and fy then
                    -- Closer on screen → higher score (up to +500).
                    local dist = math.abs(fy - sel_y)
                    score = score + math.max(0, 500 - math.floor(dist / 2))
                end
            end
            -- On tied scores prefer the LATER entry: the tapped sentence is
            -- at or after the expansion's start, and the old earlier-wins
            -- tie break is what made the previous sentence play (issue #64).
            if score >= best_score then
                best_score = score
                best = e
            end
        end
    end

    if best then
        logger.warn("Audiobook: matched selection by scored text",
            best.fragment_id, "score", best_score, "needle", needle:sub(1, 60))
        return best
    end
    return nil
end

-- Let the selection close before starting. A quick sleep and wake
-- invalidates the original tap even if the same book is still open.
function Audiobook:_playAfterSelectionCloses(selected_text)
    local action, document = self:currentReadAlongBluetoothAction(), self.ui.document
    local selection = {}
    self._selection_start = selection
    UIManager:scheduleIn(0.3, function()
        if self._selection_start ~= selection then return end
        self._selection_start = nil
        self:_payPageRefresh()
        if self:currentReadAlongBluetoothAction() ~= action or self._bt_closed or self._bt_suspended then return end
        if not document or not self.ui or self.ui.document ~= document then return end
        self:startAlignedAudioFromSelection(selected_text)
    end)
end

function Audiobook:startAlignedAudioFromSelection(selected_text)
    if not self._init_ok or not self.media_sync then
        self:_showInitError()
        return
    end
    if not self:_audioOutputReady() then return end

    local doc_path = self.ui and self.ui.document and (self.ui.document.file_path or self.ui.document.file)
    if not doc_path then
        UIManager:show(InfoMessage:new{
            text = _("No document is currently open."),
            timeout = 3,
        })
        return
    end

    self:_startReaderAudiobook(function()
        if not self:_hasMediaOverlays() then
            local text = _("This book has no built-in audiobook.")
            local stripped = self:_documentIsStrippedReadalong(doc_path)
            if unavailable(stripped) then return end
            if stripped then
                text = self:_strippedReadalongNotice()
            end
            UIManager:show(InfoMessage:new{
                text = text,
                timeout = 8,
            })
            return
        end

        self:_startSmilPlaybackFromSelection(doc_path, selected_text, false)
    end, selected_text ~= nil, nil, nil, nil, true)
end

function Audiobook:_startSmilPlaybackFromSelection(doc_path, selected_text, allow_resume, overlay, start_xp)
    allow_resume = (allow_resume ~= false)
    local tapped = selected_text and selected_text.tapped_word
    -- Pages turned while it loads: the page then on screen wins over a
    -- selection made before, but not over a double tap.
    if start_xp == nil then start_xp = not tapped and self:_readerXPointer() end
    local ok, EpubMediaOverlay = pcall(dofile, PLUGIN_PATH .. "epubmediaoverlay.lua")
    if not ok or not EpubMediaOverlay then
        local why = tostring(EpubMediaOverlay)
        logger.warn("Audiobook: EpubMediaOverlay module failed:", why)
        dlog("overlay parser module failed:", why)
        self:_noteOverlayDiag({
            ok = false,
            stage = "parser_module",
            error = why,
            book = doc_path and doc_path:match("([^/]+)$") or nil,
        })
        if self:_startFailed("load") then return end
        UIManager:show(InfoMessage:new{
            text = _("Could not load the built-in audiobook."),
            timeout = 3,
        })
        return
    end

    local parser = self._smil_parser
    local timing_data = self._smil_timing_data
    local ok_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    local cur_fp
    if ok_lfs and lfs and lfs.attributes then
        local attr = lfs.attributes(doc_path)
        if attr and attr.size and attr.modification then
            cur_fp = string.format("%d:%d", attr.size, attr.modification)
        end
    end
    if parser and timing_data and (self._smil_doc_path ~= doc_path
        or (cur_fp and self._smil_epub_fp and not sameEpubFp(self._smil_epub_fp, cur_fp))) then
        if self._overlay_job and self._overlay_job.part and self._overlay_job.retargeting then
            self:_cancelOverlayLoad("a newer request")
        end
        -- Cached data belongs to a different book or a replaced EPUB.
        logger.warn("Audiobook: SMIL cache stale for", doc_path, "; reloading")
        parser = nil
        timing_data = nil
        self._smil_parser = nil
        self._smil_timing_data = nil
        self._smil_by_file = nil
        self._smil_page_index = nil
        self._smil_doc_path = nil
    end
    if not parser or not timing_data then
        parser = EpubMediaOverlay:new()
        local err
        if overlay then
            parser, timing_data = overlay.parser, overlay.timing
        else
            timing_data, err = self:_loadOverlayTiming(doc_path, parser, { replace_selection = tapped },
                function(_, loaded)
                    self:_startSmilPlaybackFromSelection(doc_path, selected_text, allow_resume, loaded, start_xp)
                end)
        end
        if not timing_data and not err then return end
        if not timing_data then
            local why = tostring(err or "no timing data")
            logger.warn("Audiobook: no media overlays:", why)
            dlog("overlay load failed:", why, "book=", doc_path and doc_path:match("([^/]+)$") or "?")
            self:_noteOverlayDiag({
                ok = false,
                stage = "loadFromEpub",
                error = why,
                book = doc_path and doc_path:match("([^/]+)$") or nil,
            })
            if unavailable(false) then return end
            UIManager:show(InfoMessage:new{
                text = _("This book has no built-in audiobook."),
                timeout = 3,
            })
            return
        end
        self._smil_parser = parser
        self._smil_timing_data = timing_data
        self._smil_page_index = nil
        self._smil_doc_path = doc_path
        self._smil_epub_fp = cur_fp
    end

    local start_entry = self:_matchSmilEntryFromSelection(selected_text, timing_data, parser)
    if not start_entry and selected_text and selected_text.tapped_word then
        if narrationNotice(_("No aligned narration at this word"), _("Hold another word nearby.")) then return end
        UIManager:show(InfoMessage:new{ text = _("No aligned narration at this word."), timeout = 2 })
        return
    end

    if not start_entry then
        -- Fall back to the first timing entry for the current page.
        start_entry = self:_findCurrentPageSmilEntry()
    end

    if not start_entry then
        start_entry = timing_data[1]
    end

    logger.warn("Audiobook: Play-from-here entry",
        start_entry and start_entry.fragment_id,
        "t=", start_entry and start_entry.start_time,
        "doc=", start_entry and start_entry.text_doc)

    if allow_resume then
        self:_promptResumeAlignedPlayback(doc_path, timing_data, start_entry, function(chosen_entry)
            self:_startSmilPlayback(doc_path, chosen_entry, nil, { start_xp = start_xp })
        end)
    else
        self:_startSmilPlayback(doc_path, start_entry, nil, { start_xp = start_xp })
    end
end

function Audiobook:startReadAlongFromWord(word, context)
    if not self._init_ok then self:_showInitError(); return end
    if not self.tts_engine then
        local hint = ""
        if self:_hasMediaOverlays() then
            hint = _("\n\nThis book has embedded narration — use \"Play aligned audiobook from here\" instead.")
        end
        UIManager:show(InfoMessage:new{
            text = _("TTS engine is not available.") .. hint,
            timeout = 6,
        })
        return
    end
    if not self:_audioOutputReady() then return end

    local ok_page, page_text = pcall(function() return self:getCurrentPageText() end)
    if not ok_page then
        logger.warn("Audiobook: getCurrentPageText error:", page_text)
        page_text = nil
    end
    if not page_text or page_text == "" then
        -- Try to get text from the dictionary lookup context instead
        if self.ui.highlight and self.ui.highlight.selected_text then
            local selected = self.ui.highlight.selected_text
            if selected.text then
                page_text = selected.text
            end
        end
    end

    if not page_text or page_text == "" then
        local hint = ""
        if self:_hasMediaOverlays() then
            hint = _("\n\nFor this read-aloud EPUB, use \"Play aligned audiobook from here\".")
        end
        UIManager:show(InfoMessage:new{
            text = _("Could not retrieve page text for TTS.") .. hint,
            timeout = 5,
        })
        return
    end
    
    -- Find the word position in the page text
    local start_pos = nil
    if word then
        -- Escape special pattern chars
        local pattern = word:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")

        -- Helper: find the occurrence of `pattern` in page_text closest to
        -- `target_offset` (a character index into page_text).
        local function find_closest_occurrence(target_offset)
            local best_pos = nil
            local best_dist = math.huge
            local search_start = 1
            while true do
                local found = page_text:find(pattern, search_start)
                if not found then break end
                local dist = math.abs(found - target_offset)
                if dist < best_dist then
                    best_dist = dist
                    best_pos = found
                end
                search_start = found + 1
            end
            return best_pos, best_dist
        end

        -- Primary approach: convert the xpointer to a screen position,
        -- then ask CRe for all text from the top of the page down to that
        -- screen position.  The length of that text is the char offset
        -- into page_text.
        if context and context.pos0 and self.ui.document
                and self.ui.rolling
                and self.ui.document.getScreenPositionFromXPointer then
            local ok, screen_y, screen_x = pcall(
                self.ui.document.getScreenPositionFromXPointer,
                self.ui.document, context.pos0)
            if ok and screen_y then
                local ScreenDev = Device.screen
                -- Clamp screen_y to visible area
                if screen_y < 0 then screen_y = 0 end
                -- Get text from top-left of page to the word's position.
                -- Use the word's screen_x so we stop in the middle of the
                -- line rather than grabbing the whole line.
                local use_x = (screen_x and screen_x > 0) and screen_x or ScreenDev:getWidth()
                local ok2, res = pcall(
                    self.ui.document.getTextFromPositions,
                    self.ui.document,
                    {x = 0, y = 0},
                    {x = use_x, y = screen_y},
                    true)
                if ok2 and res and res.text then
                    local approx_offset = #res.text
                    local best, dist = find_closest_occurrence(approx_offset)
                    if best then
                        start_pos = best
                        logger.warn("Audiobook: Found word '", word,
                            "' via screen-pos at", start_pos,
                            "(approx_offset=", approx_offset,
                            "screen_y=", screen_y, "dist=", dist, ")")
                    end
                end
            end
        end

        -- Final fallback: first occurrence
        if not start_pos then
            start_pos = page_text:find(pattern)
            logger.warn("Audiobook: Found word '", word, "' via first-occurrence at", start_pos)
        end
    end
    
    -- If we couldn't find the word, just start from beginning
    if not start_pos then
        logger.warn("Audiobook: Word not found, starting from beginning")
        start_pos = 1
    end
    
    -- Start reading from the found position
    self:startReadAlong(page_text, start_pos, context and context.pos0 or nil)
end

-- A look for leftovers without starting a shell (Kobo). Anything the cleanup
-- below or PiperQueue:stopServers() could kill has one of these in its name
-- or command line; a program or file added there must be added here too.
local LEFTOVER_MARKS = { "audioout", "gst-launch", "piper", "espeak",
    "snt_server", "snt_jp_server", "audiobook_pipeline.sh" }
-- The exact names they kill, and what else marks a process as this plugin's.
local KILLED_NAMES = { audioout = true, ["gst-launch-1.0"] = true, ["gst-launch-0.10"] = true,
    piper = true, ["espeak-ng"] = true, snt_server = true, snt_jp_server = true }
local OWN_MARKS = { "audiobook.koplugin", "audiobook_", "piper_server_" }
local CONTROL_FILES = { gst_pid = true, stop = true, play = true, done = true }
-- Processes that only resemble a leftover (the firmware's speech service): a
-- complete cleanup in this run could not kill them. Keyed by process ID, start
-- time and command line, so a new process never counts as one of them.
local spared = {}

local function hasMark(text, marks)
    for _i, mark in ipairs(marks) do
        if text:find(mark, 1, true) then return true end
    end
    return false
end

local function readProcess(pid, name)
    local f = io.open("/proc/" .. pid .. "/" .. name, "r")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

local function listProcesses()
    local pids, init = {}, false
    for name in require("libs/libkoreader-lfs").dir("/proc") do
        if name:match("^%d+$") then
            pids[#pids + 1] = name
            init = init or name == "1"
        end
    end
    return init and pids or nil
end

--- What tells this process apart from any other, or nil when a cleanup must
--- run for it every time.
local function sparedKey(pid, comm, cmdline)
    local program = cmdline:match("^%Z+") or ""
    if KILLED_NAMES[comm] or KILLED_NAMES[program:match("[^/]*$")] or hasMark(cmdline, OWN_MARKS) then
        return nil
    end
    -- Field 22 of stat, counted from the state after the parenthesized name.
    local stat = readProcess(pid, "stat")
    local start = stat and stat:match("^.*%)%s+" .. ("%S+%s+"):rep(19) .. "(%d+)")
    return start and table.concat({ pid, start, comm, cmdline }, "\n") or nil
end

--- One pass over the processes: pids, what identifies each one, those that
--- resemble a leftover (name, key), and whether all of it could be read.
local function lookAtProcesses()
    local ok, pids = pcall(listProcesses)
    local look = { pids = ok and pids or {}, identities = {}, found = {}, complete = ok and pids ~= nil }
    for _i, pid in ipairs(look.pids) do
        local comm, cmdline = readProcess(pid, "comm"), readProcess(pid, "cmdline")
        comm = comm and comm:gsub("\n$", "")
        if not cmdline or not comm or comm == "" then
            look.complete = false
        else
            local identity = table.concat({ pid, comm, cmdline }, "\n")
            if hasMark(identity, LEFTOVER_MARKS) then
                local key = sparedKey(pid, comm, cmdline)
                look.found[#look.found + 1] = { name = comm, key = key }
                identity = key or identity
            end
            look.identities[#look.identities + 1] = identity
        end
    end
    return look
end

--- True when a file the cleanup removes, or a text-to-speech server's FIFO, exists.
local function hasLeftoverFiles()
    local lfs = require("libs/libkoreader-lfs")
    local control = false
    for name in lfs.dir("/tmp") do
        if name == "audiobook_fifo" or name == "audiobook_pipeline.sh"
                or name:find("^piper_server_") or name:find("^abk_lipc_.*%.pid$") then
            return true
        end
        control = control or name == "audiobook_ctrl"
    end
    if control then
        for name in lfs.dir("/tmp/audiobook_ctrl") do
            if CONTROL_FILES[name] then return true end
        end
    end
    return false
end

local function sameList(one, other)
    return table.concat(one, "\0") == table.concat(other, "\0")
end

-- Looks at the processes before a complete cleanup runs because they never held
-- still. Two settle a quiet Kobo. The others are for a short-lived process that
-- starts or ends meanwhile: right after a start of Fern that cost the first
-- books a complete cleanup, and one look costs far less.
local MAX_LOOKS = 6

--- Why the complete cleanup has to run, or nil when nothing is left over.
--- Also returns the last look, for rememberSpared().
local function cleanupReason()
    local ok, files = pcall(hasLeftoverFiles)
    local look, previous
    for _i = 1, MAX_LOOKS do
        previous, look = look, lookAtProcesses()
        if not ok then return "unreadable files", look end
        if files then return "temporary file", look end
        -- A leftover in any look is enough.
        for _j, process in ipairs(look.found) do
            if not process.key or not spared[process.key] then return "process " .. process.name, look end
        end
        -- Two looks in a row must match, and nothing may appear after them: a
        -- process can start another program under its ID, and a file can appear,
        -- while the others are read.
        if previous and previous.complete and look.complete and sameList(previous.identities, look.identities) then
            ok, files = pcall(hasLeftoverFiles)
            if not ok or files then return "changed files", look end
            local ok_pids, pids = pcall(listProcesses)
            if ok_pids and pids and sameList(look.pids, pids) then return nil end
        end
    end
    return look.complete and "changed processes" or "unclear processes", look
end

--- After a complete cleanup: what was there before its commands, is not ours and
--- is still there. One that started later was never tried.
local function rememberSpared(before)
    local tried, left = {}, {}
    for _i, process in ipairs(before.found) do
        if process.key then tried[process.key] = true end
    end
    for _i, process in ipairs(lookAtProcesses().found) do
        if process.key and tried[process.key] then left[process.key] = true end
    end
    spared = left
end

--[[--
Kill orphan processes from a previous KOReader session that was SIGKILL'd.
Checks for PID files and known process names left behind when cleanup
didn't run (OOM kill, watchdog, hard reboot).
Called at every plugin init (Home and each book) — idempotent and safe when
no orphans exist. On a Kobo one look at the processes and files comes first,
because every shell started here delays the opening book; the commands run on
any match or doubt.
@return true when that look found nothing left over
--]]
function Audiobook:_killOrphanProcessesFromPreviousSession()
    -- These orphan cleanup commands (pgrep, killall, pkill) are Linux-specific
    -- and don't exist on Android.  Skip entirely on Android.
    if Device:isAndroid() then return end

    local dominated = false

    -- Kobo PulseAudio: a volume watcher (pactl subscribe) left by a crash.
    -- Once per process, so a session of this process keeps its watcher.
    if Device:isKobo() and not UIManager._audiobook_pactl_cleaned then
        UIManager._audiobook_pactl_cleaned = true
        local ok, DeviceVolume = pcall(dofile, PLUGIN_PATH .. "devicevolume.lua")
        if ok and type(DeviceVolume) == "table" and DeviceVolume.CLEANUP then
            os.execute(DeviceVolume.CLEANUP)
        end
        -- The audio worker group, clock and failure files a crash left (E1).
        local ok_engine, Engine = pcall(dofile, PLUGIN_PATH .. "mediaengine.lua")
        if ok_engine and type(Engine) == "table" and Engine.cleanupPulseLeftovers then
            pcall(Engine.cleanupPulseLeftovers)
        end
    end

    local reason, before
    if Device:isKobo() then
        reason, before = cleanupReason()
        if not reason then return true end
        logger.info("Audiobook: complete startup cleanup:", reason)
    end

    -- 0. Kill a stale audioout daemon.  It is normally reused across
    --    sessions, but a daemon left over from an older plugin version
    --    (updated binary, changed protocol) must not answer the new one.
    local h_ao = io.popen("pgrep -c audioout 2>/dev/null")
    if h_ao then
        local count = tonumber(h_ao:read("*a"))
        h_ao:close()
        if count and count > 0 then
            os.execute("killall -9 audioout 2>/dev/null")
            os.execute("rm -f /tmp/audiobook_audioout.sock /tmp/audiobook_audioout.fifo")
            dominated = true
            logger.warn("Audiobook: Startup cleanup — killed stale audioout daemon")
        end
    end

    -- 1. Kill orphan gst-launch-1.0 (frees the exclusive BT A2DP socket)
    --    and gst-launch-0.10 (Kindle mixersink pipelines).
    --    Check if any gst-launch is running before paying the killall cost.
    local h = io.popen("pgrep -c gst-launch 2>/dev/null")
    if h then
        local count = tonumber(h:read("*a"))
        h:close()
        if count and count > 0 then
            os.execute("killall -9 gst-launch-1.0 2>/dev/null")
            os.execute("killall -9 gst-launch-0.10 2>/dev/null")
            dominated = true
            logger.warn("Audiobook: Startup cleanup — killed orphan gst-launch processes")
        end
    end

    -- 2. Kill orphan piper processes
    h = io.popen("pgrep -c piper 2>/dev/null")
    if h then
        local count = tonumber(h:read("*a"))
        h:close()
        if count and count > 0 then
            os.execute("killall -9 piper 2>/dev/null")
            dominated = true
            logger.warn("Audiobook: Startup cleanup — killed orphan piper")
        end
    end

    -- 3. Kill orphan espeak-ng processes.  espeak synthesis runs through a
    --    blocking io.popen, so a KOReader exit mid-sentence reparents the
    --    child to init and it keeps synthesizing forever (observed as
    --    PPid=1 espeak-ng processes on Kindle, issue #77).
    h = io.popen("pgrep -c espeak 2>/dev/null")
    if h then
        local count = tonumber(h:read("*a"))
        h:close()
        if count and count > 0 then
            os.execute("killall -9 espeak-ng 2>/dev/null")
            dominated = true
            logger.warn("Audiobook: Startup cleanup — killed orphan espeak-ng")
        end
    end

    -- 4. Kill orphan feeder/server shell scripts by PID file
    local pid_files = {
        "/tmp/audiobook_ctrl/gst_pid",    -- persistent pipeline gst PID
        "/tmp/piper_server_1.pid",         -- piper server 1 reader PID
        "/tmp/piper_server_1.piper_pid",   -- piper server 1 piper PID
        "/tmp/piper_server_2.pid",         -- piper server 2 reader PID
        "/tmp/piper_server_2.piper_pid",   -- piper server 2 piper PID
    }
    for _, pf_path in ipairs(pid_files) do
        local pf = io.open(pf_path, "r")
        if pf then
            local pid = pf:read("*a"):gsub("%s+", "")
            pf:close()
            if pid ~= "" then
                os.execute(string.format("kill -9 %s 2>/dev/null", pid))
                dominated = true
                logger.warn("Audiobook: Startup cleanup — killed PID", pid, "from", pf_path)
            end
            os.remove(pf_path)
        end
    end

    -- 5. Kill the feeder wrapper shell by finding /bin/sh audiobook_pipeline
    --    This catches the wrapper that io.popen("script & echo $!") spawned.
    os.execute("pkill -9 -f 'audiobook_pipeline\\.sh' 2>/dev/null")

    -- 6. Kill orphan server wrapper shells
    os.execute("pkill -9 -f 'piper_server_.*\\.sh' 2>/dev/null")

    -- 7. Kill orphan LIPC headset-button watchers (btmediacontrol pidfiles).
    --    Verify the pid still names a lipc process before killing: pids
    --    recycle, and a stale pidfile must never kill an unrelated process.
    do
        local h2 = io.popen("ls /tmp/abk_lipc_*.pid 2>/dev/null")
        if h2 then
            for pid_file in h2:lines() do
                local pf = io.open(pid_file, "r")
                if pf then
                    local pid = tonumber(pf:read("*l"))
                    pf:close()
                    local is_lipc = false
                    if pid and pid > 1 then
                        local c = io.open("/proc/" .. pid .. "/cmdline", "r")
                        if c then
                            is_lipc = (c:read("*a"):find("lipc", 1, true) ~= nil)
                            c:close()
                        end
                    end
                    if is_lipc then
                        os.execute(string.format("kill -9 %d 2>/dev/null", pid))
                        dominated = true
                        logger.warn("Audiobook: Startup cleanup — killed orphan lipc-wait-event", pid)
                    end
                    os.remove(pid_file)
                end
            end
            h2:close()
        end
    end

    -- 8. Clean up stale temp files
    os.execute("rm -f /tmp/audiobook_fifo /tmp/audiobook_pipeline.sh /tmp/audiobook_ctrl/gst_pid /tmp/audiobook_ctrl/stop /tmp/audiobook_ctrl/play /tmp/audiobook_ctrl/done 2>/dev/null")
    os.execute("rm -f /tmp/piper_server_*.pid /tmp/piper_server_*.piper_pid /tmp/piper_server_*.sh /tmp/piper_server_*.log /tmp/abk_lipc_*.pid 2>/dev/null")

    if dominated then
        -- Give kernel time to release sockets after SIGKILL
        os.execute("usleep 300000")
    end
    if before then rememberSpared(before) end
end

--- True when no helper process can be left, so that a stop needs no shell to
--- end one. Asked only on the way from a book to Home, which waits for every
--- shell; Fern marks that close (2-material-library-icons.lua). A leftover
--- player can hold the Bluetooth output, also after Exit: so Exit, sleep, any
--- other close and any doubt keep the complete way.
function Audiobook:_noHelpersLeft()
    if not Device:isKobo() then return false end
    if self._helpers_ended then return true end
    local ok, reason = pcall(cleanupReason)
    if ok and not reason then return true end
    logger.info("Audiobook: complete end of the helper processes:", reason)
    return false
end

function Audiobook:stopReadAlong(opts)
    self:_clearStartFailure()
    if self._selection_start then
        self._selection_start = nil
        self:_payPageRefresh()
    end
    self._audiobook_pending_start = nil
    self:_closeAudiobookStartNotice()
    self:dropWakeResume()
    self._wake_readalong = nil
    self:_cancelRotationResume()
    opts = opts or {}
    if not self._init_ok then return end
    logger.warn("Audiobook: stopReadAlong() called")
    -- Save media playback position before stopping
    if self.media_sync and self.media_sync.state ~= "stopped" then
        local write_position
        local ok_pos, pos = pcall(function()
            return self.media_sync.media_engine and self.media_sync.media_engine:getPosition()
        end)
        local ok_path, path = pcall(function()
            return self.media_sync.media_engine and self.media_sync.media_engine.current_path
        end)
        if ok_pos and ok_path and pos and path and pos > 10
                and (not currentMark(self, self.media_sync) or self.media_sync.media_engine:heardFrom()) then
            -- MediaSync:stop() writes the file, once for this position and the
            -- aligned one. Audiobookshelf can hold up the stop: not then.
            write_position = not self.media_sync._abs_item_id
            self:_savePosition(path, pos, write_position, self.media_sync.playlist_files)

            -- The aligned position is saved by MediaSync:stop() through
            -- _saveCurrentAlignedProgress(), which also records the current
            -- fragment id and text document; no duplicate save here.

            -- Sync to Audiobookshelf if this is an ABS item
            if self.media_sync._abs_item_id and self._abs_sync then
                local dur = self.media_sync._abs_duration or 0
                self._abs_sync:recordProgress(
                    self.media_sync._abs_item_id,
                    path, self:_absGlobalPlaybackPos(pos), dur, false
                )
                -- Attempt immediate flush
                local ABSClient
                pcall(function()
                    ABSClient = dofile(self.path .. "/absclient.lua")
                end)
                if ABSClient then
                    local server_url = self:getSetting("abs_server_url", "")
                    local token = self:getSetting("abs_api_token", "")
                    if server_url ~= "" and token ~= "" then
                        local client = ABSClient:new{ server_url = server_url, token = token }
                        self._abs_sync:flush(client)
                    end
                end
            end
        end
        local stopped = pcall(function()
            self.media_sync:stop(false, { drop_chrome = opts.drop_chrome, write_position = write_position })
        end)
        if write_position and not stopped then pcall(function() G_reader_settings:flush() end) end
    elseif self.media_sync and (opts.drop_chrome or self._overlay_job and not self._overlay_job.prepare_only) then
        -- A start that still loads has the state "stopped": without this it goes on, and
        -- narration begins after the stop. A player that is only being prepared goes on.
        pcall(function() self.media_sync:stop(false, { drop_chrome = opts.drop_chrome }) end)
    end
    pcall(function() BtUI.stopWatcher(self) end)
    pcall(function() BtMediaControl.stop() end)
    pcall(function() BtMediaControl.sendPlaybackStatus("stopped") end)
    local to_home = self._document_closing and self.ui and self.ui.fern_going_home
    local engine = self.tts_engine
    if to_home and engine then engine.none_left = self:_noHelpersLeft() end
    pcall(function() self.sync_controller:stop() end)
    -- Full teardown hides the playback bar; mid-book stops keep it
    -- visible (stopped state) so play can restart from the page.
    pcall(function() self.sync_controller:hidePlaybackBar() end)
    pcall(function() self.highlight_manager:clearHighlights() end)
    -- Always kill orphan audio processes, even if we think we're not playing.
    -- A stale gst-launch-1.0 holding the BT socket can destabilize the
    -- system when Nickel resumes after KOReader exits.
    local ended = pcall(function() self.tts_engine:forceKillAll() end)
    if engine then engine.none_left = nil end
    -- The close stops twice in one go (onCloseDocument, onCloseWidget): once is
    -- enough. Any task that runs after it could start a process again.
    if to_home and ended and not self._helpers_ended then
        self._helpers_ended = true
        UIManager:nextTick(function() self._helpers_ended = nil end)
    end
end

--- Ensure headset media buttons are listened for.
-- The setting defaults to on; an explicit user "off" is always honored,
-- including on Kindle (AVRCP scan does not run without consent).
function Audiobook:_ensureBtMediaControl()
    if not BtMediaControl then return end
    if self:getSetting("bt_media_control", true) then
        BtMediaControl.start(self)
    end
end

--- Publish "playing" to the BT/MediaSession layer.  Android maps a
--- headset's play/pause key from the published PlaybackState, so keeping
--- it truthful is what makes the AirPods stem work.
function Audiobook:notifyAudioPlaying()
    -- Resume restarts the read-along sync tick. Files need their own check.
    local mark = currentMark(self, self.media_sync)
    if not mark or mark.canceled or self._bt_closed then
        self._on_sound = nil
    elseif mark.check then
        UIManager:unschedule(mark.check)
        UIManager:scheduleIn(0.1, mark.check)
    end
    self._bt_wake_request = nil
    local PausedSleep = package.loaded["audiobook_pausedsleep"]
    if PausedSleep then pcall(PausedSleep.notePlayState, true) end
    local ok, err = pcall(self._copyPartsBehind, self)
    if not ok then logger.warn("Audiobook: copying the other audio parts failed:", err) end
    self:_ensureBtMediaControl()
    if not BtMediaControl then return end
    pcall(function() BtMediaControl.sendPlaybackStatus("playing") end)
end

--- Publish "paused" to the BT/MediaSession layer.
function Audiobook:notifyAudioPaused()
    local mark = currentMark(self, self.media_sync)
    if mark and mark.check then
        UIManager:unschedule(mark.check)
        mark.check() -- take the last sample at Pause, then wait for Play
    end
    self._bt_wake_request = nil
    local PausedSleep = package.loaded["audiobook_pausedsleep"]
    if PausedSleep then pcall(PausedSleep.notePlayState, false) end
    if not BtMediaControl then return end
    pcall(function() BtMediaControl.sendPlaybackStatus("paused") end)
end

--- Drop the previous wake's resume, whether it waits for the headset's
--- route or for the sentence restart.
function Audiobook:dropWakeResume()
    self._bt_wake_request = nil
    self._wake_restart = nil
end

function Audiobook:pauseReadAlong()
    self:dropWakeResume()
    if not self._init_ok then return end
    -- Pause media playback if active
    if self.media_sync and self.media_sync.state ~= "stopped" then
        pcall(function() self.media_sync:pause() end)
        pcall(function() BtMediaControl.sendPlaybackStatus("paused") end)
        return
    end
    -- TTS fallback: guard nil controller (e.g. BT event after audio stopped).
    if self.sync_controller then
        pcall(function() self.sync_controller:pause() end)
        pcall(function() BtMediaControl.sendPlaybackStatus("paused") end)
    end
end

function Audiobook:resumeReadAlong()
    if not self._init_ok then return end
    -- Resume media playback if active
    if self.media_sync and self.media_sync.state == "paused" then
        pcall(function() self:_ensureBtMediaControl() end)
        pcall(function() self.media_sync:resume() end)
        return
    end
    if self.sync_controller then
        pcall(function() self:_ensureBtMediaControl() end)
        pcall(function() self.sync_controller:resume() end)
        pcall(function() BtMediaControl.sendPlaybackStatus("playing") end)
    end
end


function Audiobook:getCurrentPageText()
    if not self.ui or not self.ui.document then
        logger.warn("Audiobook: No UI or document")
        return nil
    end

    local document = self.ui.document
    local text = nil
    local Screen = Device.screen

    -- EPUB / CreDocument (rolling mode):
    -- Select all visible text by spanning the full screen rectangle.
    -- This is exactly how KOReader's own ReaderView:getCurrentPageLineWordCounts() works.
    if self.ui.rolling then
        local ok, res = pcall(document.getTextFromPositions, document,
            {x = 0, y = 0},
            {x = Screen:getWidth(), y = Screen:getHeight()},
            true)  -- do_not_draw_selection
        if ok and res and res.text and res.text ~= "" then
            text = res.text
        end
    end

    -- PDF / DjVu (paged mode):
    -- Get structured word boxes for the current page and concatenate them.
    if not text and self.ui.paging then
        local page = self.ui:getCurrentPage()
        if page then
            local ok, page_boxes = pcall(document.getTextBoxes, document, page)
            if ok and page_boxes and page_boxes[1] then
                local lines = {}
                for _, line in ipairs(page_boxes) do
                    local words = {}
                    for _, wb in ipairs(line) do
                        if wb.word and wb.word ~= "" then
                            table.insert(words, wb.word)
                        end
                    end
                    if #words > 0 then
                        table.insert(lines, table.concat(words, " "))
                    end
                end
                text = table.concat(lines, "\n")
            end
        end
    end

    if text and text ~= "" then
        -- Don't trim to last complete sentence — the visible text rectangle
        -- from getTextFromPositions doesn't overlap between pages, so partial
        -- sentences at page boundaries must be kept or they'll be skipped.
        logger.dbg("Audiobook: Got page text, length:", #text)
        return text
    end

    logger.warn("Audiobook: Could not get page text")
    return nil
end

--- Peek the next view's text without leaving a visible page turn.
--- Rolling: gotoPos(+screen), getTextFromPositions, restore.
--- Paging: getTextBoxes(page+1).
function Audiobook:peekNextPageText()
    if not self.ui or not self.ui.document then return nil end
    local document = self.ui.document
    local Screen = Device.screen
    self._peeking_adjacent_page = true
    local text
    local ok, err = pcall(function()
        if self.ui.rolling then
            local saved_pos = document:getCurrentPos()
            local next_pos = saved_pos + Screen:getHeight()
            document:gotoPos(next_pos)
            local ok_res, res = pcall(document.getTextFromPositions, document,
                {x = 0, y = 0},
                {x = Screen:getWidth(), y = Screen:getHeight()},
                true)
            document:gotoPos(saved_pos)
            if ok_res and res and res.text and res.text ~= "" then
                text = res.text
            end
        elseif self.ui.paging then
            local page = self.ui:getCurrentPage()
            if page then
                local ok_boxes, page_boxes = pcall(document.getTextBoxes, document, page + 1)
                if ok_boxes and page_boxes and page_boxes[1] then
                    local lines = {}
                    for _, line in ipairs(page_boxes) do
                        local words = {}
                        for _, wb in ipairs(line) do
                            if wb.word and wb.word ~= "" then
                                table.insert(words, wb.word)
                            end
                        end
                        if #words > 0 then
                            table.insert(lines, table.concat(words, " "))
                        end
                    end
                    local joined = table.concat(lines, "\n")
                    if joined ~= "" then text = joined end
                end
            end
        end
    end)
    self._peeking_adjacent_page = false
    if not ok then
        logger.warn("Audiobook: peekNextPageText failed:", err)
        return nil
    end
    return text
end

-- Event handlers
function Audiobook:onAudiobookToggle()
    if not self._init_ok then self:_showInitError(); return true end
    -- When media playback is active (no document needed), toggle that
    if self.media_sync and self.media_sync.state ~= "stopped" then
        if self.media_sync:isPlaying() then
            self:pauseReadAlong()
        elseif self.media_sync:isPaused() then
            self:resumeReadAlong()
        end
        return true
    end
    return true
end

function Audiobook:onAudiobookStop()
    if not self._init_ok then return true end
    logger.warn("Audiobook: onAudiobookStop event received")
    self:stopReadAlong()
    return true
end

-- ── BT media button event handlers (AVRCP) ──────────────────────────
-- These are dispatched by KOReader's input system when the AVRCP evdev
-- device sends key events (play/pause/next/prev from a BT headset).

function Audiobook:onMediaPlayPause()
    if not self._init_ok then return true end
    -- Prefer media_sync (Storyteller / audiobook) over TTS sync_controller.
    local media_active = self.media_sync and self.media_sync.state ~= "stopped"
    if media_active then
        if self.media_sync.state == "playing" then
            self:pauseReadAlong()
        elseif self.media_sync.state == "paused" then
            self:resumeReadAlong()
        end
        return true
    end
    if self.sync_controller and self.sync_controller:isPlaying() then
        self:pauseReadAlong()
    elseif self.sync_controller and self.sync_controller:isPaused() then
        self:resumeReadAlong()
    end
    return true
end

function Audiobook:onMediaPlay()
    if not self._init_ok then return true end
    self:resumeReadAlong()
    return true
end

function Audiobook:onMediaPause()
    if not self._init_ok then return true end
    self:pauseReadAlong()
    return true
end

function Audiobook:onMediaStop()
    if not self._init_ok then return true end
    logger.warn("Audiobook: onMediaStop event received")
    self:stopReadAlong()
    return true
end

local function headphoneButton(plugin, forward)
    if not plugin._init_ok then return true end
    local ms, tts = plugin.media_sync, plugin.sync_controller
    if ms and ms.state ~= "stopped" then
        if ms.state ~= "playing" and ms.state ~= "paused" then return true end
        if ms.playback_bar and ms.playback_bar._loading_text then return true end
        local buttons = plugin._page_buttons
        if buttons and buttons.selects and buttons.selects.headphones then
            buttons.choice(plugin, "headphones").run(plugin, forward)
        end
    elseif tts and (tts:isPlaying() or tts:isPaused()) then
        if forward then tts:nextSentence() else tts:prevSentence() end
    end
    return true
end

function Audiobook:onMediaNext()
    return headphoneButton(self, true)
end

function Audiobook:onMediaPrev()
    return headphoneButton(self, false)
end

-- Page / view changes: SMIL overlay follow, and drop TTS underlines so
-- screen-coordinate boxes are not stamped onto the next page.  Do not
-- restart TTS here — that loop is why these used to be no-ops:
-- highlight → refresh → PageUpdate → updateText → stop audio → restart.
function Audiobook:onPosUpdate(pos, refresh_type)
    -- Rolling EPUBs often move the view without a page-number change.
    -- Screen-coordinate TTS underlines would otherwise stay glued in place.
    if self._peeking_adjacent_page then return end
    if type(pos) ~= "number" then return end
    self:_reportCurrentPageToStatistics()
    local prev = self._tts_hl_pos
    self._tts_hl_pos = pos
    if not prev then return end
    local thresh = 200
    if Device and Device.screen then
        thresh = math.max(80, math.floor(Device.screen:getHeight() / 4))
    end
    if math.abs(pos - prev) >= thresh then
        self:_dropTtsHighlightOnPageChange()
    end
end

--[[--
Feed automatic page turns to KOReader's statistics plugin.

Read-along turns pages by dispatching GotoViewRel, and on some builds that
programmatic turn does not reach the statistics plugin, so a whole TTS
session leaves no pages and no reading time behind.  This calls the
statistics plugin's own onPageUpdate, the same entry point a manual turn
uses: it applies its enabled / frozen / paused checks itself, and a page it
has already counted is ignored there, so forwarding can never double count
and can never bypass a guard.

@param pageno number|nil  Page to report; nil is ignored.
--]]
function Audiobook:_reportPageToStatistics(pageno)
    if type(pageno) ~= "number" or pageno < 1 then return end
    -- Only while a read-along or overlay session is running.  The point is
    -- to account for pages this plugin turned, not to second-guess how
    -- KOReader accounts ordinary manual turns.
    if not self:_narrationActive() then return end
    local stats = self.ui and self.ui.statistics
    if not stats or type(stats.onPageUpdate) ~= "function" then return end
    pcall(function() stats:onPageUpdate(pageno) end)
end

--- True while a read-along or pre-recorded-audiobook session is running.
function Audiobook:_narrationActive()
    local sc = self.sync_controller
    local ms = self.media_sync
    return (sc and sc.state and sc.state ~= sc.STATE.STOPPED)
        or (ms and ms.state and ms.state ~= ms.STATE.STOPPED)
        or false
end

--- Report the view's current page if it changed since the last report.
function Audiobook:_reportCurrentPageToStatistics()
    if not self:_narrationActive() then return end
    local ui = self.ui
    if not ui or type(ui.getCurrentPage) ~= "function" then return end
    local ok, page = pcall(function() return ui:getCurrentPage() end)
    if not ok or type(page) ~= "number" or page < 1 then return end
    if page == self._stats_reported_page then return end
    self._stats_reported_page = page
    self:_reportPageToStatistics(page)
end

-- A relayout at the same place (font change in Scroll Mode) sends no
-- PageUpdate: repaint the narrated cue in the new layout.
function Audiobook:onDocumentRerendered()
    if not self._init_ok or not self.media_sync then return end
    local ok, err = pcall(self.media_sync.revalidateCueAfterRelayout, self.media_sync)
    if not ok then logger.warn("Audiobook: cue relayout repaint failed:", err) end
end

function Audiobook:onPageUpdate(cur_page, prev_page)
    if self._peeking_adjacent_page then return end
    -- Count the turn in reading statistics (issue #126).
    if type(cur_page) == "number" then
        self._stats_reported_page = cur_page
        self:_reportPageToStatistics(cur_page)
    else
        self:_reportCurrentPageToStatistics()
    end
    local update = {}
    self._page_update = update
    self:_handlePageTurnFollow()
    -- Paused, a reflow turns to the cue in here, and that page's own update has reached everyone by now. This older one
    -- must not go on to the plugins that load after this one: Reading statistics would count time for a page that is gone.
    if self._page_update ~= update then return true end
    -- TTS overlay boxes are screen coordinates.  A page turn must drop them
    -- or the underline is stamped at the old x,y on the new page.  Do not
    -- restart TTS here (that loop is why this used to be overlay-only).
    local prev = self._tts_hl_page
    if cur_page ~= nil then
        self._tts_hl_page = cur_page
    end
    if prev ~= nil and cur_page ~= nil and prev ~= cur_page then
        self:_dropTtsHighlightOnPageChange()
    elseif prev_page ~= nil and cur_page ~= nil and prev_page ~= cur_page then
        self:_dropTtsHighlightOnPageChange()
    end
end

function Audiobook:_dropTtsHighlightOnPageChange()
    local sc = self.sync_controller
    if not sc or not sc.STATE then return end
    if sc.state == sc.STATE.STOPPED or sc.state == sc.STATE.LOADING then
        return
    end
    if not (sc.isPlaying and (sc:isPlaying() or sc:isPaused())) then
        return
    end
    local hm = self.highlight_manager
    if not hm then return end
    -- Auto-advance already highlighted the new page; a delayed PageUpdate
    -- must not wipe that underline.
    if hm._boxesMatchCurrentView and hm:_boxesMatchCurrentView() then
        return
    end
    pcall(function() hm:clearHighlights() end)
end

function Audiobook:_showReturnToReadAloudButton()
    -- Drive the cue through AudiobookPlayer's mini bar: that widget already
    -- owns bottom-screen taps. A separate BottomContainer overlay looked
    -- tappable but never received gestures (player sat above / ate events).
    local bar = self.media_sync and self.media_sync.playback_bar
    if not bar or not bar.setReturnHint then return end
    pcall(function() bar:setReturnHint(true) end)
end

function Audiobook:_hideReturnToReadAloudButton()
    local bar = self.media_sync and self.media_sync.playback_bar
    if bar and bar.setReturnHint then
        pcall(function() bar:setReturnHint(false) end)
    end
    -- Clean up any leftover overlay from older builds.
    if self._return_to_readaloud_widget then
        pcall(function()
            UIManager:close(self._return_to_readaloud_widget)
        end)
        self._return_to_readaloud_widget = nil
    end
end

function Audiobook:_handlePageTurnFollow()
    if not self._init_ok then return end
    if not self.media_sync then return end
    -- Noted on every view change, so a rotation is told from a page turn.
    local relayout = self.media_sync.inScreenRelayout and self.media_sync:inScreenRelayout()
    -- A reflow (font, margins, spacing) sends a PageUpdate too: not a turn.
    local reflowed = self.media_sync.noteLayout and self.media_sync:noteLayout()
    if not self.media_sync.overlay_mode then return end
    if self.media_sync.state ~= self.media_sync.STATE.PLAYING
       and self.media_sync.state ~= self.media_sync.STATE.PAUSED then
        self._readaloud_browsing_away = false
        self:_hideReturnToReadAloudButton()
        return
    end
    -- Ignore page events caused by MediaSync's own auto-follow.
    if (self._media_sync_page_follow_count or 0) > 0 then return end
    -- A rotation's relayout moved the view, not the reader: keep following.
    -- The relayout (or the rotation's resync) brings the cue back on screen.
    if relayout and not self._readaloud_browsing_away then return end
    if self._in_handle_page_turn_follow then return end
    if reflowed and self.media_sync:followAfterReflow() then return end
    self._in_handle_page_turn_follow = true
    local ok, err = pcall(self.media_sync.refreshCueForView, self.media_sync)
    self._in_handle_page_turn_follow = false
    if not ok then
        logger.warn("Audiobook: _handlePageTurnFollow error:", err)
    end
end

-- Resolve a SMIL fragment id to a crengine xpointer, but only when the
-- content document that contains the fragment is already loaded.  Raw EPUB
-- internal paths like "text/part0009.html#id14-s0" are not accepted by
-- crengine; cross-document navigation uses the SMIL page index or a direct
-- text search fallback instead.
function Audiobook:_resolveSmilXPointer(text_doc, fragment_id)
    local doc = self.ui and self.ui.document
    if not doc or not fragment_id then return nil end
    local ok, norm = pcall(function()
        return doc:getNormalizedXPointer("#" .. fragment_id)
    end)
    if ok and norm and norm ~= false then
        return norm
    end
    return nil
end

function Audiobook:_buildSmilPageIndex()
    if self._smil_page_index then return end
    -- Map each EPUB content document referenced by the Media Overlays to a
    -- page number where that document is rendered.  This is built once per
    -- SMIL playback session, lazily and in small chunks, so cross-document
    -- auto-follow does not have to guess DocFragment indices or scan pages.
    self._smil_page_index = {}
end

-- Normalize sentence text before handing it to crengine's findText.  The
-- extracted SMIL text and the rendered text can differ in whitespace,
-- punctuation, and zero-width characters.
function Audiobook:_normalizeSearchText(text)
    return Utils.normalizeForMatching(text)
end

-- Find a page number that belongs to the target content document.
-- The previous DocFragment scan and findText fallbacks were unreliable and
-- caused severe UI lag, so this now only returns a previously cached page.
function Audiobook:_ensureSmilPageIndexEntry(text_doc)
    self:_buildSmilPageIndex()
    local cached = self._smil_page_index[text_doc]
    if cached ~= nil and cached ~= false then
        return cached.page
    end
    return nil
end

-- Keep the old helpers unused for now; they may be removed after the next
-- round of testing.
function Audiobook:_getSmilSampleEntries(text_doc, max_samples)
    return {}
end

-- Disabled: the DocFragment scan / findText index builders caused severe UI
-- lag and did not work on this device.  Cross-document navigation now relies
-- on cached full xpointers and a fast getPageFromXPointer probe.
function Audiobook:_scheduleSmilPageIndexBuild()
    -- no-op
end

function Audiobook:_findCurrentPageSmilEntry()
    local parser = self._smil_parser
    local timing_data = self._smil_timing_data
    if not parser or not timing_data then return nil end

    local doc = self.ui and self.ui.document
    local cur_xp = doc and doc:getXPointer()
    local frag_idx = cur_xp and tonumber(cur_xp:match("DocFragment%[(%d+)%]"))
    local spine = parser._spine_hrefs or {}
    if not frag_idx or not spine[frag_idx] then return nil end

    -- Find the first timing entry whose content document matches the current
    -- spine document (or a later one, in case the current document has no narration).
    for si = frag_idx, #spine do
        for _, e in ipairs(timing_data) do
            if e.audio_path and self:_isSpineDoc(parser, si, e.text_doc) then
                return e
            end
        end
    end

    return nil
end

-- Auto-pause TTS when any KOReader menu or popup opens (setting
-- "pause_on_menu", default on: while you browse a menu you are not
-- following the audio). With the setting off, TTS keeps playing under
-- menus and only the highlight work pauses (see SyncController).
-- NOTE: ShowConfigMenu event is consumed by ReaderConfig before reaching us,
-- so onShowConfigMenu may never fire. The PlaybackBar handles its own
-- visibility via paintTo (checks for overlay widgets in the stack).
function Audiobook:_pauseOnMenu()
    return self:getSetting("pause_on_menu", true)
end

function Audiobook:onShowReaderMenu()
    if not self._init_ok then return end
    if not self:_pauseOnMenu() then return end
    self._reader_menu_open = true
    if self.sync_controller and self.sync_controller:isPlaying() then
        self._paused_by_menu = true
        self.sync_controller:pause()
    end
end

function Audiobook:onCloseReaderMenu()
    if not self._init_ok then return end
    self._reader_menu_open = false
    local paused_by_menu = self._paused_by_menu
    self._paused_by_menu = false
    local restart = self._wake_restart
    if restart then
        -- Suspend killed the audio process. The wake must start the sentence again.
        if restart.after_menu then restart.after_menu() end
    elseif paused_by_menu and self.sync_controller and self.sync_controller:isPaused() then
        self.sync_controller:resume()
    end
end

-- Also pause for the config/bottom menu
function Audiobook:onShowConfigMenu()
    if not self._init_ok then return end
    if not self:_pauseOnMenu() then return end
    if self.sync_controller and self.sync_controller:isPlaying() then
        self._paused_by_menu = true
        self.sync_controller:pause()
    end
end

function Audiobook:onCloseConfigMenu()
    if not self._init_ok then return end
    if self._paused_by_menu then
        self._paused_by_menu = false
        if self.sync_controller and self.sync_controller:isPaused() then
            self.sync_controller:resume()
        end
    end
end

-- ── Suspend / Resume (lid close, power button) ──────────────────────
-- On suspend we MUST kill all audio processes (gst-launch, piper) before
-- the kernel enters hardware sleep.  Merely freezing them with SIGSTOP
-- leaves them holding audio hardware resources, which can crash the
-- entire device on some Kobo models.
function Audiobook:onSuspend()
    self:_clearStartFailure()
    -- The paused-sleep timers stop at any sleep; only their own keeps the
    -- wake flag that sends the wake to the book page.
    local PausedSleep = package.loaded["audiobook_pausedsleep"]
    if PausedSleep then pcall(PausedSleep.onSuspend) end
    if bluetooth_withdrawn then
        local asked, only = pcall(self._onlyWithdrawnOnLeft, self) -- a sleep never fails for this
        bluetooth_withdrawn = asked and only
    end
    bluetooth_action = bluetooth_action + 1
    self._bt_suspended, bluetooth_asleep = true, self
    Audiobook._pending_aligned_start = nil
    self._audiobook_pending_start = nil
    self:_closeHeadphonePicker("suspend")
    if self._overlay_job and self.bt_manager and self.bt_manager:supportsAutoReadAlongBluetooth() then
        self:_cancelOverlayLoad("suspended")
    end
    self:_closeAudiobookStartNotice()
    -- The last wake may still owe a resume (its reconnect or the sentence
    -- restart is pending): audio is paused, but it was playing. Carry that over.
    local owed = self._bt_wake_request ~= nil or self._wake_restart ~= nil
    local tts_sentence = owed and (self._wake_restart and self._wake_restart.sentence or self._suspend_tts_sentence)
    self:dropWakeResume()
    self._wake_route, self._wake_readalong, self._suspend_readalong = nil, nil, nil
    self._paused_by_suspend = false
    self._media_was_playing, self._suspend_was_playing, self._suspend_tts_sentence = nil, nil, nil
    -- A rotation just before sleep paused text-to-speech and queued its resume.
    -- Sleep wins: drop the resume, and remember that audio was playing.
    local rotation = self:_cancelRotationResume()
    self:_cancelBluetoothWork()
    if self.session_recorder then
        pcall(function() self.session_recorder:stop() end)
    end
    if not self._init_ok then return end
    -- Android: Suspend fires when KOReader is merely sent to the background
    -- (home button, app switch, screen off).  There is no hardware sleep to
    -- protect against, and audiobook playback must keep going in the
    -- background like any media app.  Calls are handled via audio focus in
    -- MediaSessionHelper instead.
    if Device:isAndroid() then
        logger.warn("Audiobook: Android Suspend is lifecycle-only, keeping playback running")
        return
    end
    -- On the sleep path for one reason: no copy of an audio part may go on
    -- into sleep. The next Play starts it again.
    if self._part_copy then self:_cancelOverlayLoad("suspended") end
    -- The wake decides from this whether read-along must end (no headphones).
    if self:_readerSessionActive(self.ui and self.ui.document) then
        self._suspend_readalong = self.ui.document
    end
    -- Handle media playback suspend
    if self.media_sync and (self.media_sync:isPlaying() or self.media_sync:isPaused()) then
        self._media_was_playing = self.media_sync:isPlaying() or owed
        pcall(function()
            self.media_sync:pause()
            -- Save the narration position now: only a stop saved it, so a
            -- crash or power loss while asleep lost the whole session.
            -- Before the release and the radio power-off, in its own pcall:
            -- a failing save must not skip the release below.
            if self.media_sync.overlay_mode then
                local saved, err = pcall(self._saveCurrentAlignedProgress, self)
                if not saved then
                    logger.warn("Audiobook: Suspend — narration position not saved:", err)
                end
            end
            local engine = self.media_sync.media_engine
            if engine then engine:releasePausedPulse() end
        end)
        self._paused_by_suspend = true
        logger.warn("Audiobook: Suspend — paused media playback")
    -- Handle TTS read-along suspend
    elseif self.sync_controller and (self.sync_controller:isPlaying() or self.sync_controller:isPaused()) then
        local controller = self.sync_controller
        local document = self.ui and self.ui.document
        local same_session = tts_sentence and tts_sentence.controller == controller
            and tts_sentence.document == document and tts_sentence.generation == controller._chain_generation
        if not same_session then
            tts_sentence = {
                controller = controller,
                document = document,
                parsed = controller.parsed_data,
                generation = controller._chain_generation,
                index = controller.reading_sentence_idx,
                -- Where it is in the book, in case the page is laid out again.
                position = controller._sentencePosition
                    and controller:_sentencePosition(controller.reading_sentence_idx),
            }
        end
        self._suspend_tts_sentence = tts_sentence
        self._suspend_was_playing = controller:isPlaying() or rotation ~= nil or same_session
        pcall(function() self.tts_engine:forceKillAll() end)
        self.sync_controller.state = self.sync_controller.STATE.PAUSED
        self.sync_controller._user_paused = false
        if self.sync_controller.playback_bar then
            self.sync_controller.playback_bar:updatePlayState(false)
            if self.sync_controller._applyBarVisibility then
                self.sync_controller:_applyBarVisibility()
            end
        end
        self._paused_by_suspend = true
        logger.warn("Audiobook: Suspend — killed audio processes, will resume from sentence",
            tts_sentence.index)
    end
    self:_prepareBackgroundWake()
    -- After the audio is released, so PulseAudio drops its stream first.
    self:_giveListBluetoothBack()
    self:_powerOffBluetoothForSleep()
    self:_handBluetoothOnToWake()
    -- On the charger the sleep leaves Bluetooth on. A canceled On doesn't.
    if bluetooth_withdrawn and not self._bt_off_failed_for_sleep then
        if bluetoothAdapterPresent() then self:giveBluetoothBack() else self:_turnBluetoothOffLater() end
    end
end

--- Background Bluetooth wake trial: what must wait for the wake's driver write
--- is told so before the sleep, as Wi-Fi's worker for the wake starts before
--- this plugin hears of it.
function Audiobook:_prepareBackgroundWake()
    if self:getSetting("bt_background_wake_trial") ~= true then return end
    local bt = self.bt_manager
    if not (bt and bt:supportsAutoReadAlongBluetooth()) then return end
    if not wakeWrite() then
        local loaded, trial = pcall(dofile, PLUGIN_PATH .. "wakewrite.lua")
        if not loaded then
            logger.warn("Audiobook: Background Bluetooth wake trial not loaded:", trial)
            return
        end
        package.loaded["audiobook_wakewrite"] = trial
    end
    wakeWrite().prepare(bt)
end

--- Is a device connected, with audio or without? Asked anew: listAudioDevices may answer from up to 5 seconds ago, and
--- when BlueZ doesn't answer it says that there is none. Here no answer counts as connected.
local function deviceMayBeConnected()
    local answer = askBlueZ(700, "/ org.freedesktop.DBus.ObjectManager.GetManagedObjects")
    return not answer:find("method return", 1, true) or answer:find('"Connected"%s+variant%s+boolean true') ~= nil
end

--- Bluetooth goes off by itself, because whoever turned it on gave up. Never while headphones are ready or
--- narration plays: only Off by hand and sleep may do that. Then it is kept on, also once they have no route for a
--- moment. Returns false when it could not go off.
function Audiobook:giveBluetoothBack()
    local owner = self._bt_closed and bluetooth_window or self
    local bt, media, speech = owner.bt_manager, owner.media_sync, owner.sync_controller
    if (media and media:isPlaying()) or (speech and speech:isPlaying()) or next(bt:readAlongPulseRoutes()) then
        self:keepBluetoothOn(nil, true) -- an open Choose a device still decides for itself
        return true
    end
    local off = bt:powerOff()
    logger.warn("Audiobook: Bluetooth off again, nobody waits for it:", off and "ok" or "failed")
    UIManager:broadcastEvent(require("ui/event"):new("FernBluetoothPowerChanged", owner))
    return off
end

--- A scan, or the last request of this window's list, was given up. If an Off by hand still holds and the window that
--- is open now doesn't ask for Bluetooth, it goes off again. `for_list`: Choose a device was canceled, no Off is needed.
--- `late`: the look of _turnBluetoothOffLater, also during a sleep and after a canceled On that a sleep followed.
function Audiobook:bluetoothGivenUp(for_list, late)
    local off = bluetooth_hold_origin == "off"
    if not (for_list or off and (late or not bluetooth_asleep) or late and bluetooth_withdrawn) then return end
    if self:bluetoothKeptOn() then return end
    if not bluetoothAdapterPresent() then
        if not (for_list or late) then self:_turnBluetoothOffLater() end
        return
    end
    local network = package.loaded["ui/network/manager"]
    local quiet = type(network) == "table" and network.quietWifi
    local owner = self._bt_closed and bluetooth_window or self
    if for_list and deviceMayBeConnected() then return self:keepBluetoothOn() end
    -- Wi-Fi's worker decides at its end. Whoever asks until then waits in its list again.
    if quiet and quiet.bluetooth then
        -- The list's own turn-on, unless a scan that still runs shares it.
        if for_list and quiet.bluetooth.pending and not owner._bt_scan then quiet.bluetooth.pending.on = nil end
        return quiet:joinBluetoothPower(owner.bt_manager)
    end
    if owner._bt_scan then return end -- a newer one asks half a second after its tap
    for _, request in ipairs(owner.bt_manager._readalong_power or {}) do
        if request.active() then return end
    end
    -- One that failed leaves a canceled On to the sleep that follows, or the wake would turn Bluetooth on for it.
    if self:giveBluetoothBack() and late then bluetooth_withdrawn = false end
    if for_list then bluetooth_kept_on = bluetoothAdapterPresent() end -- as after a pick
    if owner._bt_refresh_settings then owner:_bt_refresh_settings() end
end

--- Without the system PulseAudio, btmanager:powerOff takes its generic path,
--- which stops bluetoothd. Turn the radio off here as the installed btmanager's
--- Libra Colour path does: one write of 0 to /dev/wmtBluetooth, then at most
--- 1.5 s for hci0 to go. bluetoothd keeps running.
local function powerOffWmtBluetooth()
    if not bluetoothAdapterPresent() then return true end
    if os.execute("test -c /dev/wmtBluetooth") ~= 0 then return false end
    local util = require("ffi/util")
    if not util.writeToSysfs("0", "/dev/wmtBluetooth") then return false end
    for attempt = 1, 4 do
        if not bluetoothAdapterPresent() then return true end
        if attempt < 4 then util.usleep(500000) end
    end
    return false
end

--- Its counterpart at wake: the write of 1 that btmanager:powerOn starts with.
local function powerOnWmtBluetooth()
    if not finishWakeWrite("Bluetooth on") then return false end
    if bluetoothAdapterPresent() then return true end
    if os.execute("test -c /dev/wmtBluetooth") ~= 0 then return false end
    return require("ffi/util").writeToSysfs("1", "/dev/wmtBluetooth") == true
end

--- Release the headset's button node, then turn the radio off. Returns whether
--- it went off and how: "native" through btmanager, "direct" without PulseAudio.
function Audiobook:_powerOffRadio()
    -- The headset's button node goes away with the radio. Close it now so the
    -- node the wake reconnect creates is opened afresh.
    if BtMediaControl and BtMediaControl.releaseDevice then pcall(BtMediaControl.releaseDevice) end
    bluetooth_kept_on = false
    local bt = self.bt_manager
    if bt.hasNativePulse and bt:hasNativePulse() then
        local ok, off = pcall(bt.powerOff, bt)
        return ok and off == true, "native"
    end
    if not finishWakeWrite("Bluetooth off") then return false, "direct" end
    local ok, off = pcall(powerOffWmtBluetooth)
    return ok and off == true, "direct"
end

--- A kernel sleep leaves a linked headset dead while BlueZ still reports it
--- connected and PulseAudio still lists its sink, so the wake reconnect and
--- Play accept a route that carries no audio. Worse, the driver's own suspend
--- hook switches the Bluetooth function off while hci0 stays registered, and
--- the next Bluetooth traffic (Play on wake, or Kobo Home's start-up commands
--- after an exit) can crash the radio firmware and, with Wi-Fi on, wedge Wi-Fi
--- until a restart. So sleep with the radio off whenever it is up, whatever
--- the read-along settings: one driver write turns the function off and
--- unregisters hci0 together. The wake turns it back on (onResume). While
--- charging, MTK Kobos skip the kernel sleep and the link survives, so the
--- radio stays on. Returns true when the radio went off.
function Audiobook:_powerOffBluetoothForSleep()
    local bt = self.bt_manager
    if not (bt and bt:supportsAutoReadAlongBluetooth()) or self._bt_closed then
        return false
    end
    -- A driver write that could not even be stopped: as after a failed power-off,
    -- the next wake tries again, and until then the kernel does not sleep.
    if not finishWakeWrite("sleep") then
        self._bt_restore_pending = nil
        self._bt_off_failed_for_sleep = bt.hasNativePulse and bt:hasNativePulse() and "native" or "direct"
        logger.warn("Audiobook: Suspend — Bluetooth off for sleep: failed, its driver write hangs")
        return false
    end
    -- A sleep before the last wake's power-on finished: the radio is still
    -- off, so the next wake turns it on instead.
    local restore = self._bt_restore_pending
    self._bt_restore_pending = nil
    if restore and not (bluetoothAdapterPresent() or bt:isPowered()) then
        self._bt_off_for_sleep = restore
        return false
    end
    local powerd = Device.powerd
    if Device.isMTK and Device:isMTK() and powerd and powerd.isCharging and powerd:isCharging() then
        return false
    end
    -- hci0 decides: a slow bluetoothd must not read as a radio that is off.
    if not (bluetoothAdapterPresent() or bt:isPowered()) then return false end
    local off, how = self:_powerOffRadio()
    if how == "direct" then
        logger.warn("Audiobook: Suspend — Bluetooth off for sleep:", off and "ok" or "failed", "(no PulseAudio)")
    else
        logger.warn("Audiobook: Suspend — Bluetooth off for sleep:", off and "ok" or "failed")
    end
    -- The wake turns a radio that went off back on, and retries a failed one.
    if off then
        self._bt_off_for_sleep, self._bt_off_failed_for_sleep = how, nil
    else
        self._bt_off_failed_for_sleep = how
    end
    return off
end

--- Sleep could not turn the radio off, so the kernel's suspend hook may have
--- switched the Bluetooth function off behind hci0: the state in which the next
--- Bluetooth traffic crashed the radio firmware. Before anything talks to the
--- radio, turn it off once more (at most 1.5 s). Returns how it is off, or nil
--- when it is still up.
function Audiobook:_retryBluetoothOffAtWake(how)
    if not (bluetoothAdapterPresent() or self.bt_manager:isPowered()) then
        logger.warn("Audiobook: wake — Bluetooth off for sleep finished late")
        return how
    end
    local off
    off, how = self:_powerOffRadio()
    if off then
        logger.warn("Audiobook: wake — Bluetooth off for sleep on the second try: ok")
        return how
    end
    logger.warn("Audiobook: wake — Bluetooth could not be turned off after a failed sleep power-off;"
        .. " no reconnect and no resume")
    return nil
end

--- Turning Bluetooth on holds the UI (about 0.7 s on a Libra Colour). When
--- the other work of a wake outlasts the timer in front of it, KOReader runs
--- the timer before it draws. So until the page or Home is drawn, a power-on
--- waits; then it starts at once. Only the order changes: the request is
--- there from the start, for the status bar and for whoever withdraws it.
function Audiobook:_drawWakeBeforeBluetooth()
    local bt = self.bt_manager
    if self._wake_undrawn or not bt.powerOnReadAlong then return end
    local waiting, own = {}, rawget(bt, "powerOnReadAlong")
    self._wake_undrawn = waiting
    bt.powerOnReadAlong = function(manager, active, done)
        waiting[#waiting + 1] = function() manager:powerOnReadAlong(active, done) end
    end
    UIManager:tickAfterNext(function()
        self._wake_undrawn, bt.powerOnReadAlong = nil, own
        for _, start in ipairs(waiting) do start() end
    end)
end

--- The radio went off for sleep and no wake reconnect will turn it on: turn
--- it back on as it was, without connecting a headset. The driver write holds
--- the UI (0.7 s) while hci0 registers, so the wake screen draws first. A
--- newer sleep, Bluetooth turned off by hand, a new headset choice or closing
--- the reader withdraws it; a Disconnect's hold does not. A newer sleep
--- before it finishes leaves it to the next wake. background: wakewrite.lua,
--- which then has the driver write.
function Audiobook:_restoreBluetoothAfterSleep(how, background)
    local bt = self.bt_manager
    local action = bluetooth_action
    self._bt_restore_pending = how
    bluetooth_restore = { action = action, how = how }
    local function current()
        return not self._bt_closed and not self._bt_suspended and bluetooth_action == action
    end
    local function done(powered)
        self._bt_restore_pending, bluetooth_restore = nil, nil
        if self._bt_refresh_settings then self:_bt_refresh_settings(true) end
        logger.warn("Audiobook: wake — Bluetooth back on after sleep:", powered and "ok" or "failed")
    end
    local function start()
        if not current() then return end
        if how == "direct" then
            if background and background.finish("Bluetooth on") and not bluetoothAdapterPresent()
                    and os.execute("test -c /dev/wmtBluetooth") == 0 and background.start(done) then
                return
            end
            local ok, on = pcall(powerOnWmtBluetooth)
            done(ok and on)
        elseif bt.powerOnReadAlong and background then
            background.during(bt, function() bt:powerOnReadAlong(current, done) end)
        elseif bt.powerOnReadAlong then
            bt:powerOnReadAlong(current, done)
        end
    end
    UIManager:scheduleIn(0.5, function()
        local undrawn = self._wake_undrawn
        if undrawn then undrawn[#undrawn + 1] = start else start() end
    end)
end

--- Unplugged while asleep. Sleep left the radio on because the device was
--- charging, but stock goes back to sleep after an unplug without a new
--- Suspend event, and this time the kernel sleeps. Turn the radio off now,
--- before that sleep. Never consumes the event.
function Audiobook:onNotCharging()
    if not (self._bt_suspended and self._init_ok) or Device:isAndroid() then return end
    self:_powerOffBluetoothForSleep()
end

-- The Kobo can retry suspend on battery without sending another event when
-- the charging state changes. This check runs before it arms kernel sleep.
function Audiobook:onFernPrepareBluetoothSleep(radio)
    if not (self._bt_suspended and self._init_ok) then return end
    radio.handled = true
    if not finishWakeWrite("sleep") then radio.blocked = true end
    if not bluetoothAdapterPresent() then return end
    self:_powerOffBluetoothForSleep()
    if bluetoothAdapterPresent() then radio.blocked = true end
end

--- Cancel what a rotation queued: the resume of a paused read-aloud
--- (returned) and the narration highlight resync.
function Audiobook:_cancelRotationResume()
    local resync = self._rotation_resync
    if resync then
        self._rotation_resync = nil
        if UIManager and UIManager.unschedule then UIManager:unschedule(resync) end
    end
    local pending = self._rotation_resume
    if not pending then return nil end
    self._rotation_resume = nil
    if UIManager and UIManager.unschedule then UIManager:unschedule(pending.run) end
    return pending
end

--- Wake without the headphones: they did not come back after sleep, so
--- read-along ends.
--- The position is saved and the playback controls close. A Play, a stop, a
--- book change or a newer sleep since the wake leaves the session alone.
function Audiobook:_endReadAlongAfterWake()
    local document = self._wake_readalong
    self._wake_readalong = nil
    if not document or self._bt_closed or self._bt_suspended then return false end
    if (self.ui and self.ui.document) ~= document or not self:_readerSessionActive(document) then
        return false
    end
    if self.media_sync:isPlaying() then return false end
    self._paused_by_suspend = false
    self._media_was_playing, self._suspend_was_playing, self._suspend_tts_sentence = nil, nil, nil
    logger.warn("Audiobook: wake without headphones, read-along off")
    self:stopReadAlong({ drop_chrome = true })
    local W = fernModule("Window")
    if W then
        W.question{ title = _("Read-along is off"), consequence = _("No audio device connected."),
            cancel = { label = _("Close") }, primary = W.primary(_("Choose a device"), function()
                if self.ui and self.ui.document == document then self:openHeadphonePicker() end
            end) }
        return true
    end
    UIManager:show(InfoMessage:new{
        text = _("No audio device connected. Read-along is off."),
        timeout = 3,
    })
    return true
end

function Audiobook:onResume()
    -- Read here, once: a change of the switch leaves a power-on that runs alone.
    local background = self._init_ok and self.bt_manager
        and self:getSetting("bt_background_wake_trial") == true and wakeWrite() or nil
    local was_suspended = self._bt_suspended
    self._bt_suspended, bluetooth_asleep = nil, nil
    local readalong = self._suspend_readalong
    self._suspend_readalong = nil
    local radio_off_for_sleep = self._bt_off_for_sleep
    local radio_off_failed = self._bt_off_failed_for_sleep
    self._bt_off_for_sleep, self._bt_off_failed_for_sleep = nil, nil
    if self.bt_manager then self.bt_manager:clearAudioDeviceCache() end
    if self._init_ok and self.bt_manager and self.bt_manager:supportsAutoReadAlongBluetooth() then
        if radio_off_failed then
            radio_off_for_sleep = self:_retryBluetoothOffAtWake(radio_off_failed)
            if not radio_off_for_sleep then
                self._paused_by_suspend = false
                return
            end
        end
        if radio_off_for_sleep then bluetooth_sleep = {} end
        -- Only a canceled On had turned it on. If the sleep had nothing to turn off, the adapter can still come: the next
        -- sleep then knows it too.
        if bluetooth_withdrawn and radio_off_for_sleep then bluetooth_withdrawn, radio_off_for_sleep = false, nil end
        if was_suspended and self._bt_refresh_settings then self:_bt_refresh_settings(true) end
        if not self:allowReadAlongBluetooth() then
            -- Bluetooth turned off by hand stays off. A Disconnect left the radio
            -- on, so it comes back on, still without a headset.
            if radio_off_for_sleep and bluetooth_hold_origin == "disconnect" then
                self:_drawWakeBeforeBluetooth()
                self:_restoreBluetoothAfterSleep(radio_off_for_sleep, background)
            elseif bluetooth_hold_origin == "off" then
                self:_turnBluetoothOffLater() -- the sleep can have ended a turn-on, of Wi-Fi's worker too
            end
            self._paused_by_suspend = false
            return
        end
        self:_drawWakeBeforeBluetooth()
        -- Without PulseAudio, btmanager can't power this radio on: the driver
        -- write does, and the wake reconnect below finds no route.
        if radio_off_for_sleep == "direct" then
            self:_restoreBluetoothAfterSleep("direct", background)
            radio_off_for_sleep = nil
        end
        if self.bt_manager:autoReadAlongBluetoothEnabled(self) then
            if self._bt_wake_request then return end
            local resume = self._paused_by_suspend and (self._media_was_playing or self._suspend_was_playing)
            self._paused_by_suspend = false
            local request = resume and {} or nil
            self._bt_wake_request = request
            -- Only the power-on of this wake's own reconnect writes in the background.
            local function armBackground()
                local bt = self.bt_manager
                local reconnect = background and bt._restore_request
                if reconnect then background.arm(bt, function() return bt._restore_request == reconnect end) end
            end
            -- With no saved headset, no audio to resume and no read-along,
            -- there is no route to wait for: a request without a callback
            -- finishes at once.
            if not (request or readalong or type(self:getSetting("bt_device_addr")) == "string") then
                logger.warn("Audiobook: wake Bluetooth route not checked: no saved headset")
                self.bt_manager:restoreReadAlongBluetooth(self, nil, nil, true)
                armBackground()
                return
            end
            local wake = {}
            local slept, addr = bluetooth_sleep, self:getSetting("bt_device_addr")
            self._wake_route, self._wake_readalong = wake, readalong
            self.bt_manager:restoreReadAlongBluetooth(self, function(ok, reason, in_use_elsewhere)
                if self._wake_route ~= wake then return end
                self._wake_route = nil
                -- A successful wake reconnect is otherwise silent in the log.
                logger.warn("Audiobook: wake Bluetooth route", ok and "ok"
                    or in_use_elsewhere and "left alone: headphones in use elsewhere" or "failed", reason or "")
                if ok then
                    if slept then slept.restored = addr end
                    self._wake_readalong = nil
                    if request and self._bt_wake_request == request then
                        self:_resumeAfterSuspend(request)
                    end
                    self:_rescanMediaButtonsAfterWake()
                    return
                end
                if request and self._bt_wake_request == request then self._bt_wake_request = nil end
                -- AirPods in use on another device end read-along as an unreachable
                -- headset does (the maintainer's choice); Play takes them later.
                self:_endReadAlongAfterWake()
            end, nil, true)
            armBackground()
            return
        end
        -- Without the wake reconnect, turn the radio back on if sleep turned it
        -- off; no headset is connected for the user.
        if radio_off_for_sleep then self:_restoreBluetoothAfterSleep(radio_off_for_sleep, background) end
        -- Then check the route once. A radio that stayed on through sleep can
        -- still pass a stale route.
        if readalong then
            local addr = self:getSetting("bt_device_addr")
            addr = type(addr) == "string" and addr or nil
            local checked, sink = pcall(self.bt_manager.readAlongPulseSink, self.bt_manager, addr, addr ~= nil)
            if checked and not sink then
                self._wake_readalong = readalong
                if self:_endReadAlongAfterWake() then return end
            end
        end
    end
    if not self._init_ok then return end
    if not self._paused_by_suspend then return end
    self._paused_by_suspend = false
    self:_resumeAfterSuspend()
end

--- The headset's button node is new after a radio cycle; listen to it once
--- it appears, as a manual connect does.
function Audiobook:_rescanMediaButtonsAfterWake()
    if not (BtMediaControl and BtMediaControl.rescan and BtMediaControl._plugin) then return end
    local action = self:currentReadAlongBluetoothAction()
    UIManager:scheduleIn(2, function()
        if not self:allowReadAlongBluetooth(action) or not BtMediaControl._plugin then return end
        pcall(BtMediaControl.rescan)
    end)
end

function Audiobook:_resumeAfterSuspend(request)

    -- Resume media playback
    if self.media_sync and self._media_was_playing then
        self._bt_wake_request = nil
        self._media_was_playing = nil
        pcall(function() self.media_sync:resume(true) end)
        logger.warn("Audiobook: Resume — requested media playback")
        return
    end

    -- Resume TTS read-along
    local sentence = self._suspend_tts_sentence
    local was_playing = self._suspend_was_playing
    self._suspend_tts_sentence = nil
    self._suspend_was_playing = nil

    if was_playing and sentence and sentence.index and sentence.parsed then
        local controller = sentence.controller
        local restart = { sentence = sentence }
        self._wake_restart = restart
        local function restartSentence()
            if self._wake_restart ~= restart then return end
            if (request and self._bt_wake_request ~= request)
                    or self.sync_controller ~= controller or not controller.parsed_data
                    or controller._chain_generation ~= sentence.generation
                    or (self.ui and self.ui.document) ~= sentence.document then
                self._wake_restart = nil
                if request and self._bt_wake_request == request then self._bt_wake_request = nil end
                return
            end
            if self._reader_menu_open then
                restart.after_menu = restartSentence
                return
            end
            -- Native menus can open and close without sending reader menu events.
            local bar = controller.playback_bar
            if bar and bar._isOverlayActive and self:_pauseOnMenu() and bar:_isOverlayActive() then
                UIManager:scheduleIn(0.3, restartSentence)
                return
            end
            self._wake_restart = nil
            if request then self._bt_wake_request = nil end
            local sentence_idx = sentence.index
            if controller.parsed_data ~= sentence.parsed then
                sentence_idx = controller:_findRelayoutSentence(sentence.position)
                if not sentence_idx then return end
            end
            controller._highest_dispatched_idx = nil
            controller.reading_sentence_idx = sentence_idx - 1
            controller.state = controller.STATE.PLAYING
            if bar then
                bar:updatePlayState(true)
            end
            if self.tts_engine and self.tts_engine.backend == self.tts_engine.BACKENDS.PIPER then
                controller._piper_warmed_up = false
            end
            logger.warn("Audiobook: Resume — restarting from sentence", sentence_idx)
            controller:readNextSentence()
        end
        UIManager:scheduleIn(1.5, restartSentence)
    else
        if request then self._bt_wake_request = nil end
        if self.sync_controller and self.sync_controller._applyBarVisibility then
            self.sync_controller:_applyBarVisibility()
        end
    end
end

--- "Player opens as" (R79): "bottom", "minified", "none" or "last".
function Audiobook:_playerOpensAs()
    local mode = self:getSetting("player_opens_as", "bottom")
    if mode ~= "minified" and mode ~= "none" and mode ~= "last" then mode = "bottom" end
    return mode
end

function Audiobook:_noPlayer()
    return self:_playerOpensAs() == "none"
end

--- "Keep player space" (R79): read-along books keep the minified player's
--- strip from their first layout (the locked inset below), so Play and Stop
--- never change the margins. No effect with No player.
function Audiobook:_keepsPlayerSpace()
    return self:getSetting("keep_player_space", false) == true and not self:_noPlayer()
end

function Audiobook:_shouldLockKoreaderMargins()
    -- No player: the page stays full, whatever locked the strip before
    -- (the older "Lock Fern page margins" with "Keep the player" included).
    if self:_noPlayer() then return false end
    if self:_keepsPlayerSpace() then return true end
    return self:getSetting("lock_koreader_page_margins", false)
        and self:getSetting("keep_media_overlay_bar", false)
end

--- A read-along session's player in this book, else nil.
function Audiobook:_narrationPlayer()
    local ms = self.media_sync
    local bar = ms and ms.overlay_mode and ms.playback_bar
    if not (bar and bar.visible and not bar.tts_mode and bar.expand) then return nil end
    if ms.state ~= "playing" and ms.state ~= "paused" then return nil end
    return bar
end

--- Open the bottom player over the page: the menu's Open
--- the player, the way back from No player.
function Audiobook:openNarrationPlayer()
    local bar = self:_narrationPlayer()
    if not bar then return false end
    return bar:expand()
end

--- "Player opens as" changed: show the new form now if narration runs.
function Audiobook:_applyPlayerOpensAs(was_kept)
    local bar = self:_narrationPlayer()
    if bar and bar.applyOpenForm then
        local mode = self:_playerOpensAs()
        if mode ~= "last" then pcall(bar.applyOpenForm, bar, mode) end
        -- Shown again from No player: reserve the strip as a Play does.
        if mode ~= "none" and self.media_sync then
            pcall(self.media_sync._reserveMiniBarSpace, self.media_sync)
        end
    end
    if self:_noPlayer() then self:_givePageBackForNoPlayer() end
    self:_applyPlayerSpaceChange(was_kept)
end

--- No player chosen in an open book: the page is full again now, in one
--- layout, whether narration runs or not (the locked inset or this
--- session's strip). Narration keeps playing; its cue is followed into the
--- new layout, as after a rotation. The text-to-speech bar keeps its strip.
function Audiobook:_givePageBackForNoPlayer()
    local ui = self.ui
    if not (ui and ui.document and ui.rolling) then return false end
    local sc = self.sync_controller
    if sc and sc.playback_bar and sc.playback_bar.visible then return false end
    local ms = self.media_sync
    local ds = ui.doc_settings
    local locked = ds and ds:readSetting("audiobook_overlay_margin_locked")
    if not (locked or self._audiobook_chrome_margins_applied or (ms and ms._bar_space_reserved)) then
        return false
    end
    local narrating = self:_narrationPlayer() ~= nil
    local tp = ui.typeset
    if locked then
        local orig = self:_lockedOriginalBottom(ds)
        if orig and ms and ms._persistBottomMargin then
            ms:_persistBottomMargin(orig)
        elseif orig and tp and tp.unscaled_margins then
            tp.unscaled_margins[4] = orig
            ds:saveSetting("copt_b_page_margin", orig)
        end
        self:_clearLockedMarginMarks(ds)
    end
    self._audiobook_chrome_margins_applied = false
    if ms then
        ms._bar_space_reserved = false
        ms._reserved_mini_bar_h = nil
    end
    -- Android lays out again only at the next open (a live layout there can
    -- freeze the app); the margin above is already saved for it.
    if Device:isAndroid() or not (tp and tp.unscaled_margins) then return true end
    local Event = require("ui/event")
    local keep_xp
    if not narrating and ui.document.getXPointer then
        pcall(function() keep_xp = ui.document:getXPointer() end)
    end
    ui:handleEvent(Event:new("SetPageMargins", tp.unscaled_margins))
    UIManager:scheduleIn(0.5, function()
        if not (self.ui == ui and ui.document and ui.rolling) then return end
        if narrating and self.media_sync == ms and ms.resyncAfterRelayout then
            pcall(ms.resyncAfterRelayout, ms)
        elseif keep_xp then
            pcall(function() ui:handleEvent(Event:new("GotoXPointer", keep_xp)) end)
        end
    end)
    dlog("overlay-margin", "no-player-full-page", "bottom", tp.unscaled_margins[4], "narrating", narrating)
    return true
end

--- "Keep player space" (or No player) changed in an open read-along book.
--- On: the strip now, in one layout the user asked for; the next opens
--- start with it. Off: the book's own margin back now, in one layout; while
--- narration runs, Stop writes it back for the next open instead (no layout
--- under the player, as the margin lock's own switch does).
function Audiobook:_applyPlayerSpaceChange(was_kept)
    local now = self:_keepsPlayerSpace()
    if now == (was_kept and true or false) then return end
    local ui = self.ui
    if not (ui and ui.document and ui.rolling and ui.doc_settings) then return end
    local smil = false
    pcall(function() smil = self:_hasMediaOverlays() end)
    if not smil then return end
    if now then
        self:onDocSettingsLoad(ui.doc_settings, ui.document)
        local needed = tonumber(ui.doc_settings:readSetting("copt_b_page_margin"))
        local tp = ui.typeset
        local m = tp and tp.unscaled_margins
        if needed and m and (math.abs((tonumber(m[4]) or 0) - needed) > 1
                or self._audiobook_chrome_margins_applied) then
            local Event = require("ui/event")
            ui:handleEvent(Event:new("SetPageMargins", { m[1], m[2], m[3], needed }))
        end
        self._audiobook_chrome_margins_applied = true
        if self.media_sync then self.media_sync._bar_space_reserved = true end
    elseif not self:_narrationPlayer() and self.media_sync then
        local locked = ui.doc_settings:readSetting("audiobook_overlay_margin_locked")
        pcall(self.media_sync._releaseMiniBarSpace, self.media_sync)
        -- The release writes the book's margin for the next open; show it now.
        local tp = ui.typeset
        if locked and tp and tp.unscaled_margins and not Device:isAndroid() then
            local Event = require("ui/event")
            ui:handleEvent(Event:new("SetPageMargins", tp.unscaled_margins))
        end
    end
end

function Audiobook:_audiobookMiniBarPixelHeight()
    local ms = self.media_sync
    if ms and ms.playback_bar and ms._miniBarPixelHeight then
        return ms:_miniBarPixelHeight()
    end
    local sc = self.sync_controller
    local bar = sc and sc.playback_bar
    local bar_h = bar and tonumber(bar._mini_height)
    if bar_h and bar_h > 0 then return bar_h end
    local screen = Device and Device.screen
    if screen then return screen:scaleBySize(44) end
    return 44
end

function Audiobook:_audiobookChromeExtraUnscaled()
    local ms = self.media_sync
    if ms and ms._overlayBarExtraUnscaled then
        return ms:_overlayBarExtraUnscaled(self:_audiobookMiniBarPixelHeight())
    end
    return self:_defaultOverlayBottomUnscaled() - 2
end

function Audiobook:_defaultOverlayBottomUnscaled()
    local extra = 44
    local ms = self.media_sync
    if ms and ms._overlayBarExtraUnscaled then
        extra = ms:_overlayBarExtraUnscaled(self:_audiobookMiniBarPixelHeight())
    else
        local screen = Device and Device.screen
        if screen then
            local bar_h = screen:scaleBySize(44)
            if screen.unscaleBySize then
                extra = screen:unscaleBySize(bar_h)
            end
        end
    end
    return extra + 2
end

--- One bottom inset shared by TTS and Storyteller. Prefer the value already
--- written into the book sidecar so switching modes cannot change layout.
function Audiobook:_audiobookChromeInsetUnscaled()
    local ds = self.ui and self.ui.doc_settings
    local saved = ds and tonumber(ds:readSetting("audiobook_overlay_bottom"))
    if saved and saved > 0 then return saved end
    return self:_defaultOverlayBottomUnscaled()
end

function Audiobook:_currentUnscaledBottomMargin()
    local tp = self.ui and self.ui.typeset
    if tp and tp.unscaled_margins and tp.unscaled_margins[4] ~= nil then
        return tonumber(tp.unscaled_margins[4])
    end
    local ds = self.ui and self.ui.doc_settings
    if ds then
        local copt = tonumber(ds:readSetting("copt_b_page_margin"))
        if copt then return copt end
    end
    local cfg = self.ui and self.ui.document and self.ui.document.configurable
    return cfg and tonumber(cfg.b_page_margin) or nil
end

--- Persist / reuse the chrome inset. Returns true only when CRE live margins
--- were changed (caller may wait for reflow). TTS and Storyteller both call
--- this so a mode switch never restacks bar height on an already-locked page.
function Audiobook:_ensureAudiobookChromeMargins()
    if not (self.ui and self.ui.rolling) then return false end
    local needed = self:_audiobookChromeInsetUnscaled()
    if not needed or needed <= 0 then return false end
    local current = tonumber(self:_currentUnscaledBottomMargin()) or 0
    local already = self._audiobook_chrome_margins_applied
        or math.abs(current - needed) <= 1

    local ds = self.ui.doc_settings
    local locked = ds and ds:readSetting("audiobook_overlay_margin_locked")
    local saved = ds and tonumber(ds:readSetting("audiobook_overlay_bottom"))
    local smil = false
    pcall(function() smil = self:_hasMediaOverlays() end)
    -- Storyteller (and any book that already typeset with the chrome inset)
    -- must not call SetPageMargins. TTS-only books without a sidecar inset
    -- still reserve once in the session.
    local use_locked_inset = self:_shouldLockKoreaderMargins()
        and (already or locked or (saved and saved > 0) or smil)

    if use_locked_inset then
        if ds and not already and (smil or locked or (saved and saved > 0)) then
            local orig = ds:readSetting("audiobook_overlay_orig_bottom")
            if orig == nil and math.abs(current - needed) > 1 then
                ds:saveSetting("audiobook_overlay_orig_bottom", current)
            end
            ds:saveSetting("audiobook_overlay_margin_locked", true)
            if self.media_sync and self.media_sync._persistBottomMargin then
                self.media_sync:_persistBottomMargin(needed, true)
            end
            dlog("overlay-margin", "ensure-persist", "needed", needed, "was", current)
        end
        self._audiobook_chrome_margins_applied = true
        return false
    end

    if already then
        self._audiobook_chrome_margins_applied = true
        return false
    end

    return self:_applyAudiobookChromeMarginsLive()
end

function Audiobook:_applyAudiobookChromeMarginsLive()
    local ui = self.ui
    local tp = ui and ui.typeset
    if not (tp and tp.unscaled_margins and ui.document and ui.document.setPageMargins) then
        return false
    end
    local Event = require("ui/event")
    local screen = Device.screen
    local m = tp.unscaled_margins
    local bar_h = self:_audiobookMiniBarPixelHeight()
    local ms = self.media_sync
    local bottom = screen:scaleBySize(m[4]) + bar_h
    local reclaim = ms and ms._footerReclaimsHeight and ms:_footerReclaimsHeight()
    local above = ms and ms._miniBarAboveFooter and ms:_miniBarAboveFooter()
    if not reclaim or above then
        local fh = 0
        if ms and ms._readerFooterHeight then
            fh = ms:_readerFooterHeight() or 0
        end
        bottom = bottom + fh
    end
    local ok = pcall(ui.document.setPageMargins, ui.document,
        screen:scaleBySize(m[1]), screen:scaleBySize(m[2]),
        screen:scaleBySize(m[3]), bottom)
    if ok then
        self._audiobook_chrome_margins_applied = true
        ui:handleEvent(Event:new("UpdatePos"))
        dlog("overlay-margin", "live-set", "bottom_px", bottom, "bar_h", bar_h)
        return true
    end
    return false
end

function Audiobook:_releaseAudiobookChromeMargins()
    -- Locked inset stays for TTS and Storyteller; restoring 15 px is the reflow.
    if self:_shouldLockKoreaderMargins() then return end
    if not self._audiobook_chrome_margins_applied then
        local ds = self.ui and self.ui.doc_settings
        if not (ds and ds:readSetting("audiobook_overlay_margin_locked")) then
            return
        end
    end
    self._audiobook_chrome_margins_applied = false
    local ui = self.ui
    if not ui then return end
    local ds = ui.doc_settings
    local orig = ds and self:_lockedOriginalBottom(ds)
    if orig ~= nil and self.media_sync and self.media_sync._persistBottomMargin then
        self.media_sync:_persistBottomMargin(orig)
        if ds then
            self:_clearLockedMarginMarks(ds)
            pcall(function() ds:flush() end)
        end
        dlog("overlay-margin", "restored-settings", orig)
        return
    end
    -- The live inset never reached the saved settings, so a closing book has
    -- nothing to restore. Re-typesetting it would also restart ReaderRolling's
    -- partial-rerendering timer after its CloseDocument tore it down: the timer
    -- outlives the document and crashes the next book (readerrolling.lua:1758).
    if self._document_closing or not ui.document then
        dlog("overlay-margin", "skip-live-restore-on-close")
        return
    end
    local tp = ui.typeset
    if tp and tp.unscaled_margins then
        local Event = require("ui/event")
        -- Restoring the user margins re-typesets the page.  ReaderRolling
        -- usually re-anchors to the page being read, but its xpointer can be
        -- stale when something navigated the document directly (page peek,
        -- rotation remap, TOC jump), and then the view settles on an earlier
        -- page (the session start).  Capture the page before the reflow and
        -- put it back once the new layout has settled.
        local keep_xp
        if ui.rolling and ui.document and ui.document.getXPointer then
            pcall(function() keep_xp = ui.document:getXPointer() end)
        end
        ui:handleEvent(Event:new("SetPageMargins", tp.unscaled_margins))
        if keep_xp and ui.rolling and not (Device and Device.isAndroid and Device:isAndroid()) then
            UIManager:scheduleIn(0.3, function()
                if not (ui and ui.rolling and ui.document) then return end
                pcall(function()
                    ui:handleEvent(Event:new("GotoXPointer", keep_xp))
                end)
            end)
        end
        dlog("overlay-margin", "restored-live")
    end
end

function Audiobook:_docWantsLockedOverlayMargins(config, document)
    if not self:_shouldLockKoreaderMargins() then return false end
    if not config then return false end
    -- copt_b_page_margin is a CRE (rolling) setting; fixed-layout documents
    -- never read it, and aligned overlay books are EPUB anyway.
    local path = document and (document.file or document.file_path)
    local ext = path and path:lower():match("%.([^.]+)$")
    if ext == "pdf" or ext == "djvu" or ext == "cbz" or ext == "zip" then
        return false
    end
    if config:readSetting("audiobook_overlay_margin_locked") then return true end
    if config:readSetting("audiobook_overlay_bottom") then return true end
    if config:readSetting("audiobook_overlay_orig_bottom") then return true end
    if path then
        local pos = self:_getSavedAlignedPosition(path)
        if pos then return true end
        -- Storyteller books get the inset from the first open (still gated
        -- on the user's lock setting above).
        if self:_documentHasMediaOverlays(path) then return true end
    end
    return false
end

-- Apply the overlay inset as KOReader's own bottom margin *before* CRE
-- typesets. That is the one durable reload: later opens hit the new cache.
-- Never SetPageMargins after the page is on screen (Android ANR).
function Audiobook:onDocSettingsLoad(config, document)
    if not config then return end
    if not self:_docWantsLockedOverlayMargins(config, document) then
        self:_dropLockedOverlayMargins(config, document)
        return
    end
    local needed = tonumber(config:readSetting("audiobook_overlay_bottom"))
        or self:_defaultOverlayBottomUnscaled()
    if not needed or needed <= 0 then return end
    local copt = tonumber(config:readSetting("copt_b_page_margin"))
    -- The book's own margin, for the restore: its saved one, or the default
    -- it inherits (a book opened for the first time has no saved one; its
    -- inset must still come off later). A book already locked keeps what
    -- it has: its saved margin is the inset by now.
    if config:readSetting("audiobook_overlay_orig_bottom") == nil
        and not config:readSetting("audiobook_overlay_margin_locked") then
        if copt ~= nil then
            config:saveSetting("audiobook_overlay_orig_bottom", copt)
        else
            local cfg = document and document.configurable
            local inherited = cfg and tonumber(cfg.b_page_margin) or self:_defaultBottomMargin()
            config:saveSetting("audiobook_overlay_orig_bottom", inherited)
            config:saveSetting("audiobook_overlay_orig_inherited", true)
        end
    end
    config:saveSetting("copt_b_page_margin", needed)
    config:saveSetting("audiobook_overlay_bottom", needed)
    config:saveSetting("audiobook_overlay_margin_locked", true)
    local cfg = document and document.configurable
    if cfg then
        cfg.b_page_margin = needed
    end
    pcall(function() config:flush() end)
    dlog("overlay-margin", "docsettings-copt", "needed", needed, "was", copt)
end

--- A book still carrying the locked inset after the setting that locked it
--- was turned off ("Keep player space", No player, or the margin lock):
--- its own bottom margin comes back before CRE typesets, so the page is full
--- from the first layout and Stop never restores it live.
function Audiobook:_dropLockedOverlayMargins(config, document)
    if not config:readSetting("audiobook_overlay_margin_locked") then return end
    local orig = self:_lockedOriginalBottom(config)
    if orig then
        config:saveSetting("copt_b_page_margin", orig)
        local cfg = document and document.configurable
        if cfg then cfg.b_page_margin = orig end
    end
    self:_clearLockedMarginMarks(config)
    pcall(function() config:flush() end)
    dlog("overlay-margin", "docsettings-unlock", "restored", orig)
end

--- KOReader's default bottom margin, the one a book without its own inherits.
function Audiobook:_defaultBottomMargin()
    local v
    if G_reader_settings and G_reader_settings.readSetting then
        v = G_reader_settings:readSetting("copt_b_page_margin")
    end
    if v == nil and G_defaults and G_defaults.readSetting then
        local ok, d = pcall(G_defaults.readSetting, G_defaults, "DCREREADER_CONFIG_B_MARGIN_SIZES_LARGE")
        if ok then v = d end
    end
    -- KOReader's own default (DCREREADER_CONFIG_B_MARGIN_SIZES_LARGE).
    return tonumber(v) or 15
end

--- The bottom margin a book under the locked inset goes back to: its own
--- saved one, or, for a book that inherited KOReader's default, that
--- default (as it is now). A book locked before the original was kept
--- (its saved margin is the inset itself) inherited it too. nil: nothing
--- known to restore.
function Audiobook:_lockedOriginalBottom(config)
    local orig = tonumber(config:readSetting("audiobook_overlay_orig_bottom"))
    local inherited = config:readSetting("audiobook_overlay_orig_inherited") and true or false
    if orig == nil then
        if not config:readSetting("audiobook_overlay_margin_locked") then return nil end
        local copt = tonumber(config:readSetting("copt_b_page_margin"))
        local inset = tonumber(config:readSetting("audiobook_overlay_bottom"))
        if not (copt and inset and math.abs(copt - inset) <= 1) then return nil end
        inherited = true
    end
    if inherited then return self:_defaultBottomMargin() end
    return orig
end

function Audiobook:_clearLockedMarginMarks(config)
    config:delSetting("audiobook_overlay_margin_locked")
    config:delSetting("audiobook_overlay_orig_bottom")
    config:delSetting("audiobook_overlay_orig_inherited")
    config:delSetting("audiobook_overlay_bottom")
end

--- Pin the overlay mini-bar and restore the last sentence (highlighted,
--- audio armed, not playing) so Play continues from there.
function Audiobook:onReaderReady()
    self:_takeUpSleepTimer()
    self:_takeUpRunningSleepTimer()
    if not self._init_ok or not self.media_sync then return end
    -- Only share a positive match within this event. A failed listing can retry.
    local has_overlays = Device:isTouchDevice() and self:getSetting("double_tap_aligned_play", false)
        and self:_hasMediaOverlays()
    if has_overlays then
        -- ReaderUI owns both the zone and the detector preference for this book.
        self.ui.disable_double_tap = false
        self.ui:registerTouchZones({{
            id = "audiobook_double_tap_word", ges = "double_tap",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            overrides = { "double_tap_left_side", "double_tap_right_side",
                "double_tap_top_left_corner", "double_tap_top_right_corner",
                "double_tap_bottom_left_corner", "double_tap_bottom_right_corner" },
            handler = function(ges)
                local pos = self.ui.view:screenToPageTransform(ges.pos)
                local word = self.ui.document:getWordFromPosition(pos, true)
                if not (word and word.pos0 and word.sbox and word.sbox:contains(ges.pos)) then return end
                self:startAlignedAudioFromSelection({ text = word.word, pos0 = word.pos0, pos1 = word.pos1, tapped_word = true })
                return true
            end,
        }})
    end
    if not self:getSetting("keep_media_overlay_bar", false) then return end
    if not (self.ui and self.ui.rolling and self.ui.document) then return end
    local ds = self.ui.doc_settings
    local locked = ds and ds:readSetting("audiobook_overlay_margin_locked")
    if not locked and not has_overlays and not self:_hasMediaOverlays() then return end
    local delay = locked and 0.2 or 0.9
    UIManager:scheduleIn(delay, function()
        if not self.ui or not self.ui.document then return end
        if not self:getSetting("keep_media_overlay_bar", false) then return end
        pcall(function() self:_restoreAlignedOverlaySession() end)
    end)
end

function Audiobook:_restoreAlignedOverlaySession()
    local doc_path = self.ui.document.file_path or self.ui.document.file
    if not doc_path or not self.media_sync then return end
    -- Already armed for this EPUB (play-from-here, or a previous restore).
    if self._smil_doc_path == doc_path
        and self.media_sync.media_engine
        and self.media_sync.media_engine.current_path then
        pcall(function() self.media_sync:pinOverlayChrome() end)
        return
    end
    if not self:_hasMediaOverlays() then
        pcall(function() self.media_sync:pinOverlayChrome() end)
        return
    end
    self:_startSmilPlayback(doc_path, nil, true, { prepare_only = true })
end

function Audiobook:onCloseDocument()
    self:_clearStartFailure()
    finishWakeWrite("the book's end") -- before it withdraws the wake's power-on
    self._bt_closed = true
    self:_closeAudiobookStartNotice()
    -- A lock this reader holds ends first: light and automatic sleep back.
    local LockScreen = package.loaded["audiobook_lockscreen"]
    if LockScreen then pcall(LockScreen.uninstall, self) end
    -- No reflow from here on: see _releaseAudiobookChromeMargins.
    self._document_closing = true
    self:_closeHeadphonePicker("closed")
    self:_cancelBluetoothWork()
    logger.warn("Audiobook: onCloseDocument event received")
    pcall(self._cancelOverlayLoad, self, "document closed")
    -- Re-assert the overlay inset into the sidecar before ReaderConfig writes
    -- copt_* (SaveSettings fires before CloseDocument, so this only covers
    -- paths that bypassed it). Dropping chrome must not restore the original
    -- bottom margin while keep-bar is on.
    if self.media_sync then
        pcall(function() self.media_sync:_persistLockedOverlayMargin() end)
    end
    -- Do NOT stop the session recorder here: opening a new book from the
    -- file browser fires CloseDocument, and the user expects the recording
    -- to persist across book changes. The recorder still stops on suspend,
    -- sleep-cover close, or explicit Stop.
    self:stopReadAlong({ drop_chrome = true })
    self:_setSleepTimerAside() -- after the players are gone: nothing to redraw
    self._audiobook_chrome_margins_applied = false
end

-- Safety net: if UIManager tears down the widget tree (exit, doc switch)
-- without CloseDocument firing first, force-stop everything.
function Audiobook:onCloseWidget()
    finishWakeWrite("the plugin's end")
    self._bt_closed = true
    -- A task left in the queue keeps this closed book or Home in memory. The
    -- next one starts its own timer, and its cleanup covers the whole cache.
    self._abs_sync_timer_running = false
    if self._abs_sync_tick then UIManager:unschedule(self._abs_sync_tick) end
    if self._cache_cleanup then UIManager:unschedule(self._cache_cleanup) end
    local LockScreen = package.loaded["audiobook_lockscreen"]
    if LockScreen then pcall(LockScreen.uninstall, self) end
    self._document_closing = true
    self:_closeHeadphonePicker("closed")
    self:_cancelBluetoothWork()
    logger.warn("Audiobook: onCloseWidget event received")
    -- A speed set on the panel while stopped waits for its settings write.
    if self.media_sync and self.media_sync.flushPendingSettings then
        pcall(self.media_sync.flushPendingSettings, self.media_sync)
    end
    -- Do NOT stop the session recorder here for the same reason as above:
    -- widget teardown can happen when switching documents, and we want the
    -- recording to continue.
    self:stopReadAlong({ drop_chrome = true })
    self._audiobook_chrome_margins_applied = false
    if self._init_ok then
        self:_removeSleepCoverOverride()
    end
end

-- How often (seconds) the lid-close watchdog re-checks playback while a
-- suspend block is active.  When nothing is audible anymore the device is
-- sent to the normal suspend path within one interval plus a short
-- confirmation delay.
local LID_SUSPEND_CHECK_INTERVAL = 30
-- A single non-playing observation can be a transient (track advance,
-- sentence gap); the suspend only fires once it persists this long.
local LID_CONFIRM_INTERVAL = 5

--[[--
Install custom SleepCoverClosed/Opened handlers.
When "keep playing on lid close" is enabled AND audio is playing, the
override prevents the device from entering full hardware suspend so
audio continues uninterrupted.  A watchdog re-checks playback every
LID_SUSPEND_CHECK_INTERVAL seconds and runs the original suspend path
the moment playback stops or pauses, so the device never lies awake
with nothing audible.  When the setting is off (or audio isn't
playing), the original KOReader handlers are called normally.
--]]
function Audiobook:_installSleepCoverOverride()
    if self._orig_sleep_cover_closed then return end  -- already installed

    -- Only install on devices that actually have SleepCover support
    if not UIManager.event_handlers
            or not UIManager.event_handlers.SleepCoverClosed then
        return
    end

    -- Save original handlers
    self._orig_sleep_cover_closed = UIManager.event_handlers.SleepCoverClosed
    self._orig_sleep_cover_opened = UIManager.event_handlers.SleepCoverOpened

    local plugin = self

    -- Watchdog body: while a lid-close suspend block is active, re-check
    -- playback and fall back to the original suspend path as soon as
    -- nothing is playing anymore (BT pause button, sleep timer, playlist
    -- end, stalled pipeline).  A brief non-playing blip (track advance,
    -- sentence gap) only suspends if it persists through the confirmation
    -- re-check.
    local function lidWatchdogTick()
        if not plugin._prevented_lid_suspend then return end
        local still_playing = false
        if plugin.sync_controller and plugin.sync_controller:isPlaying() then
            still_playing = true
        end
        if plugin.media_sync and plugin.media_sync:isPlaying() then
            still_playing = true
        end
        if still_playing then
            plugin._lid_watchdog_blip = false
            UIManager:scheduleIn(LID_SUSPEND_CHECK_INTERVAL, lidWatchdogTick)
            return
        end
        if not plugin._lid_watchdog_blip then
            plugin._lid_watchdog_blip = true
            UIManager:scheduleIn(LID_CONFIRM_INTERVAL, lidWatchdogTick)
            return
        end
        plugin._lid_watchdog_blip = false
        plugin._prevented_lid_suspend = false
        logger.warn("Audiobook: lid closed but playback stopped, suspending device")
        if plugin._orig_sleep_cover_closed then
            plugin._orig_sleep_cover_closed()
        end
    end
    plugin._lid_watchdog_tick = lidWatchdogTick

    UIManager.event_handlers.SleepCoverClosed = function()
        -- Stop any active session recording when the cover closes.
        if plugin.session_recorder then
            pcall(function() plugin.session_recorder:stop() end)
        end
        -- Narration playing: the cover locks the screen (lockscreen.lua).
        local LockScreen = package.loaded["audiobook_lockscreen"]
        if LockScreen then
            local ok, took = pcall(LockScreen.onCoverClosed, plugin)
            if ok and took then return end
        end
        -- Check if anything is actually playing (TTS or media file).
        -- A paused session must NOT block suspend: with nothing audible
        -- the device has no reason to stay awake.
        local is_playing = false
        if plugin.sync_controller and plugin.sync_controller:isPlaying() then
            is_playing = true
        end
        if plugin.media_sync and plugin.media_sync:isPlaying() then
            is_playing = true
        end
        -- If "keep playing" is on AND we're actively playing, prevent suspend
        if plugin:getSetting("keep_playing_on_lid_close", false) and is_playing then
            if Device.is_cover_closed ~= nil then
                Device.is_cover_closed = true
            end
            local was_already_prevented = plugin._prevented_lid_suspend
            plugin._prevented_lid_suspend = true
            if not was_already_prevented then
                logger.warn("Audiobook: SleepCover closed — keeping audio alive (suspend prevented)")
            end
            -- Arm the watchdog so the device suspends shortly after
            -- playback stops instead of draining the battery awake.
            plugin._lid_watchdog_blip = false
            UIManager:unschedule(lidWatchdogTick)
            UIManager:scheduleIn(LID_SUSPEND_CHECK_INTERVAL, lidWatchdogTick)
            return
        end
        -- Setting off or not playing: use original KOReader behavior
        if plugin._orig_sleep_cover_closed then
            plugin._orig_sleep_cover_closed()
        end
    end

    UIManager.event_handlers.SleepCoverOpened = function()
        if Device.is_cover_closed ~= nil then
            Device.is_cover_closed = false
        end
        -- Opening the sleep cover dismisses the listening lock screen.
        local LockScreen = package.loaded["audiobook_lockscreen"]
        if LockScreen then
            local ok, took = pcall(LockScreen.onCoverOpened, plugin)
            if ok and took then return end
        end
        if plugin._prevented_lid_suspend then
            -- We blocked suspend on close, so there's nothing to resume from
            plugin._prevented_lid_suspend = false
            plugin._lid_watchdog_blip = false
            UIManager:unschedule(lidWatchdogTick)
            logger.warn("Audiobook: SleepCover opened — no resume needed (suspend was prevented)")
            return
        end
        -- Normal resume path
        if plugin._orig_sleep_cover_opened then
            plugin._orig_sleep_cover_opened()
        end
    end

    logger.dbg("Audiobook: SleepCover override installed")
end

--[[--
Restore original SleepCover handlers.
Called on plugin teardown to leave KOReader in a clean state.
--]]
function Audiobook:_removeSleepCoverOverride()
    if not self._orig_sleep_cover_closed then return end

    if self._lid_watchdog_tick then
        pcall(function() UIManager:unschedule(self._lid_watchdog_tick) end)
        self._lid_watchdog_tick = nil
    end

    if UIManager.event_handlers then
        UIManager.event_handlers.SleepCoverClosed = self._orig_sleep_cover_closed
        UIManager.event_handlers.SleepCoverOpened = self._orig_sleep_cover_opened
    end
    self._orig_sleep_cover_closed = nil
    self._orig_sleep_cover_opened = nil
    self._prevented_lid_suspend = nil
    self._lid_watchdog_blip = nil
    logger.dbg("Audiobook: SleepCover override removed")
end

-- Handle screen rotation: pause TTS, rebuild the PlaybackBar for the new
-- screen dimensions, then resume.
-- NOTE: SetDimensions is dispatched via self.ui:handleEvent() which only
-- reaches reader plugins — standalone UIManager widgets like PlaybackBar
-- never receive it.  We must explicitly tell the bar to rebuild here.
function Audiobook:onSetRotationMode()
    if not self._init_ok then return end
    local Device = require("device")
    local Screen = Device.screen
    local mode = Screen:getScreenMode()
    local cur_w, cur_h = Screen:getWidth(), Screen:getHeight()
    logger.warn("Audiobook: onSetRotationMode — mode=", mode,
        "dims=", cur_w, "x", cur_h,
        "rotation=", Screen.getRotationMode and Screen:getRotationMode() or "?")
    -- Handle media playback overlay rotation.
    -- AudiobookPlayer also catches SetRotationMode via its own handleEvent,
    -- but we pass explicit dims here (Screen is already updated in this context).
    local media_bar = self.media_sync and self.media_sync.playback_bar
    logger.warn("Audiobook: onSetRotationMode — media_bar=", media_bar and "Y" or "N",
        "visible=", media_bar and media_bar.visible or "N/A",
        "minimized=", media_bar and media_bar._minimized or "N/A")
    if media_bar and media_bar.visible then
        -- Narration keeps playing: the audio runs in its own process and its
        -- clock does not depend on the UI. Once the page is laid out again,
        -- the highlight moves to the sentence's new boxes.
        logger.warn("Audiobook: calling media_bar:onSetDimensions(", cur_w, "x", cur_h, ")")
        media_bar:onSetDimensions({ w = cur_w, h = cur_h })
        -- Paused too: the view keeps showing the paused mark's sentence.
        if self.media_sync:isPlaying()
                or (self.media_sync.isPaused and self.media_sync:isPaused()) then
            self:_cancelRotationResume()
            local resync
            resync = function()
                if self._rotation_resync ~= resync then return end
                self._rotation_resync = nil
                if self._bt_suspended or self._bt_closed or not self.media_sync then return end
                self.media_sync:resyncAfterRelayout()
            end
            self._rotation_resync = resync
            UIManager:scheduleIn(0.5, resync)
        end
        return
    end

    -- Handle TTS PlaybackBar rotation
    local was_playing = self.sync_controller and self.sync_controller:isPlaying()
    if was_playing then
        self.sync_controller:pause()
    end
    local bar = self.sync_controller and self.sync_controller.playback_bar
    if bar and bar.visible then
        bar:onSetDimensions()
    end
    if was_playing then
        self:_cancelRotationResume()
        local pending = { media = false }
        pending.run = function()
            if self._rotation_resume ~= pending then return end
            self._rotation_resume = nil
            if self._bt_suspended or self._bt_closed then return end
            if self.sync_controller and self.sync_controller:isPaused() then
                self.sync_controller:resume()
            end
        end
        self._rotation_resume = pending
        UIManager:scheduleIn(0.5, pending.run)
    end
end

--- Lazily load the overlay parser for its cleanup helpers. Cached so the
--- Diagnostics menu does not re-run the module on every updateItems call.
function Audiobook:_overlayCacheModule()
    if self._overlay_cache_module ~= nil then
        return self._overlay_cache_module or nil
    end
    if not PLUGIN_PATH then return nil end
    local ok, EMO = pcall(dofile, PLUGIN_PATH .. "epubmediaoverlay.lua")
    self._overlay_cache_module = ok and EMO or false
    return self._overlay_cache_module or nil
end

function Audiobook:_overlayCacheKeepPath()
    return self._smil_doc_path
        or (self.ui and self.ui.document
            and (self.ui.document.file_path or self.ui.document.file))
end

--- Self-cleaning overlay caches (see EpubMediaOverlay.cleanupCaches): by
--- EPUB gone, age and total size. Limits: settings cache_max_age_days (60)
--- and cache_max_total_mb (2048). Returns the summary, or nil when the
--- parser module is unavailable.
function Audiobook:_cleanupCaches(opts)
    opts = opts or {}
    local EMO = self:_overlayCacheModule()
    if not (EMO and EMO.cleanupCaches) then return nil end
    return EMO.cleanupCaches(PLUGIN_PATH:gsub("/$", ""), {
        max_age_days = self:getSetting("cache_max_age_days", 60),
        max_total_mb = self:getSetting("cache_max_total_mb", 2048),
        keep_path = self:_overlayCacheKeepPath(),
        dry_run = opts.dry_run,
    })
end

--- Cache size for the Diagnostics menu: { bytes, books } or nil.
function Audiobook:_overlayCacheUsage()
    local EMO = self:_overlayCacheModule()
    if not (EMO and EMO.cacheUsage) then return nil end
    local ok, usage = pcall(EMO.cacheUsage, PLUGIN_PATH:gsub("/$", ""))
    return ok and usage or nil
end

-- Settings management
function Audiobook:getSetting(key, default)
    local settings = G_reader_settings:readSetting("audiobook_settings") or {}
    if settings[key] ~= nil then
        return settings[key]
    end
    return default
end

--- @param no_flush boolean|nil  skip the immediate disk flush (rapid UI
---   nudges; KOReader still writes the settings on suspend and exit)
function Audiobook:setSetting(key, value, no_flush)
    local settings = G_reader_settings:readSetting("audiobook_settings") or {}
    settings[key] = value
    G_reader_settings:saveSetting("audiobook_settings", settings)
    -- Force an immediate disk flush so the value survives a crash or forced
    -- restart (e.g. the chapter-list crash that triggered issue #38).
    if not no_flush and G_reader_settings and G_reader_settings.flush then
        G_reader_settings:flush()
    end
end

-- Settings that are gone. A value saved for one is never read, and goes at the next start.
local REMOVED_SETTINGS = { "aligned_focus_day_waveform_trial", "aligned_focus_day_gl16_trial", "aligned_focus_day_du_trial",
    "skip_repeated_cue_refresh_trial", "large_mini_bar", "bar_button_order", "live_speed_player", "live_speed_lead_ms" }

function Audiobook:_dropRemovedSettings()
    for _i, key in ipairs(REMOVED_SETTINGS) do
        if self:getSetting(key) ~= nil then self:setSetting(key, nil, true) end
    end
end

function Audiobook:toggleSetting(key, default)
    local current = self:getSetting(key, default or false)
    self:setSetting(key, not current)
end

--[[--
Delete all plugin settings from KOReader's persistent storage.
Called by KOReader's "Delete plugin settings" UI action.
--]]
function Audiobook:deletePluginSettings()
    G_reader_settings:delSetting("audiobook_settings")
    -- The SMIL xpointer cache lives in its own file; purge it with the rest.
    if self._smil_cache_settings and self._smil_cache_settings.file then
        pcall(function() self._smil_cache_settings:purge() end)
    end
    self._smil_cache_settings = nil
    self._smil_cache_dirty = false
    self._active_smil_doc_path = nil
    -- Reset in-memory state to defaults
    self.current_speed = 1.0
    if self.media_engine then
        self.media_engine._playback_speed = 1.0
    end
    if self.tts_engine then
        if self.tts_engine.setRate then self.tts_engine:setRate(1.0) end
        if self.tts_engine.setPitch then self.tts_engine:setPitch(50) end
        if self.tts_engine.setVolume then self.tts_engine:setVolume(1.0) end
    end
    self.current_pitch = 1.0
    self.current_volume = 1.0
    self.tts_engine_type = "espeak"
    self.voice = nil
    self.highlight_style = "background"
end

-- ---------------------------------------------------------------------------
-- Persistent SMIL xpointer cache
-- ---------------------------------------------------------------------------
--
-- crengine does not expose a reliable "go to file#id" API from Lua.  The
-- workaround is to capture the full internal xpointer for a fragment the
-- first time it is highlighted during normal playback, save it, and reuse it
-- later for resume/refocus/Play-from-here.
--
-- The cache grows by one entry per resolved sentence, which made
-- settings.reader.lua hundreds of KB heavier after a few chapters. Every
-- unrelated settings write and the startup parse paid for it, so it now
-- lives in its own plugin-owned LuaSettings file. The file is read only when
-- read-along starts and written on suspend, exit and stop, never per
-- sentence. Entries and books are capped; a dropped entry is simply resolved
-- again.

local SMIL_CACHE_FILENAME = "audiobook_smil_cache.lua"
local SMIL_CACHE_MAX_ENTRIES_PER_BOOK = 2000
local SMIL_CACHE_MAX_BOOKS = 6

-- Build a stable cache key for a fragment.  The key includes the EPUB path
-- so different books do not collide.
function Audiobook:_smilXPointerCacheKey(doc_path, text_doc, fragment_id)
    if not doc_path or not fragment_id then return nil end
    local fragment_key = fragment_id
    if text_doc and text_doc ~= "" then
        fragment_key = text_doc .. "#" .. fragment_id
    end
    return doc_path .. "|" .. fragment_key
end

-- Lazily open the dedicated cache file. Returns nil when the file cannot be
-- opened, in which case the cache simply stays in memory for this session.
function Audiobook:_smilCacheSettings()
    if self._smil_cache_settings ~= nil then
        return self._smil_cache_settings or nil
    end
    local ok, settings = pcall(function()
        local LuaSettings = require("luasettings")
        local DataStorage = require("datastorage")
        return LuaSettings:open(DataStorage:getSettingsDir() .. "/" .. SMIL_CACHE_FILENAME)
    end)
    if not ok or not settings then
        logger.warn("Audiobook: SMIL xpointer cache file unavailable:", settings)
        self._smil_cache_settings = false
        return nil
    end
    self._smil_cache_settings = settings
    self:_migrateLegacySmilXPointerCache(settings)
    return settings
end

--- Move a cache left in reader settings by an older build into the new file,
--- once, then drop it from reader settings so that file shrinks back down.
function Audiobook:_migrateLegacySmilXPointerCache(settings)
    local legacy = self:getSetting("smil_xpointer_cache")
    if type(legacy) ~= "table" then return end
    local data = settings.data
    local migrated = 0
    for doc_path, book_cache in pairs(legacy) do
        if type(book_cache) == "table" and data[doc_path] == nil then
            data[doc_path] = book_cache
            migrated = migrated + 1
        end
    end
    local all = G_reader_settings:readSetting("audiobook_settings") or {}
    if all.smil_xpointer_cache ~= nil then
        all.smil_xpointer_cache = nil
        G_reader_settings:saveSetting("audiobook_settings", all)
        if G_reader_settings.flush then G_reader_settings:flush() end
    end
    self._smil_cache_dirty = true
    self:_flushSmilXPointerCache()
    logger.warn("Audiobook: moved SMIL xpointer cache for", migrated,
        "books out of reader settings")
end

--- Bound the persisted cache: a few thousand recent entries per book keep
--- resume, refocus and page-follow fast; older entries fall back to the
--- slower text-matching resolver. Eviction is arbitrary because the entries
--- carry no recency, and a miss only costs one re-resolution.
function Audiobook:_trimSmilXPointerCache(data, keep_doc_path)
    local book = keep_doc_path and data[keep_doc_path]
    if type(book) == "table" then
        local n = self:_countTable(book)
        while n > SMIL_CACHE_MAX_ENTRIES_PER_BOOK do
            local dropped = false
            for key in pairs(book) do
                book[key] = nil
                dropped = true
                break
            end
            if not dropped then break end
            n = n - 1
        end
    end
    local books = {}
    for doc_path in pairs(data) do
        books[#books + 1] = doc_path
    end
    while #books > SMIL_CACHE_MAX_BOOKS do
        local victim
        for _, doc_path in ipairs(books) do
            if doc_path ~= keep_doc_path then
                victim = doc_path
                break
            end
        end
        if not victim then break end
        data[victim] = nil
        for i, doc_path in ipairs(books) do
            if doc_path == victim then
                table.remove(books, i)
                break
            end
        end
    end
end

-- Load the persisted xpointer cache for the current EPUB.
function Audiobook:_loadSmilXPointerCache(doc_path)
    if not doc_path then return {} end
    local settings = self:_smilCacheSettings()
    local all = settings and settings.data or {}
    local book_cache = all[doc_path] or {}
    local copy = {}
    for k, v in pairs(book_cache) do
        copy[k] = v
    end
    logger.warn("Audiobook: loaded", self:_countTable(copy), "SMIL xpointer entries for", doc_path:match("([^/]+)$"))
    return copy
end

-- Save the in-memory xpointer cache. This runs for every newly resolved
-- sentence, so it only touches memory; _flushSmilXPointerCache writes the
-- file on suspend, exit and stop.
function Audiobook:_saveSmilXPointerCache(doc_path, cache)
    if not doc_path or not cache then return end
    local settings = self:_smilCacheSettings()
    if not settings then return end
    settings.data[doc_path] = cache
    self._active_smil_doc_path = doc_path
    self._smil_cache_dirty = true
end

function Audiobook:_flushSmilXPointerCache()
    local settings = self._smil_cache_settings
    if not (settings and self._smil_cache_dirty) then return end
    self:_trimSmilXPointerCache(settings.data, self._active_smil_doc_path)
    local ok, err = pcall(function() settings:flush() end)
    if ok then
        self._smil_cache_dirty = false
    else
        logger.warn("Audiobook: could not flush the SMIL xpointer cache:", err)
    end
end

--- KOReader broadcasts FlushSettings before suspend and on close, and sends
--- SaveSettings on exit; persist the cache with the rest of the settings.
function Audiobook:onFlushSettings()
    self:_flushSmilXPointerCache()
end

function Audiobook:onSaveSettings()
    self:_flushSmilXPointerCache()
end

-- Count entries in a table for logging.
function Audiobook:_countTable(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end

-- ---------------------------------------------------------------------------
-- Audiobookshelf integration
-- ---------------------------------------------------------------------------

--[[--
Build the Audiobookshelf submenu.
Loads absbrowse.lua dynamically to avoid plugin load failures.
--]]
function Audiobook:_buildAudiobookshelfMenu()
    local ABSBrowse
    local pp = self.path and (self.path .. "/") or "./"
    pcall(function()
        ABSBrowse = dofile(pp .. "absbrowse.lua")
    end)
    if ABSBrowse and ABSBrowse.buildMainMenu then
        return ABSBrowse.buildMainMenu(self)
    end
    return {{
        text = _("Audiobookshelf modules not available."),
        enabled = false,
    }}
end

--[[--
Play a cached Audiobookshelf item.
Handles resume prompt and delegates to _doPlayAudioFile with ABS metadata.
@param item_id string  ABS item ID
@param audio_path string  Local audio file path
@param metadata table  {title, author, narrator, duration, chapters, cover_path}
--]]
--- Map a global book position onto a multi-file playlist.
-- A chapter can span multiple files. Only use the earlier chapter-count
-- rule if the file lengths cannot be verified.
-- @return start_file_path, local_offset_seconds
function Audiobook:_resolveAbsPlaylistStart(playlist_files, global_pos, metadata, cache_item)
    if not playlist_files or not playlist_files[1] then
        return nil, 0
    end
    local first = playlist_files[1].path
    local function file(i) return playlist_files[i] and playlist_files[i].path or first end
    local n = #playlist_files

    local book = playlist_files.abs_resume
    local chapters = metadata and metadata.chapters
    if not book and chapters and #chapters == n then
        for i = #chapters, 1, -1 do
            local ch = chapters[i]
            local st = ch.start_time or 0
            if global_pos >= st then
                return file(i), math.max(0, global_pos - st)
            end
        end
        return first, 0
    end

    local durs = book and book.durations or cache_item and cache_item.audio_durations
    if durs and #durs == n and durs[1] then
        local before = 0
        for i = 1, n do
            local d = durs[i]
            if d and global_pos < before + d then
                return file(i), math.max(0, global_pos - before)
            end
            before = before + (d or 0)
        end
        -- Past the last known end: clamp into the final file's tail.
        local last_d = durs[n]
        if last_d and last_d > 0 then
            return file(n), math.max(0, last_d - 1)
        end
    end

    logger.warn("Audiobook: cannot map global position", global_pos,
        "onto", n, "part files; starting at the first file")
    return first, 0
end

--- Convert a per-file playback position into the item's global book
-- position (sum of the playlist files before the current one, plus the
-- local position).  Returns the local position unchanged when no playlist
-- is active or the durations are unknown.
function Audiobook:_absGlobalPlaybackPos(local_pos)
    local ms = self.media_sync
    local book = ms and ms.playlist_files and ms.playlist_files.abs_resume
    local part = book and ms.media_engine and book.parts[ms.media_engine.current_path]
    if part then return part.start + (local_pos or 0) end
    if not (ms and ms.playlist_files and ms.current_playlist_idx
            and ms.current_playlist_idx > 1) then
        return local_pos
    end
    local durs = self._abs_playlist_durations or ms._playlist_durations
    if not durs then return local_pos end
    local offset = 0
    for i = 1, ms.current_playlist_idx - 1 do
        local d = durs[i]
        if not d then return local_pos end
        offset = offset + d
    end
    return offset + (local_pos or 0)
end

function Audiobook:_playAbsItem(item_id, audio_path, metadata, playlist_files)
    if not audio_path or not self.media_sync then
        return
    end

    -- Update "last played" settings
    self:setSetting("abs_last_item_id", item_id)
    self:setSetting("abs_last_library_id", metadata and metadata.library_id or "")

    -- Check for saved position (from local audio_positions or ABS sync)
    local saved_pos = nil
    local saved_time = nil

    -- First check local saved position
    local local_pos, local_time = self:_getSavedPosition(audio_path)
    if local_pos and local_pos > 30 then
        saved_pos = local_pos
        saved_time = local_time
    end

    local remote_pos, local_part
    -- If we have ABS sync, also check remote position
    if self._abs_sync then
        local ABSClient
        local pp = self.path and (self.path .. "/") or "./"
        pcall(function()
            ABSClient = dofile(pp .. "absclient.lua")
        end)
        if ABSClient then
            local server_url = self:getSetting("abs_server_url", "")
            local token = self:getSetting("abs_api_token", "")
            if server_url ~= "" and token ~= "" then
                local client = ABSClient:new{ server_url = server_url, token = token }
                remote_pos = self._abs_sync:getRemotePosition(client, item_id)
                if remote_pos and remote_pos > 30 then
                    -- Use remote position if it's newer (we don't have timestamps for local_pos here,
                    -- so prefer remote when it's significantly ahead)
                    if not saved_pos or math.abs(remote_pos - saved_pos) > 60 then
                        saved_pos = remote_pos
                        saved_time = os.time()
                    end
                end
            end
        end
    end

    -- Only fill a gap after the original local and server decision.
    local book = playlist_files and playlist_files.abs_resume
    if book and self._abs_sync then
        local server, user = self._abs_sync:_account()
        book.key = server ~= "" and require("json").encode({server, user, item_id}) or nil
        local hint = book.key and not remote_pos and self:getSetting("abs_resume_parts", {})[book.key]
        local part = hint and book.parts[hint.path]
        if part and hint.signature == book.signature and hint.first_pos == local_pos and hint.first_time == local_time then
            local at, when = self:_getSavedPosition(hint.path)
            if at and at == hint.position and when == hint.timestamp and require("util").fileExists(hint.path) then
                saved_pos, saved_time, local_part = part.start + at, when, hint
            end
        end
    end

    if saved_pos and saved_pos > 30 then
        -- Multi-file item: map the global position onto the part that
        -- contains it before prompting.
        local start_file, start_offset = audio_path, saved_pos
        if local_part then
            start_file, start_offset = local_part.path, local_part.position
        elseif playlist_files and #playlist_files > 1 then
            local cache_item = nil
            pcall(function()
                local ABSCache = dofile(self.path .. "/abscache.lua")
                local cache = ABSCache:new{ plugin_dir = Utils.normalizeDirPath(self.path) }
                cache_item = cache:getItem(item_id)
            end)
            start_file, start_offset = self:_resolveAbsPlaylistStart(
                playlist_files, saved_pos, metadata, cache_item)
            -- The mapped part must exist locally; a partial download falls
            -- back to the requested file.
            local f = start_file and io.open(start_file, "r")
            if f then
                f:close()
            else
                start_file, start_offset = audio_path, 0
            end
        end
        local ConfirmBox = require("ui/widget/confirmbox")
        local book_title = metadata and metadata.title
            or audio_path:match("([^/]+)%.[^./]+$") or audio_path:match("([^/]+)$") or _("Unknown book")
        local chapter_title = self:_findChapterTitle(metadata and metadata.chapters, saved_pos)
        local lines = {
            T(_("Resume from %1?"), self:_formatAudioTime(saved_pos)),
            "",
            T(_("Book: %1"), book_title),
        }
        if chapter_title then
            table.insert(lines, T(_("Chapter: %1"), chapter_title))
        end
        local part_name
        if playlist_files and #playlist_files > 1 then
            for i, pf in ipairs(playlist_files) do
                if pf.path == start_file then part_name = pf.name end
            end
            if part_name then
                table.insert(lines, T(_("File: %1"), part_name))
            end
        end
        local details = {book_title, chapter_title}
        if part_name then details[#details+1] = part_name end
        if resumeRecording(self, lines[1], details, function()
            self:_doPlayAudioFile(playlist_files and playlist_files[1] and playlist_files[1].path or audio_path,
                    playlist_files, 0, item_id, metadata, audio_path)
        end, function() self:_doPlayAudioFile(start_file, playlist_files, start_offset, item_id, metadata) end) then return end
        table.insert(lines, "")
        table.insert(lines, T(_("Last played: %1"), os.date("%Y-%m-%d %H:%M", saved_time or os.time())))
        UIManager:show(ConfirmBox:new{
            text = table.concat(lines, "\n"),
            ok_text = _("Resume"),
            cancel_text = _("Cancel"),
            ok_callback = function()
                self:_doPlayAudioFile(start_file, playlist_files, start_offset, item_id, metadata)
            end,
            cancel_callback = function() end,
            other_buttons = {{
                {
                    text = _("From start"),
                    callback = function()
                        self:_doPlayAudioFile(playlist_files and playlist_files[1]
                            and playlist_files[1].path or audio_path,
                            playlist_files, 0, item_id, metadata, audio_path)
                    end,
                },
            }},
        })
        return
    end

    self:_doPlayAudioFile(playlist_files and playlist_files[1]
        and playlist_files[1].path or audio_path, playlist_files, 0, item_id, metadata)
end

--[[--
Start the periodic ABS sync timer.
Flushes progress updates to the server every 60 seconds.
--]]
function Audiobook:_startAbsSyncTimer()
    if self._abs_sync_timer_running then
        return
    end
    self._abs_sync_timer_running = true

    local function tick()
        if not self._abs_sync_timer_running then
            return
        end
        if self._abs_sync then
            -- Record current playback position if an ABS item is playing
            if self.media_sync and self.media_sync._abs_item_id
                    and (self.media_sync:isPlaying() or self.media_sync:isPaused()) then
                local ok_pos, pos = pcall(function()
                    return self.media_sync.media_engine and self.media_sync.media_engine:getPosition()
                end)
                local ok_path, path = pcall(function()
                    return self.media_sync.media_engine and self.media_sync.media_engine.current_path
                end)
                if ok_pos and ok_path and pos and path
                        and (not currentMark(self, self.media_sync) or self.media_sync.media_engine:heardFrom()) then
                    self:_savePosition(path, pos, false, self.media_sync.playlist_files)
                    self._abs_sync:recordProgress(
                        self.media_sync._abs_item_id,
                        path, self:_absGlobalPlaybackPos(pos),
                        self.media_sync._abs_duration or 0,
                        false
                    )
                end
            end

            -- Flush pending updates to ABS
            local ABSClient
            local pp = self.path and (self.path .. "/") or "./"
            pcall(function()
                ABSClient = dofile(pp .. "absclient.lua")
            end)
            if ABSClient then
                local server_url = self:getSetting("abs_server_url", "")
                local token = self:getSetting("abs_api_token", "")
                if server_url ~= "" and token ~= "" then
                    local client = ABSClient:new{ server_url = server_url, token = token }
                    self._abs_sync:flush(client)
                end
            end
        end
        -- Reschedule in 60 seconds, unless the book or Home closed meanwhile
        if self._abs_sync_timer_running then UIManager:scheduleIn(60, tick) end
    end
    self._abs_sync_tick = tick
    UIManager:scheduleIn(60, tick)
end

return Audiobook
