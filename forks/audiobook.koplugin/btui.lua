--[[--
Bluetooth UI functions for the Audiobook plugin.
Handles BT device menus, connect/disconnect, scan, and
the disconnect alert watcher.

All functions take `plugin` (the Audiobook WidgetContainer instance)
as their first parameter to access settings, bt_manager, etc.

@module btui
--]]

local Device = require("device")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("audiobook_gettext")
local T = require("ffi/util").template

local BtUI = {}

--- Build the BT disconnect alert interval submenu.
function BtUI.buildBTDisconnectMenu(plugin)
    local options = {
        { label = _("Off"),  value = 0 },
        { label = _("15 s"), value = 15 },
        { label = _("30 s"), value = 30 },
        { label = _("60 s"), value = 60 },
    }
    local items = {}
    for _, opt in ipairs(options) do
        table.insert(items, {
            text = opt.label,
            checked_func = function()
                return plugin:getSetting("bt_disconnect_check", 30) == opt.value
            end,
            callback = function()
                plugin:setSetting("bt_disconnect_check", opt.value)
            end,
        })
    end
    return items
end

-- After a failed pairing: does BlueZ still list the pair as paired or
-- connected? Only a query that throws counts as yes (the old behavior). A
-- D-Bus timeout does not throw: listAudioDevices returns an empty list, so
-- the pair counts as not listed and the picker reports the refused pairing.
local function pairedOrConnected(bt, address)
    local ok, known = pcall(function()
        bt:clearAudioDeviceCache()
        for _, dev in ipairs(bt:listAudioDevices() or {}) do
            if dev.address and dev.address:upper() == address:upper() then
                return dev.paired or dev.connected or false
            end
        end
        return false
    end)
    return not ok or known
end

local function liveAudioDevices(bt)
    if not (bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth()) then
        return bt:listAudioDevices()
    end
    bt:clearAudioDeviceCache()
    local known_devices = bt:listAudioDevices()
    local routes = #known_devices > 0 and bt:readAlongPulseRoutes() or {}
    local devices = {}
    for _, dev in ipairs(known_devices) do
        devices[#devices + 1] = {
            name = dev.name, address = dev.address, paired = dev.paired,
            connected = routes[dev.address:upper()] == true,
        }
    end
    return devices
end

--- Top-level label for the Bluetooth menu entry.
-- Shows connected device name when available.
function BtUI.btMenuLabel(plugin)
    local bt = plugin.bt_manager
    if not bt then
        return _("Bluetooth (unavailable)")
    end
    -- On Kindle, BT is managed by the OS; show simple status
    if bt:getStackType() == "kindle" then
        local powered = bt:isPowered()
        return powered and _("Bluetooth (Kindle)") or _("Bluetooth (off)")
    end
    if not bt:isPowered() then
        return _("Bluetooth (off)")
    end
    -- Find a connected device to show its name
    local devices = liveAudioDevices(bt)
    for _i, dev in ipairs(devices) do
        if dev.connected then
            local dname = dev.name ~= "" and dev.name or dev.address
            return T(_("BT: %1"), dname)
        end
    end
    -- Powered but nothing connected
    local saved = plugin:getSetting("bt_device_name", nil)
    if saved then
        return T(_("BT: %1 (not connected)"), saved)
    end
    return _("Bluetooth (on)")
end

function BtUI.buildBluetoothMenu(plugin)
    local bt = plugin.bt_manager
    local menu = {}

    if not bt then
        table.insert(menu, {
            text = _("Bluetooth unavailable"),
            enabled = false,
        })
        return menu
    end

    -- On Kindle, BT is managed by the Amazon firmware through the
    -- com.lab126.btfd LIPC service.  BTManager implements scan, pair,
    -- connect, disconnect and forget on top of it, so Kindle now uses
    -- the same device-list menu as every other platform (below).  The
    -- only Kindle-specific extra is a settings hint for pairing flows
    -- that need an on-screen confirmation dialog from the firmware.

    local powered = bt:isPowered()
    local menu = {}
    local auto_option = bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth()

    -- Power toggle
    table.insert(menu, {
        text = powered and _("Turn Bluetooth off") or _("Turn Bluetooth on"),
        callback = function()
            if powered then
                if auto_option then plugin:holdReadAlongBluetooth(true, "off") end
                local off = bt:powerOff()
                if off and not auto_option then plugin:setSetting("bt_device_addr", nil) end
                UIManager:show(InfoMessage:new{
                    text = off and _("Bluetooth turned off.") or _("Could not turn Bluetooth off."),
                    timeout = 2,
                })
            else
                local restoring_saved, release_off_hold
                local function finish(ok)
                    if ok then
                        if release_off_hold then plugin:holdReadAlongBluetooth(false) end
                        if auto_option and not restoring_saved and bt:autoReadAlongBluetoothEnabled(plugin) then
                            bt:restoreSavedDevice(plugin)
                        end
                        UIManager:show(InfoMessage:new{
                            text = _("Bluetooth is on."),
                            timeout = 2,
                        })
                    else
                        local msg
                        if auto_option then
                            msg = _("Could not turn Bluetooth on. Check Bluetooth on Kobo Home.")
                        elseif Device.isKobo and Device:isKobo() and bt:getStackType() == "bluez" then
                            msg = _("Failed to power on Bluetooth.\n\nOn some Kobo models, the Bluetooth hardware must first be initialized by the stock reading software. Please exit Fern, pair your headphones in the Kobo library, then return to Fern.\n\nIf Bluetooth was already working in the Kobo library, generate a bug report (Audiobook > Generate bug report) and share it on GitHub.")
                        else
                            msg = _("Failed to power on Bluetooth.")
                        end
                        UIManager:show(InfoMessage:new{
                            text = msg,
                            timeout = auto_option and 4 or 8,
                        })
                    end
                end
                UIManager:show(InfoMessage:new{ text = _("Turning Bluetooth on…"), timeout = 2 })
                if auto_option then
                    local action = plugin:currentReadAlongBluetoothAction()
                    release_off_hold = not plugin:allowReadAlongBluetooth()
                    local pending = bt._restore_request
                    -- The shared power callback may finish this restore before ours runs.
                    restoring_saved = pending and (pending.reconnect_saved or pending.manual)
                        and pending.addr == plugin:getSetting("bt_device_addr")
                    UIManager:scheduleIn(0.1, function()
                        bt:powerOnReadAlong(function()
                            return not plugin._bt_closed and not plugin._bt_suspended
                                and plugin:currentReadAlongBluetoothAction() == action
                        end, finish)
                    end)
                else
                    finish(bt:powerOn())
                end
            end
        end,
    })

    if auto_option then
        table.insert(menu, {
            text = _("Automatically enable Bluetooth for read-along"),
            checked_func = function() return bt:autoReadAlongBluetoothEnabled(plugin) end,
            callback = function()
                local enable = not bt:autoReadAlongBluetoothEnabled(plugin)
                plugin:setSetting("bt_auto_enable_readalong", enable)
                if enable then
                    if not plugin:allowReadAlongBluetooth() then plugin:holdReadAlongBluetooth(false) end
                    bt:restoreSavedDevice(plugin)
                else
                    plugin._bt_wake_request = nil
                    if not (bt._restore_request and bt._restore_request.manual) then
                        bt:cancelReadAlongBluetooth()
                    end
                end
            end,
            help_text = _("Turn Bluetooth on when Fern starts or wakes so headphones can reconnect. Turning Bluetooth off by hand pauses this until you reopen Fern or turn it on again."),
        })
    end
    if not powered and not auto_option then return menu end

    -- Scan for devices
    table.insert(menu, {
        text = _("Scan for new devices..."),
        callback = function()
            BtUI.btScanAndShow(plugin)
        end,
    })

    -- List known / visible devices — single-tap to connect
    local devices = powered and liveAudioDevices(bt) or {}
    if #devices == 0 and powered then
        table.insert(menu, {
            text = _("No devices found. Tap Scan above."),
            enabled = false,
        })
    end
    local first_device_row = #menu + 1
    for _, dev in ipairs(devices) do
        local label = dev.name ~= "" and dev.name or dev.address
        table.insert(menu, {
            text_func = function()
                local icon = dev.connected and "[*] " or dev.paired and "✓ " or "  "
                return icon .. label
            end,
            -- Tap = connect (or disconnect if already connected)
            callback = function(touchmenu_instance)
                BtUI.btQuickConnect(plugin, dev, touchmenu_instance)
            end,
            -- Hold = show more actions (forget, info)
            hold_callback = function(touchmenu_instance)
                BtUI.btDeviceHoldMenu(plugin, dev, touchmenu_instance)
            end,
            checked_func = function()
                return dev.connected
            end,
        })
    end

    if auto_option and #devices > 0 then
        local function refreshDevices(first, last)
            local routes = bt:readAlongPulseRoutes()
            local changed = false
            for i, dev in ipairs(devices) do
                local connected = routes[dev.address:upper()] == true
                local row = first_device_row + i - 1
                if dev.connected ~= connected and (not first or (first <= row and row <= last)) then
                    changed = true
                end
                dev.connected = connected
            end
            return changed
        end

        -- TouchMenu uses this hook before rendering the parent on Back.
        menu.needs_refresh = true
        menu.refresh_func = function()
            refreshDevices()
            return menu
        end

        local function refreshOpenMenu()
            if plugin._bt_closed then return end
            if plugin._bt_suspended then
                local refreshes = plugin._bt_menu_refreshes or {}
                refreshes[#refreshes + 1] = refreshOpenMenu
                plugin._bt_menu_refreshes = refreshes
                return
            end
            local covered = false
            for widget in UIManager:topdown_widgets_iter() do
                local touchmenu = widget.item_table and widget or widget[1]
                if touchmenu and touchmenu.item_table == menu then
                    if not covered then
                        local first = touchmenu.perpage and (touchmenu.page - 1) * touchmenu.perpage + 1
                        local last = first and first + touchmenu.perpage - 1
                        if (not first or (last >= first_device_row and first < first_device_row + #devices))
                                and refreshDevices(first, last) then
                            touchmenu:updateItems()
                        end
                    end
                    UIManager:scheduleIn(3, refreshOpenMenu)
                    return
                end
                for _, parent in ipairs(touchmenu and touchmenu.item_table_stack or {}) do
                    if parent == menu then
                        UIManager:scheduleIn(3, refreshOpenMenu)
                        return
                    end
                end
                covered = covered or not widget.invisible
            end
        end
        UIManager:scheduleIn(3, refreshOpenMenu)
    end

    return menu
end

--- Quick connect/disconnect: tap on a device row in the BT menu.
-- `hooks` (optional) lets the headphone picker own all feedback for one attempt:
--   hooks.report(ok, err, kind)  result; kind is "power" when the radio is off
--   hooks.canceled()             another request, Off, suspend or close canceled it
--   hooks.progress(step)         "pairing" before the blocking bt:pair, then "connecting"
-- With hooks no InfoMessage is shown for the connecting or failed states.
-- btui records on `hooks.joined` the background reconnect this attempt joined, so
-- the picker's Cancel can detach from it without ending it.
function BtUI.btQuickConnect(plugin, dev, touchmenu_instance, on_connected, for_playback, intent, hooks)
    local bt = plugin.bt_manager
    local target = intent or dev
    local address = target.address
    local name = target.name ~= "" and target.name or address
    local disconnect, paired = target.connected, target.paired
    local native = bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth()

    if disconnect and not for_playback then
        -- Honor the shown Disconnect action even if the headset left meanwhile.
        if native and plugin:getSetting("bt_device_addr") == address then
            plugin:holdReadAlongBluetooth(true, "disconnect")
        end
        local disconnected = bt:disconnect(address)
        if dev.address == address then
            if disconnected then
                dev.connected = false
            elseif native then
                dev.connected = bt:readAlongPulseSink(address, true) ~= nil
            end
        end
        if disconnected then
            if not native then
                plugin:setSetting("bt_device_addr", nil)
                plugin:setSetting("bt_device_name", nil)
            end
        end
        UIManager:show(InfoMessage:new{
            text = T(disconnected and _("Disconnected from %1.") or _("Could not disconnect from %1. Try again."), name),
            timeout = 2,
        })
        if touchmenu_instance then touchmenu_instance:updateItems() end
        return
    end

    -- An explicit device selection supersedes a temporary manual-off request.
    local action
    if native then
        local pending = bt._restore_request
        -- Joining a pending attempt keeps the controller from receiving two Connect calls at once.
        if not pending or pending.addr ~= address then
            action = plugin:holdReadAlongBluetooth(false)
        else
            action = plugin:currentReadAlongBluetoothAction()
            if hooks then
                hooks.joined, hooks.joined_manual, hooks.joined_owns_link = pending, pending.manual, pending.owns_link
                -- A wake reconnect's resume belongs to the wake, not to this picker.
                hooks.wake_request = plugin._bt_wake_request
            end
        end
    end
    if plugin._bt_connect_notice then UIManager:close(plugin._bt_connect_notice) end
    local connecting
    if hooks then
        -- The picker shows the waiting state; this token only identifies the attempt.
        connecting = { on_canceled = hooks.canceled }
    else
        connecting = InfoMessage:new{
            text = T(_("Connecting to %1…\nVerifying audio…"), name),
            timeout = action and 18 or 8,
            dismiss_callback = function()
                if plugin._bt_connect_notice == connecting then plugin._bt_connect_notice = nil end
            end,
        }
        plugin._bt_connect_notice = connecting
    end
    local previous = plugin._bt_connect_attempt
    plugin._bt_connect_attempt = connecting
    -- A same-address request joins without withdrawing the older attempt
    -- (a new address already did through holdReadAlongBluetooth): its picker
    -- must not keep waiting on a result that will never reach it.
    if type(previous) == "table" and previous.on_canceled then previous.on_canceled() end
    if not hooks then UIManager:show(connecting) end

    local function closeConnecting()
        if hooks or plugin._bt_connect_notice ~= connecting then return end
        UIManager:close(connecting)
        plugin._bt_connect_notice = nil
        -- On the Kobo, make the dismissal visible before refreshing the audio backend.
        if action then UIManager:forceRePaint() end
    end
    local function finish(ok, err, kind)
        if plugin._bt_connect_attempt ~= connecting then return end
        plugin._bt_connect_attempt = nil
        closeConnecting()
        if action and not plugin:allowReadAlongBluetooth(action) then
            if hooks and hooks.canceled then hooks.canceled() end
            return
        end
        if ok then
            if action then plugin._bt_silent_warned = nil end
            if dev.address == address then dev.connected = true end
            -- Remember this as the preferred device
            plugin:setSetting("bt_device_addr", address)
            plugin:setSetting("bt_device_name", name)

            -- Re-probe audio player now that BT is connected and bluealsa
            -- may have been started by connect().
            local engine = plugin.tts_engine
            if engine then
                engine._cached_player = nil
                engine._no_real_audio_output = false
                engine.player_cmd = engine:findAudioPlayer()
            end

            -- Check if there's an actual audio output path to this BT device.
            -- On BlueZ Kobo without mtkbtmwrpcaudiosink, audio won't reach
            -- the headphones even if the connection succeeds.
            local has_bt_audio = engine and (
                engine.audio_player_type == "gst-bt"
                or engine.audio_player_type == "android"
                or engine.audio_player_type == "bluealsa")
            -- Dismiss the picker before any playback or notice, so one outcome
            -- never leaves two feedback layers on screen.
            if hooks then hooks.report(true) end
            -- The browser lacks a TTS engine, and Kobo's native PulseAudio
            -- path checks the headphone sink when audiobook playback starts.
            local starts_playback = action and on_connected and on_connected(address)
            -- The reader shows its own loading notice for a queued sentence.
            if not starts_playback then
                if has_bt_audio or not engine or (Device:isKobo() and bt:hasNativePulse()) then
                    UIManager:show(InfoMessage:new{
                        text = T(_("Connected to %1."), name),
                        timeout = 2,
                    })
                else
                    logger.warn("BtUI: BT connected but no BT audio sink found")
                    UIManager:show(InfoMessage:new{
                        text = T(_("Connected to %1.\n\nNote: no Bluetooth audio sink was detected on this device. Audio may play through the internal speaker only.\n\nIf you hear no sound, your device model may not support Bluetooth audio streaming."), name),
                        timeout = 8,
                    })
                end
            end
            -- Scan for AVRCP media control input device (may appear after connect)
            UIManager:scheduleIn(2.0, function()
                if action and not plugin:allowReadAlongBluetooth(action) then return end
                local BtMediaControl = dofile(
                    (debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./")
                    .. "btmediacontrol.lua")
                pcall(BtMediaControl.rescan)
            end)
        else
            logger.warn("BtUI: connection failed:", err)
            if hooks then
                -- The picker keeps its dialog open with the observed failure.
                -- "power" only comes from an explicit power-on failure above;
                -- a link failure while the radio happens to be off stays Retry-able.
                if not action then bt:powerOff() end
                hooks.report(false, err, kind)
                return
            end
            if action then
                if err then UIManager:show(InfoMessage:new{ text = err, timeout = 4 }) end
                if touchmenu_instance then touchmenu_instance:updateItems() end
                return
            end
            -- Power off BT to prevent the Kobo standby death spiral:
            -- when BT is powered on, the kernel blocks writes to
            -- /sys/power/state, causing repeated standby failures
            -- that eventually escalate to a full device power-off.
            local off = bt:powerOff()
            local message = off and _("Connection failed: %1\n\nBluetooth turned off.")
                or _("Connection failed: %1\n\nCould not turn Bluetooth off.")
            UIManager:show(InfoMessage:new{ text = T(message, err or "unknown"), timeout = 4 })
        end
        -- Refresh the menu to show updated connection state
        if touchmenu_instance then
            touchmenu_instance:updateItems()
        end
    end
    UIManager:scheduleIn(0.3, function()
        local function active()
            return plugin._bt_connect_attempt == connecting
                and (not action or plugin:allowReadAlongBluetooth(action))
        end
        if plugin._bt_connect_attempt ~= connecting then return end
        if not active() then
            plugin._bt_connect_attempt = nil
            closeConnecting()
            if hooks and hooks.canceled then hooks.canceled() end
            return
        end
        local pending = action and bt._restore_request
        local needs_pairing = not paired and not disconnect and not (pending and pending.addr == address)
        local function connect(powered)
            if not powered then
                finish(false, _("Could not turn Bluetooth on. Check Bluetooth on Kobo Home."), "power")
                return
            end
            if needs_pairing then
                if hooks and hooks.progress then
                    -- bt:pair blocks the UI thread; paint the pairing state first.
                    hooks.progress("pairing")
                    UIManager:forceRePaint()
                    if plugin._bt_connect_attempt ~= connecting then return end
                end
                local ok, err = bt:pair(address)
                if ok then
                    if dev.address == address then dev.paired = true end
                elseif hooks and not pairedOrConnected(bt, address) then
                    -- The picker reports a refused pairing at once instead of a
                    -- long connect that ends in a misleading audio failure.
                    logger.warn("BtUI: pairing failed:", err)
                    if plugin._bt_connect_attempt ~= connecting then return end
                    -- The picker heads this "Pairing didn’t finish" (kind "pairing").
                    finish(false, _("Put the headphones in pairing mode, then tap Retry."), "pairing")
                    return
                else
                    -- Pairing may report failure but the device could still be
                    -- connectable (e.g. already paired from a previous session
                    -- but D-Bus Paired property lagged behind).  Try connecting
                    -- anyway instead of bailing out immediately.
                    logger.warn("BtUI: pairing reported failure:", err,
                                "-- attempting connect anyway")
                end
            end
            if hooks and hooks.progress then hooks.progress("connecting") end
            if plugin._bt_connect_attempt ~= connecting then return end
            if action then
                local manual = {address = address, action = action}
                if hooks then
                    local current = bt._restore_request
                    if current and current.addr == address then
                        -- Joining a background reconnect: remember what to restore on Cancel.
                        if hooks.joined ~= current then
                            hooks.joined, hooks.joined_manual = current, current.manual
                            hooks.joined_owns_link = current.owns_link
                        end
                    else
                        hooks.joined, hooks.joined_manual = nil, nil
                    end
                    hooks.manual = manual
                end
                bt:restoreReadAlongBluetooth(plugin, finish, manual)
            else
                finish(bt:connect(address))
            end
        end
        -- The picker powers the radio explicitly, so a failure to turn it on is
        -- the only thing it reports as a power failure.
        if action and (needs_pairing or hooks) and not bt:isPowered() then
            bt:powerOnReadAlong(active, connect)
        else
            connect(true)
        end
    end)
end

--- Long-press on a device row: show additional actions.
function BtUI.btDeviceHoldMenu(plugin, dev, touchmenu_instance)
    local bt = plugin.bt_manager
    local intent = {
        address = dev.address,
        name = dev.name,
        paired = dev.paired,
        connected = dev.connected,
    }
    local name = intent.name ~= "" and intent.name or intent.address
    local ButtonDialog = require("ui/widget/buttondialog")
    local dialog
    local function closeDialog()
        if plugin._bt_dialog ~= dialog then return false end
        plugin._bt_dialog = nil
        UIManager:close(dialog)
        return true
    end

    local buttons = {{{
        text = intent.connected and _("Disconnect") or _("Connect"),
        callback = function()
            if closeDialog() then
                BtUI.btQuickConnect(plugin, dev, touchmenu_instance, nil, nil, intent)
            end
        end,
    }}}

    if intent.paired then
        table.insert(buttons, {{
            text = _("Forget (un-pair)"),
            callback = function()
                if not closeDialog() then return end
                local removed = bt:remove(intent.address)
                if removed and bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth() then
                    plugin:holdReadAlongBluetooth(nil)
                end
                if removed and intent.address == plugin:getSetting("bt_device_addr", nil) then
                    plugin:setSetting("bt_device_addr", nil)
                    plugin:setSetting("bt_device_name", nil)
                end
                UIManager:show(InfoMessage:new{
                    text = T(removed and _("Removed %1.") or _("Could not remove %1."), name),
                    timeout = 2,
                })
                if touchmenu_instance then touchmenu_instance:updateItems() end
            end,
        }})
    end

    table.insert(buttons, {{
        text = T(_("%1"), intent.address),
        enabled = false,
    }})

    table.insert(buttons, {{
        text = _("Cancel"),
        callback = closeDialog,
    }})

    dialog = ButtonDialog:new{
        title = name,
        buttons = buttons,
    }
    plugin._bt_dialog = dialog
    UIManager:show(dialog)
end

local plugin_dir = (debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./")
local function loadModule(name)
    local cached = BtUI["_" .. name]
    if cached then return cached end
    local module = dofile(plugin_dir .. name .. ".lua")
    BtUI["_" .. name] = module
    return module
end

function BtUI.closeHeadphonePicker(plugin, reason)
    local picker = plugin._headphone_picker
    if picker then return picker:invalidate(reason) end
    return false
end

-- Open directly from an explicit Play request that has no usable output.
-- One dialog owns the whole flow: list → connecting → closed (stereo ready),
-- or failed (Retry / Choose another pair), or power. `on_connected(address)`
-- is set only when a specific sentence waits; it runs at most once, after the
-- dialog has closed. opts (all optional):
--   initial = "power", failure = text   open straight into the power failure state
--   valid()                             false once the queued request is stale
--   on_dismissed(reason)                the picker closed without a connection
function BtUI.showPlaybackDevicePicker(plugin, on_connected, opts)
    opts = opts or {}
    if plugin._bt_closed or plugin._bt_suspended then return end
    local bt = plugin.bt_manager
    local Picker = loadModule("headphonepicker")
    BtUI.closeHeadphonePicker(plugin, "superseded")

    local dialog, picker
    local attempt, scan_hooks, scan_stop
    picker = Picker.new{
        queued = on_connected ~= nil,
        list = function() return liveAudioDevices(bt) end,
        valid = opts.valid,
        connect = function(dev, report, progress)
            local hooks = { progress = progress }
            attempt = hooks
            hooks.report = function(ok, err, kind)
                if attempt ~= hooks then return end
                attempt = nil
                report(ok, err, kind)
            end
            hooks.canceled = function()
                if attempt ~= hooks then return end
                attempt = nil
                picker:invalidate("canceled")
            end
            local intent = { address = dev.address, name = dev.name, paired = dev.paired, connected = dev.connected }
            BtUI.btQuickConnect(plugin, dev, nil, on_connected, true, intent, hooks)
        end,
        cancel_connect = function()
            local hooks = attempt
            attempt = nil
            -- Only an attempt still owned by this picker is withdrawn here; a newer
            -- request that already superseded it keeps its own action.
            local token = plugin._bt_connect_attempt
            if not (hooks and type(token) == "table" and token.on_canceled == hooks.canceled) then return end
            plugin._bt_connect_attempt = nil
            local joined = hooks.joined
            if joined then
                -- A wake or automatic reconnect was already running for this pair:
                -- withdraw only the picker's wait (its callback is now inert) and
                -- give the background request back its own mode.
                if bt._restore_request == joined and hooks.manual and joined.manual == hooks.manual then
                    joined.manual = hooks.joined_manual
                    -- A link the explicit request opened in the picker's name is the
                    -- background request's again: it disconnects only what it opened.
                    joined.owns_link = hooks.joined_owns_link
                end
                return
            end
            -- The picker's own request ends here. A wake reconnect it first joined
            -- (which may have finished meanwhile) keeps its pending resume.
            local wake = hooks.wake_request
            if wake and plugin._bt_wake_request ~= wake then wake = nil end
            plugin:holdReadAlongBluetooth(nil)
            if wake and plugin._bt_wake_request == nil then plugin._bt_wake_request = wake end
        end,
        scan = function(report)
            local hooks = {}
            scan_hooks = hooks
            hooks.report = function(ok, err, kind)
                if scan_hooks ~= hooks then return end
                scan_hooks, scan_stop = nil, nil
                report(ok, err, kind)
            end
            hooks.canceled = function()
                if scan_hooks ~= hooks then return end
                scan_hooks, scan_stop = nil, nil
                picker:invalidate("canceled")
            end
            scan_stop = BtUI.btScanAndShow(plugin, nil, hooks)
            -- Another scan is already running: stay on the list.
            if not scan_stop then hooks.report(false) end
        end,
        cancel_scan = function()
            local stop = scan_stop
            scan_hooks, scan_stop = nil, nil
            if stop then stop() end
        end,
        render = function(_, previous)
            if not dialog then return end
            dialog.item_table = picker:itemTable()
            dialog:update(previous)
        end,
        on_close = function(reason)
            if plugin._headphone_picker == picker then plugin._headphone_picker = nil end
            if dialog then dialog:dismiss() end
            if reason ~= "connected" and opts.on_dismissed then opts.on_dismissed(reason) end
        end,
    }
    plugin._headphone_picker = picker
    local ok, err = pcall(function()
        picker:open(opts.initial, opts.failure)
        local Dialog = BtUI._headphonedialog or loadModule("headphonedialog")
        local built = Dialog:new{ picker = picker }
        -- Compatibility with the stock Menu interface that older host tests drive.
        built.item_table = picker:itemTable()
        dialog = built
        UIManager:show(dialog, "ui", dialog.dimen)
    end)
    if not ok then
        -- A half-built picker must not block the next one or keep a sentence queued.
        logger.warn("BtUI: could not open the headphone picker:", err)
        dialog = nil
        picker:invalidate("error")
        if plugin._headphone_picker == picker then plugin._headphone_picker = nil end
        -- Say so, or Play looks dead.
        UIManager:show(InfoMessage:new{ text = _("Couldn’t open the headphone list. Try again."), timeout = 3 })
        return nil
    end
    return picker, dialog
end

-- `hooks` (optional, native stack only) lets the headphone picker own the feedback:
--   hooks.report(ok, err, kind)  scan finished; kind is "power" when the radio is off
--   hooks.canceled()             Off, suspend or close stopped the scan
-- Returns a function that stops this scan quietly, or nil when no scan started.
function BtUI.btScanAndShow(plugin, on_scanned, hooks)
    local bt = plugin.bt_manager
    local native = bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth()
    if native and (plugin._bt_scan or plugin._bt_closed or plugin._bt_suspended) then return end
    if not native then hooks = nil end

    -- Older platforms keep their existing synchronous power path.
    if not native and not bt:isPowered() then
        local ok = bt:powerOn()
        if not ok then
            local msg
            if Device.isKobo and Device:isKobo() and bt:getStackType() == "bluez" then
                msg = _("Could not power on Bluetooth.\n\nOn some Kobo models, the Bluetooth hardware must first be initialized by the stock reading software. Please exit Fern, pair your headphones in the Kobo library, then return to Fern.")
            else
                msg = _("Could not power on Bluetooth.")
            end
            UIManager:show(InfoMessage:new{
                text = msg,
                timeout = 8,
            })
            return
        end
    end

    if not hooks then
        UIManager:show(InfoMessage:new{
            text = _("Scanning for Bluetooth devices…\n\nPlease wait 8 seconds."),
            timeout = 2,
        })
    end

    local discovering = false
    local function stopScan()
        if discovering then bt:stopDiscovery() end
        discovering = false
        plugin._bt_scan = nil
    end
    local cancel = stopScan
    if hooks then
        -- Lifecycle cancellation (_cancelBluetoothWork) also tells the picker.
        cancel = function()
            stopScan()
            if hooks.canceled then hooks.canceled() end
        end
    end
    if native then plugin._bt_scan = cancel end
    -- Run the scan in a deferred callback so the InfoMessage can render.
    local function active() return plugin._bt_scan == cancel end
    local function scan(powered)
        if native and not active() then return end
        if not powered then
            stopScan()
            if hooks then
                hooks.report(false, _("Could not turn Bluetooth on. Check Bluetooth on Kobo Home."), "power")
                return
            end
            UIManager:show(InfoMessage:new{
                text = _("Could not turn Bluetooth on. Check Bluetooth on Kobo Home."),
                timeout = 4,
            })
            return
        end
        discovering = bt:startDiscovery()
        if native and not discovering then
            stopScan()
            if hooks then
                hooks.report(false, _("Could not scan for headphones. Try again."))
                return
            end
            UIManager:show(InfoMessage:new{ text = _("Could not scan for headphones. Try again."), timeout = 4 })
            return
        end
        UIManager:scheduleIn(8, function()
            if native and not active() then return end
            if native then stopScan() else bt:stopDiscovery() end
            if hooks then
                hooks.report(true)
                return
            end
            if on_scanned then
                on_scanned()
                return
            end
            local devices = liveAudioDevices(bt)
            local lines = {}
            for _, dev in ipairs(devices) do
                local tag = ""
                if dev.connected then
                    tag = " [*]"
                elseif dev.paired then
                    tag = " ✓"
                end
                local name = dev.name ~= "" and dev.name or dev.address
                table.insert(lines, name .. tag)
            end
            if #lines == 0 then
                table.insert(lines, _("No audio devices found."))
            end
            UIManager:show(InfoMessage:new{
                text = _("Scan complete:\n\n") .. table.concat(lines, "\n")
                    .. _("\n\nOpen the Bluetooth menu to connect."),
                timeout = 6,
            })
        end)
    end
    UIManager:scheduleIn(0.5, function()
        if native and not active() then return end
        if native and not bt:isPowered() then
            bt:powerOnReadAlong(active, scan)
        else
            scan(true)
        end
    end)
    return function()
        if not native or active() then stopScan() end
    end
end

-- ── BT Disconnect Watcher ────────────────────────────────────────────

-- Start a low-frequency Bluetooth disconnect watcher while read-along
-- is active.  It checks, via D-Bus, whether any audio-related BT
-- device is still connected, and shows a notification if everything
-- disconnects.  Runs only while this plugin is in use to avoid
-- unnecessary battery drain.
--- Warn when the output is routed to Bluetooth but nothing is connected.
--
-- A paired-but-disconnected device is otherwise indistinguishable from a
-- broken player: no link means no sink, nothing holds the audio socket, the
-- pipeline stalls, and the only symptom is silence.
--
-- This is the case the disconnect watcher cannot see, because that watcher
-- only fires on a connected -> disconnected transition and stays quiet for a
-- device that was already gone when playback began.
--
-- Fires only when the route really is Bluetooth and no audio device is
-- connected, so a user on the built-in speaker is never nagged.  Honours
-- bt_disconnect_check as the off switch and warns once per playback rather
-- than once per tick.
--
-- @tparam table plugin  Audiobook widget container
-- @tparam boolean routed_to_bt  Whether this playback's audio goes to a
--   Bluetooth sink. There is no single signal for that in the plugin: the
--   read-aloud path knows it from `tts_engine.audio_player_type` being
--   "gst-bt" or "bluealsa", and the media path from its persistent pipeline
--   being the A2DP sink. Callers pass whichever applies.
-- @treturn bool  True when the warning was shown
function BtUI.warnIfBtRouteSilent(plugin, routed_to_bt)
    local bt = plugin and plugin.bt_manager
    if not bt or not routed_to_bt then return false end

    if bt:anyAudioDeviceConnected() then
        -- A live device clears the flag so a later drop warns again.
        plugin._bt_silent_warned = nil
        return false
    end
    return BtUI._showBtSilentDialog(plugin)
end

--- Show the "no Bluetooth device connected" dialog, once per playback.
--
-- Split from the route check because the disconnect watcher is only running
-- while a Bluetooth route is active, so it needs the dialog without that gate.
--
-- Returns silently on Kindle (its BT is OS-managed and cannot be enumerated)
-- and when the user has turned the advisory off, so every caller can invoke it
-- without repeating those conditions.
--
-- @tparam table plugin  Audiobook widget container
-- @treturn bool  True when the dialog was shown
function BtUI._showBtSilentDialog(plugin)
    local bt = plugin and plugin.bt_manager
    if not bt then return false end
    if bt:getStackType() == "kindle" then return false end
    -- bt_disconnect_check is the existing off switch for Bluetooth advisories,
    -- reused here so there is one setting rather than two.
    if plugin:getSetting("bt_disconnect_check", 30) == 0 then return false end
    if plugin._bt_silent_warned then return false end
    -- The headphone picker already explains the missing route.
    if plugin._headphone_picker and plugin._headphone_picker:isOpen() then return false end
    plugin._bt_silent_warned = true

    local name = plugin:getSetting("bt_device_name", nil)
    local address = plugin:getSetting("bt_device_addr", nil)

    local ButtonDialog = require("ui/widget/buttondialog")
    local buttons = {}

    if address then
        table.insert(buttons, {{
            text = name and T(_("Reconnect %1"), name) or _("Reconnect"),
            callback = function()
                UIManager:close(plugin._bt_silent_dialog)
                if bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth() then
                    BtUI.btQuickConnect(plugin, {address = address, name = name or address, paired = true})
                    return
                end
                UIManager:show(InfoMessage:new{
                    text = name and T(_("Reconnecting to %1..."), name)
                        or _("Reconnecting..."),
                    timeout = 2,
                })
                local ok, err = bt:connect(address)
                UIManager:show(InfoMessage:new{
                    text = ok and (name and T(_("Connected to %1."), name)
                            or _("Connected."))
                        or (err or _("Could not reconnect. Turn the speaker on and try again.")),
                    timeout = ok and 2 or 6,
                })
                -- Let a later attempt warn again if it did not take.
                if ok then plugin._bt_silent_warned = nil end
            end,
        }})
    end

    table.insert(buttons, {{
        text = _("Play anyway"),
        callback = function() UIManager:close(plugin._bt_silent_dialog) end,
    }})

    -- Name it only when Bluetooth is actually on; otherwise the honest
    -- statement is that it is off, and the reconnect button simply fails.
    local powered = bt:isPowered()
    local title
    if not powered then
        title = _("Bluetooth is off, so you will not hear anything.")
    elseif name then
        title = T(_("Bluetooth is on but %1 is not connected, so you will not hear anything."), name)
    else
        title = _("Bluetooth is on but no audio device is connected, so you will not hear anything.")
    end

    plugin._bt_silent_dialog = ButtonDialog:new{
        title = title,
        buttons = buttons,
    }
    UIManager:show(plugin._bt_silent_dialog)
    logger.warn("BtUI: no connected BT audio device, warned (powered:",
        tostring(powered), "device:", name or "none", ")")
    return true
end

function BtUI.startWatcher(plugin)
    -- On Kindle, we can't enumerate BT devices via BlueZ, so the
    -- disconnect watcher would always report "no devices". Skip it.
    if plugin.bt_manager:getStackType() == "kindle" then return end
    local interval = plugin:getSetting("bt_disconnect_check", 30)
    if interval == 0 then
        return  -- user disabled the alert
    end
    if plugin._bt_disconnect_watching then
        return
    end
    plugin._bt_disconnect_watching = true
    plugin._bt_last_connected = nil
    BtUI._scheduleBTDisconnectCheck(plugin)
end

function BtUI.stopWatcher(plugin)
    plugin._bt_disconnect_watching = false
end

function BtUI._scheduleBTDisconnectCheck(plugin)
    if not plugin._bt_disconnect_watching then
        return
    end
    -- Check at a coarse interval to keep overhead and wakeups low.
    local interval = plugin:getSetting("bt_disconnect_check", 30)
    if interval == 0 then
        plugin._bt_disconnect_watching = false
        return
    end
    UIManager:scheduleIn(interval, function()
        if not plugin._bt_disconnect_watching then
            return
        end

        local any_connected = plugin.bt_manager:anyAudioDeviceConnected()

        if plugin._bt_last_connected == nil then
            plugin._bt_last_connected = any_connected
            -- The watcher only runs while a Bluetooth route is active, so a
            -- device that was already gone when playback began has no
            -- transition to detect and the baseline is the only chance to say
            -- so.  Without this the plugin plays into silence and explains
            -- nothing, which is exactly how it fails in the field.
            if not any_connected then
                BtUI._showBtSilentDialog(plugin)
            end
        elseif plugin._bt_last_connected and not any_connected then
            plugin._bt_last_connected = any_connected
            local name = plugin:getSetting("bt_device_name", nil)
            UIManager:show(InfoMessage:new{
                text = name
                    and T(_("Bluetooth audio device %1 disconnected."), name)
                    or _("Bluetooth audio device disconnected."),
                timeout = 4,
            })
        else
            plugin._bt_last_connected = any_connected
        end

        -- Reschedule next check while watcher is active
        if plugin._bt_disconnect_watching then
            BtUI._scheduleBTDisconnectCheck(plugin)
        end
    end)
end

return BtUI
