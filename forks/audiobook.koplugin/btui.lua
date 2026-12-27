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
-- The name shown for a device (a Fern nickname or its own name): btnames.lua.
local BtNames = dofile((debug.getinfo(1, "S").source:match("^@(.*/)[^/]*$") or "./") .. "btnames.lua")

-- Only the window changes. A notice never owns the Bluetooth operation.
local function bluetoothWindow(spec)
    local W = package.loaded.fern_window
    spec.kind = "status"
    local win = W.frame(spec)
    -- Rotation dismisses the old bounds without flashing them.
    function win:onSetDimensions() self:close("resize") end
    local closed = spec.onClose
    function spec.onClose(reason)
        local rules = package.loaded.kobo_popup_rules
        if reason ~= "resize" and reason ~= "timeout"
                and rules and rules.overReader and rules.overReader() then
            UIManager:setDirty(nil, "flashui", win.dimen)
        end
        if closed then closed() end
    end
    return win
end

-- Scroll long notices instead of adding controls that would take a tap.
local function noticeBody(c, x, y, width, m, room)
    local text = c:box(c.spec.body, m.text, width - 12)
    local view = c:limitText(text, room - 2*m.top)
    c.noticeScroll = view ~= text and view or nil
    c:place(view, x, y + m.top)
    return view:getSize().h + 2*m.top
end

local function notice(options)
    if package.loaded.fern_window then
        local win = bluetoothWindow{
            title = options.title or _("Bluetooth"), icon = options.header_icon or "bluetooth",
            body = options.label and options.label .. "\n" .. options.detail or options.text,
            buildBody = noticeBody,
            tap_close = true, onClose = options.dismiss_callback,
        }
        win.honor_silent_mode = true
        function win:onKeyPress(key)
            if self.noticeScroll and self.noticeScroll:onKeyPress(key) then return true end
            return self:onBack()
        end
        -- Only expiry and rotation skip the reader's close refresh. Start
        -- on Show so silent mode sets no timer. The frame clears it on close.
        local show = win.onShow
        function win:onShow()
            show(self)
            if self.closed or self.expire then return end
            self.expire = function() self:close("timeout") end
            UIManager:scheduleIn(options.timeout, self.expire)
        end
        return win
    end
    local dialogs = package.loaded.fern_dialogs_shared
    if dialogs then
        options.width = dialogs.unit(338)
        options.alignment = options.alignment or "center"
    end
    return InfoMessage:new(options)
end

local function hasFernStatusBar()
    local Sign = package.loaded.kobo_status_sign
    return type(Sign) == "table" and type(Sign.show) == "function"
end

local BtUI = { names = BtNames }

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
            radio = true,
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
            return T(_("BT: %1"), BtNames.display(dev.address, dev.name))
        end
    end
    -- Powered but nothing connected
    local saved = plugin:getSetting("bt_device_name", nil)
    if saved then
        return T(_("BT: %1 (not connected)"), BtNames.display(plugin:getSetting("bt_device_addr", nil), saved))
    end
    return _("Bluetooth (on)")
end

local function deviceStatus(dev)
    return dev.connected and _("Connected") or dev.paired and _("Paired") or _("New")
end

-- Back can replace the entire menu while power or discovery is pending.
-- Resolve the live page (including a parent under Disconnect alert) on delivery.
local function openSettings(plugin)
    local covered = false
    for widget in UIManager:topdown_widgets_iter() do
        local panel = widget.item_table and widget or widget[1]
        if panel and not panel.closed then
            local menu = panel.item_table
            if menu and menu._bt_owner == plugin then return menu, panel, covered end
            for _, parent in ipairs(panel.item_table_stack or {}) do
                if parent._bt_owner == plugin then return parent, panel, true end
            end
        end
        covered = covered or not widget.invisible
    end
end

local function refreshSettings(plugin, waking)
    if plugin._bt_closed or plugin._bt_suspended then return end
    local menu, panel, covered = openSettings(plugin)
    if menu then
        menu._bt_refresh(panel, waking, covered)
        return true
    end
end

-- A retry can arrive before the cancelled scan's adapter has registered.
-- Keep a single request on the shared worker and pass it to that retry.
local function prepareScanPower(plugin, hooks)
    local bt = plugin.bt_manager
    local power = plugin._bt_pending_scan_power
    plugin._bt_pending_scan_power = nil
    if not power or power.worker ~= bt._readalong_power
            or power.action ~= plugin:currentReadAlongBluetoothAction() then
        power = { action = plugin:currentReadAlongBluetoothAction() }
    end
    hooks.power = power
    power.done = nil
    -- A request that Off or its reader withdrew stays listed until Bluetooth is on. It is nobody else's. An answered
    -- Play and On say so themselves (keepBluetoothOn).
    local function shared()
        for _, request in ipairs(power.worker or {}) do
            if request.active ~= power.active and request.active() then return true end
        end
    end
    -- While Bluetooth is held off by hand, a turn-on or restore still under way is wanted by nobody.
    local function ownsPower()
        return power.borrowed and power.action == plugin:currentReadAlongBluetoothAction()
            and not plugin:bluetoothKeptOn() and not shared()
            and not bt._restore_request and (not plugin._bt_restore_pending or plugin:bluetoothTurnedOffByUser())
            and not plugin._bt_scan and not plugin._bt_suspended
            and (not plugin._bt_closed or plugin:bluetoothTurnedOffByUser())
    end
    hooks.canceled = function()
        -- An Off by hand holds after its window closes too: a scan that ends with it takes its power along.
        if (hooks.by_user or plugin._bt_closed) and ownsPower() then
            if power.worker and bt._readalong_power == power.worker and not bt:isPowered() and not plugin._bt_closed then
                plugin._bt_pending_scan_power = power
            else
                hooks.gave_back = true
                if plugin:giveBluetoothBack() then return hooks.report() end
                return hooks.report(false, _("Could not turn Bluetooth off."))
            end
        end
        hooks.report()
    end
    hooks.powerOn = function(active, done)
        power.done = done
        if power.worker and bt._readalong_power == power.worker then return end
        if (bt._readalong_power or bt._restore_request or plugin._bt_restore_pending)
                and not plugin:bluetoothTurnedOffByUser() then
            return bt:powerOnReadAlong(active, done)
        end
        power.borrowed = true
        power.active = function()
            if plugin._bt_pending_scan_power == power then
                if ownsPower() then return true end
                -- The manager drops this request. A later scan must join
                -- any remaining user as a new request.
                plugin._bt_pending_scan_power = nil
            end
            local scan = plugin._bt_settings_scan
            return scan and scan.power == power
        end
        bt:powerOnReadAlong(power.active, function(ok)
            if plugin._bt_pending_scan_power == power then
                plugin._bt_pending_scan_power = nil
                if ownsPower() then
                    local off = plugin:giveBluetoothBack()
                    if refreshSettings(plugin) and not off then
                        UIManager:show(notice{ text = _("Could not turn Bluetooth off."), timeout = 4 })
                    end
                end
            elseif power.done then
                power.done(ok)
            end
        end)
        power.worker = bt._readalong_power
    end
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
    local auto_option = bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth()

    -- Power toggle
    table.insert(menu, {
        kobo_icon = "power",
        text = powered and _("Turn Bluetooth off") or _("Turn Bluetooth on"),
        keep_menu_open = auto_option,
        callback = function(panel)
            local in_settings = auto_option and panel and panel.item_table == menu
            if powered then
                if auto_option then
                    -- This also cancels discovery. Refresh only after powerOff.
                    local scan = plugin._bt_settings_scan
                    if scan then scan.turning_off = true end
                    plugin:holdReadAlongBluetooth(true, "off")
                end
                local off = bt:powerOff()
                if off and not auto_option then plugin:setSetting("bt_device_addr", nil) end
                if in_settings then
                    refreshSettings(plugin)
                    if off then return end
                end
                UIManager:show(notice{
                    text = off and _("Bluetooth turned off.") or _("Could not turn Bluetooth off."),
                    timeout = 2,
                })
            else
                if bt.waitForWakeWrite then bt.waitForWakeWrite("Bluetooth on") end
                -- Explicit On takes ownership even before its deferred callback.
                plugin._bt_pending_scan_power = nil
                plugin:keepBluetoothOn(true)
                local restoring_saved
                local function finish(ok)
                    plugin:liftBluetoothHold(not ok)
                    if ok then
                        if auto_option and not restoring_saved and bt:autoReadAlongBluetoothEnabled(plugin) then
                            bt:restoreSavedDevice(plugin)
                        end
                        if in_settings then return refreshSettings(plugin) end
                        UIManager:show(notice{
                            text = _("Bluetooth is on."),
                            timeout = 2,
                        })
                    else
                        if in_settings and not refreshSettings(plugin) then return end
                        local msg
                        if auto_option then
                            msg = _("Could not turn Bluetooth on. Check Bluetooth on Kobo Home.")
                        elseif Device.isKobo and Device:isKobo() and bt:getStackType() == "bluez" then
                            msg = _("Failed to power on Bluetooth.\n\nOn some Kobo models, the Bluetooth hardware must first be initialized by the stock reading software. Please exit Fern, pair your audio device in Kobo Home, then return to Fern.\n\nIf Bluetooth was already working in the Kobo library, generate a bug report (Audiobook > Generate bug report) and share it on GitHub.")
                        else
                            msg = _("Failed to power on Bluetooth.")
                        end
                        UIManager:show(notice{
                            text = msg,
                            timeout = auto_option and 4 or 8,
                        })
                    end
                end
                UIManager:show(notice{ text = _("Turning Bluetooth on…"), timeout = 2 })
                if auto_option then
                    local action = plugin:currentReadAlongBluetoothAction()
                    local pending = bt._restore_request
                    -- The shared power callback may finish this restore before ours runs.
                    restoring_saved = pending and (pending.reconnect_saved or pending.manual)
                        and pending.addr == plugin:getSetting("bt_device_addr")
                    UIManager:scheduleIn(0.1, function()
                        bt:powerOnReadAlong(function() -- also when its window has closed since
                            return not plugin._bt_suspended and plugin:currentReadAlongBluetoothAction() == action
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
            kobo_panel_label = _("Auto-enable for read-along"),
            kobo_icon = "bt",
            checked_func = function() return bt:autoReadAlongBluetoothEnabled(plugin) end,
            callback = function()
                -- The wake's reconnect reads the setting right after its write.
                if bt.waitForWakeWrite then bt.waitForWakeWrite("Auto-enable for read-along") end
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
            help_text = _("Turn Bluetooth on when Fern starts or wakes so your audio device can reconnect. Turning Bluetooth off by hand pauses this until you reopen Fern or turn it on again."),
        })
    end
    if not powered and not auto_option then return menu end

    -- The settings row owns only its own scan. The picker and quick panel
    -- keep their separate progress and cancellation callbacks.
    local scan = {
        kobo_icon = "search",
        keep_menu_open = auto_option,
    }
    local function scanLabel()
        local running = plugin._bt_settings_scan
        scan.kobo_panel_label = running and _("Scanning for devices…") or _("Scan for devices…")
        scan.mandatory = running and _("Cancel") or nil
        scan.text = running and (scan.kobo_panel_label .. " " .. scan.mandatory) or _("Scan for new devices...")
    end
    scanLabel()
    scan.callback = function(panel)
        if not (auto_option and panel and panel.item_table == menu) then
            BtUI.btScanAndShow(plugin)
            return
        end
        local running = plugin._bt_settings_scan
        if running and running.cancel == plugin._bt_scan then
            running.by_user = true
            running.cancel()
            return
        end
        local hooks = {}
        local function finished(ok, err)
            plugin._bt_settings_scan = nil
            if not hooks.turning_off and refreshSettings(plugin) and err then
                UIManager:show(notice{ text = err, timeout = 4 })
            end
        end
        hooks.report, hooks.canceled = finished, finished
        if BtUI.btScanAndShow(plugin, nil, hooks) then
            if not powered then
                hooks.started = function() refreshSettings(plugin) end
            end
            if not powered or plugin._bt_pending_scan_power or bt._readalong_power then prepareScanPower(plugin, hooks) end
            plugin._bt_settings_scan = hooks
            hooks.cancel = plugin._bt_scan
            scanLabel()
            panel:updateItems()
        end
    end
    table.insert(menu, scan)

    -- Replace just the variable rows. main.lua appends the remaining
    -- settings after these controls, and Back retains this table.
    local first_device_row = #menu + 1
    local devices, count = {}, 0
    local function loadDevices()
        for i = first_device_row + count - 1, first_device_row, -1 do table.remove(menu, i) end
        devices = powered and liveAudioDevices(bt) or {}
        count = #devices
        if count == 0 and powered then
            count = 1
            table.insert(menu, first_device_row, {
                text = _("No devices found"),
                kobo_panel_label = _("No devices found"),
                enabled = false,
            })
        end
        for i, dev in ipairs(devices) do
            local label = BtNames.display(dev.address, dev.name)
            table.insert(menu, first_device_row + i - 1, {
                kobo_icon = "headphones",
                kobo_panel_label = label,
                mandatory_func = function() return deviceStatus(dev) end,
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
    end
    loadDevices()

    if auto_option then
        local function refreshDevices(first, last)
            if #devices == 0 then return false end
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

        menu._bt_owner = plugin
        plugin._bt_refresh_settings = refreshSettings
        local scheduled
        local function schedule(waking)
            if scheduled then return end
            if #devices > 0 or (not powered and (waking or bt._readalong_power or bt._restore_request)) then
                scheduled = true
                UIManager:scheduleIn(3, menu._bt_poll)
            end
        end
        menu._bt_poll = function()
            scheduled = nil
            if plugin._bt_closed or plugin._bt_suspended then return end
            local current, panel, covered = openSettings(plugin)
            if current ~= menu then return end
            if not powered then
                if bt:isPowered() then return menu._bt_refresh(panel) end
            elseif not covered then
                -- Fern pages can have different lengths. Stock TouchMenu uses a fixed page size.
                local first = panel.kobo_first_row or panel.perpage and (panel.page - 1) * panel.perpage + 1
                local last = first and first + panel.perpage - 1
                if (not first or (last >= first_device_row and first < first_device_row + #devices))
                        and refreshDevices(first, last) then
                    panel:updateItems()
                end
            end
            schedule()
        end
        schedule()

        menu._bt_refresh = function(panel, waking, covered)
            local current = bt:isPowered()
            if waking and current == powered and not scan.mandatory then
                -- An unchanged page may only owe its suspended route check.
                if not scheduled and not covered and refreshDevices() then panel:updateItems() end
                schedule(true)
                return
            end
            powered = current
            menu[1].text = powered and _("Turn Bluetooth off") or _("Turn Bluetooth on")
            scanLabel()
            scan.separator = nil
            loadDevices()
            menu[first_device_row + count - 1].separator = true
            schedule(waking)
            if panel.item_table == menu then panel:updateItems() end
        end
    end

    return menu
end

-- A confirmed connection: remember the pair, re-probe the player, dismiss the
-- caller's dialog, start a waiting sentence, and listen for media buttons.
-- The Choose a device dialog also runs this when headphones become ready
-- in the background, so both paths start narration the same way.
local function connectedTo(plugin, address, original, name, action, on_connected, dismiss, feedback)
    local bt = plugin.bt_manager
    -- Remember this as the preferred device
    plugin:setSetting("bt_device_addr", address)
    plugin:setSetting("bt_device_name", original)

    -- Re-probe audio player now that Bluetooth is connected and bluealsa
    -- may have been started by connect().
    local engine = plugin.tts_engine
    if engine then
        engine._cached_player = nil
        engine._no_real_audio_output = false
        engine.player_cmd = engine:findAudioPlayer()
    end

    -- Check if there's an actual audio output path to this Bluetooth device.
    -- On BlueZ Kobo without mtkbtmwrpcaudiosink, audio won't reach
    -- the headphones even if the connection succeeds.
    local has_bt_audio = engine and (
        engine.audio_player_type == "gst-bt"
        or engine.audio_player_type == "android"
        or engine.audio_player_type == "bluealsa")
    -- Dismiss the picker before any playback or notice, so one outcome
    -- never leaves two feedback layers on screen.
    if dismiss and dismiss(true) == false then return end
    -- The browser lacks a text-to-speech engine, and Kobo's native PulseAudio
    -- path checks the headphone sink when audiobook playback starts.
    local starts_playback = action and on_connected and on_connected(address)
    -- The reader shows its own loading notice for a queued sentence.
    if feedback then
        feedback(true)
    elseif not starts_playback then
        if has_bt_audio or not engine or (Device:isKobo() and bt:hasNativePulse()) then
            if not hasFernStatusBar() then
                UIManager:show(notice{
                    text = T(_("Connected to %1."), name),
                    timeout = 2,
                })
            end
        else
            logger.warn("BtUI: BT connected but no BT audio sink found")
            UIManager:show(notice{
                text = T(_("Connected to %1.\n\nNote: no Bluetooth audio sink was detected on this device. Audio may play through the internal speaker only.\n\nIf you hear no sound, your device model may not support Bluetooth audio streaming."), name),
                timeout = 8,
            })
        end
    end
    -- Scan for AVRCP media control input device (may appear after connect)
    UIManager:scheduleIn(2.0, function()
        if action and not plugin:allowReadAlongBluetooth(action) then return end
        -- The plugin's own instance: a fresh copy of the module took
        -- over the key handlers with no plugin behind them, so every
        -- later button press was dropped. Not started yet: Play does it.
        BtUI.reattachMediaButtons(plugin, address)
    end)
end

--- Quick connect/disconnect: tap on a device row in the BT menu.
-- `hooks` (optional) lets the Choose a device dialog own all feedback for one attempt:
--   hooks.report(ok, err, kind)  result; kind is "power" when the radio is off
--   hooks.canceled()             another request, Off, suspend or close canceled it
--   hooks.progress(step)         "pairing" before background pairing, then "connecting"
-- With hooks no InfoMessage is shown for the connecting or failed states.
-- btui records on `hooks.joined` the background reconnect this attempt joined, so
-- the picker's Cancel can detach from it without ending it.
-- `feedback` reports the result to the status popup without changing the
-- connect, pairing or radio-power choices made by this action.
function BtUI.btQuickConnect(plugin, dev, touchmenu_instance, on_connected, for_playback, intent, hooks, feedback)
    local bt = plugin.bt_manager
    local target = intent or dev
    local address = target.address
    -- `original` is saved and matched (bt_device_name); `name` is only shown.
    local original = BtNames.original(address, target.name)
    local name = BtNames.display(address, target.name)
    local disconnect, paired = target.connected, target.paired
    local native = bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth()

    -- A new selection supersedes any outstanding NoReply recheck.
    local previous_disconnect = plugin._bt_disconnect_attempt
    plugin._bt_disconnect_attempt = nil
    if previous_disconnect and previous_disconnect.stop_query then previous_disconnect.stop_query() end
    if disconnect and not for_playback then
        -- Honor the shown Disconnect action even if the headset left meanwhile.
        local function same(addr) return type(addr) == "string" and addr:upper() == address:upper() end
        local picker = plugin._headphone_picker
        if picker and picker.selected and same(picker.selected.address) then
            BtUI.closeHeadphonePicker(plugin, "disconnect")
        end
        -- A popup can own a Connect before the manager starts its request.
        local attempt = plugin._bt_connect_attempt
        if attempt and same(attempt.address) then
            plugin._bt_connect_attempt = nil
            if attempt.stop_pairing then attempt.stop_pairing(true) end
            if attempt.on_canceled then attempt.on_canceled() end
            if plugin._bt_connect_notice == attempt then
                UIManager:close(attempt)
                plugin._bt_connect_notice = nil
            end
        end
        -- Play can be waiting on a reconnect with no device selected.
        -- Keep the list and unrelated requests alive when canceling it.
        local pending = bt._restore_request
        if native and same(plugin:getSetting("bt_device_addr")) and not plugin._headphone_picker
                and not plugin._bt_connect_attempt and (not pending or same(pending.addr)) then
            plugin:holdReadAlongBluetooth(true, "disconnect")
        elseif pending and same(pending.addr) then
            pending.owns_link = nil -- the explicit Disconnect below takes care of the link
            plugin._bt_wake_request = nil
            bt:cancelReadAlongBluetooth()
        end
        local function reported(disconnected)
            if plugin._bt_closed or plugin._bt_suspended then return end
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
            local text = T(disconnected and _("Disconnected from %1.") or _("Could not disconnect from %1. Try again."), name)
            if feedback then
                feedback(disconnected, text)
            else
                UIManager:show(notice{ text = text, timeout = 2 })
            end
            if touchmenu_instance then touchmenu_instance:updateItems() end
        end
        if bt:disconnect(address) then return reported(true) end
        -- A Disconnect with no reply (D-Bus NoReply or a timeout) often worked:
        -- ask BlueZ, in the background, before reporting a failure.
        local stack_ok, stack = pcall(bt.getStackType, bt)
        if stack_ok and (stack == "bluez" or stack == "mtk") then
            BtUI.confirmDisconnected(plugin, address, function(gone)
                if not gone then logger.warn("BtUI: disconnect not confirmed for", address) end
                reported(gone)
            end)
            return
        end
        return reported(false)
    end

    -- An explicit device selection supersedes a temporary manual-off request.
    local action
    if native then
        local pending = bt._restore_request
        -- Joining a pending attempt keeps the controller from receiving two Connect calls at once.
        if not pending or pending.addr ~= address then
            action = plugin:holdReadAlongBluetooth(false, for_playback and "list")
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
    if hooks or feedback then
        -- The caller shows progress. This token only identifies the attempt.
        connecting = { on_canceled = hooks and hooks.canceled or (feedback and function() feedback(nil) end) }
    else
        connecting = notice{
            text = T(_("Connecting to %1…\nVerifying audio…"), name),
            header_icon = "headphones", label = T(_("Connecting to %1…"), name), detail = _("Verifying audio…"),
            timeout = action and 18 or 8,
            dismiss_callback = function()
                if plugin._bt_connect_notice == connecting then plugin._bt_connect_notice = nil end
            end,
        }
        plugin._bt_connect_notice = connecting
    end
    connecting.address = address
    local previous = plugin._bt_connect_attempt
    plugin._bt_connect_attempt = connecting
    -- A same-address request joins without withdrawing the older attempt
    -- (a new address already did through holdReadAlongBluetooth): its picker
    -- must not keep waiting on a result that will never reach it.
    if type(previous) == "table" and previous.stop_pairing then previous.stop_pairing() end
    if type(previous) == "table" and previous.on_canceled then previous.on_canceled() end
    if not hooks and not feedback then UIManager:show(connecting) end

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
            if connecting.on_canceled then connecting.on_canceled() end
            return
        end
        if plugin._bt_closed or plugin._bt_suspended or hooks and hooks.valid and hooks.valid() == false then
            if connecting.on_canceled then connecting.on_canceled() end
            return
        end
        if ok then
            if action then plugin._bt_silent_warned = nil end
            if dev.address == address then dev.connected = true end
            connectedTo(plugin, address, original, name, action, on_connected, hooks and hooks.report, feedback)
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
                if feedback then
                    feedback(false, err, kind)
                elseif err then
                    UIManager:show(notice{ text = err, timeout = 4 })
                end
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
            local text = T(message, err or "unknown")
            if feedback then
                feedback(false, text)
            else
                UIManager:show(notice{ text = text, timeout = 4 })
            end
        end
        -- Refresh the menu to show updated connection state
        if touchmenu_instance then
            touchmenu_instance:updateItems()
        end
    end
    UIManager:scheduleIn(0.3, function()
        local function active()
            return plugin._bt_connect_attempt == connecting
                and not plugin._bt_closed and not plugin._bt_suspended
                and (not hooks or not hooks.valid or hooks.valid() ~= false)
                and (not action or plugin:allowReadAlongBluetooth(action))
        end
        if plugin._bt_connect_attempt ~= connecting then return end
        if not active() then
            plugin._bt_connect_attempt = nil
            closeConnecting()
            if connecting.on_canceled then connecting.on_canceled() end
            return
        end
        local pending = action and bt._restore_request
        local needs_pairing = not paired and not disconnect and not (pending and pending.addr == address)
        local linkUp
        local function afterPairing(ok, err, withdraw)
            if plugin._bt_connect_attempt ~= connecting then return end
            -- Off, suspend or close while a background pairing ran.
            if not active() then
                plugin._bt_connect_attempt = nil
                closeConnecting()
                if connecting.on_canceled then connecting.on_canceled() end
                return
            end
            if ok then
                if dev.address == address then dev.paired = true end
            elseif (hooks or feedback) and not pairedOrConnected(bt, address) then
                -- The picker reports a refused pairing at once instead of a
                -- long connect that ends in a misleading audio failure.
                logger.warn("BtUI: pairing failed:", err)
                if plugin._bt_connect_attempt ~= connecting then return end
                -- Neither strategy nor the fresh device list settled Pair.
                if withdraw then withdraw() end
                -- The picker heads this "Pairing didn’t finish" (kind "pairing").
                finish(false, _("Put the device in pairing mode, then tap Retry."), "pairing")
                return
            else
                -- Pairing may report failure but the device could still be
                -- connectable (e.g. already paired from a previous session
                -- but D-Bus Paired property lagged behind).  Try connecting
                -- anyway instead of bailing out immediately.
                logger.warn("BtUI: pairing reported failure:", err,
                            "-- attempting connect anyway")
            end
            linkUp()
        end
        local function connect(powered)
            if not active() then
                if plugin._bt_connect_attempt == connecting then finish(false) end
                return
            end
            if not powered then
                finish(false, _("Could not turn Bluetooth on. Check Bluetooth on Kobo Home."), "power")
                return
            end
            if needs_pairing then
                if hooks and hooks.progress then
                    -- Let Cancel take effect even before the worker starts.
                    hooks.progress("pairing")
                    UIManager:forceRePaint()
                    if plugin._bt_connect_attempt ~= connecting then return end
                end
                -- R83: a background bluetoothctl session on BlueZ; the UI stays live.
                if BtUI.pairInBackground(plugin, address, afterPairing) then return end
                -- A cancellable window cannot fall back to a synchronous Pair.
                if hooks or feedback then
                    return finish(false, _("Check Bluetooth in Kobo Home, then tap Retry."), "pairing")
                end
                return afterPairing(bt:pair(address))
            end
            linkUp()
        end
        linkUp = function()
            if hooks and hooks.progress then hooks.progress("connecting") end
            if needs_pairing and feedback and intent and intent.onPaired then intent.onPaired() end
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

-- Both Bluetooth settings and the status bar confirm the same address. Never
-- remove a replacement row, or clear a nickname when removing a pairing.
function BtUI.forgetDevice(plugin, address)
    if not address or plugin._bt_closed or plugin._bt_suspended then return false end
    local bt = plugin.bt_manager
    if bt.clearAudioDeviceCache then bt:clearAudioDeviceCache() end
    for _, dev in ipairs(bt:listAudioDevices() or {}) do
        if dev.address == address and dev.paired then
            if not bt:remove(address) then return false end
            if plugin.holdReadAlongBluetooth then plugin:holdReadAlongBluetooth(nil) end
            if address == plugin:getSetting("bt_device_addr", nil) then
                plugin:setSetting("bt_device_addr", nil)
                plugin:setSetting("bt_device_name", nil)
            end
            return true
        end
    end
    return false
end

function BtUI.btDeviceHoldMenu(plugin, dev, touchmenu_instance)
    local intent = { address = dev.address, name = dev.name, paired = dev.paired, connected = dev.connected }
    local function refresh()
        -- updateItems alone redraws the old names. Rebuild the variable rows
        -- on the live settings page, retaining its current page and parents.
        if refreshSettings(plugin) then return end
        if touchmenu_instance and not touchmenu_instance.closed then touchmenu_instance:updateItems() end
    end
    local function connect()
        BtUI.btQuickConnect(plugin, dev, touchmenu_instance, nil, nil, intent)
    end
    local ok, popup = pcall(function()
        return package.loaded.fern_bluetooth_popup or
            dofile(require("datastorage"):getPatchesDir() .. "/FernBluetoothPopup.lua")
    end)
    if ok and type(popup) == "table" and popup.hold then
        return popup.hold(plugin, BtUI, intent, connect, refresh)
    end

    -- Removable user patch. The native fallback must ask too.
    local ButtonDialog = require("ui/widget/buttondialog")
    local name = BtNames.display(intent.address, intent.name)
    local dialog
    local function close()
        if plugin._bt_dialog ~= dialog then return false end
        plugin._bt_dialog = nil
        UIManager:close(dialog)
        return not plugin._bt_closed and not plugin._bt_suspended
    end
    local buttons = { { { text = intent.connected and _("Disconnect") or _("Connect"),
        callback = function() if close() then connect() end end } } }
    if intent.paired then
        table.insert(buttons, { { text = _("Forget device…"), callback = function()
            if not close() then return end
            local confirm = require("ui/widget/confirmbox"):new{
                text = T(_("Forget %1?"), name) .. "\n" .. _("Its pairing is deleted from this Kobo. Pair again to use this device."),
                ok_text = _("Forget"), ok_callback = function()
                    local removed = BtUI.forgetDevice(plugin, intent.address)
                    UIManager:show(notice{ text = removed and T(_("Removed %1."), name)
                        or _("Couldn’t forget this device."), timeout = 2 })
                    refresh()
                end,
            }
            UIManager:show(confirm)
        end } })
    end
    table.insert(buttons, { { text = intent.address, enabled = false } })
    table.insert(buttons, { { text = _("Cancel"), callback = close } })
    dialog = ButtonDialog:new{ title = name, buttons = buttons }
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

-- Play waits on this dialog: headphones that become ready for audio in the
-- background (the wake reconnect, or any other source) count as a pick of that
-- pair. A running reconnect of the saved pair reports at once; a light poll,
-- every second while the dialog is open, catches every other source.
local function watchReadyHeadphones(plugin, picker, on_connected)
    local bt = plugin.bt_manager
    local watch = { active = true }
    local hooked
    local function live()
        return watch.active and picker:isOpen() and plugin._headphone_picker == picker
            and not plugin._bt_suspended and not plugin._bt_closed
    end
    local function nameOf(address)
        for _, dev in ipairs(picker.devices or {}) do
            if dev.address and dev.address:upper() == address then return dev.name end
        end
        local saved = plugin:getSetting("bt_device_addr")
        if type(saved) == "string" and saved:upper() == address then return plugin:getSetting("bt_device_name") end
        local ok, devices = pcall(bt.listAudioDevices, bt)
        for _, dev in ipairs(ok and type(devices) == "table" and devices or {}) do
            if dev.address and dev.address:upper() == address then return dev.name end
        end
    end
    local function check()
        if not live() then return end
        local ok, routes = pcall(bt.readAlongPulseRoutes, bt)
        if not ok or type(routes) ~= "table" then return end
        -- Connect has its own stereo check. Pairing may still be waiting
        -- for a response even after the new headphones are ready.
        local selected = picker.selected and picker.selected.address
        if picker.state == "connecting" and selected and routes[selected:upper()] then return end
        local saved = plugin:getSetting("bt_device_addr")
        local address = type(saved) == "string" and routes[saved:upper()] and saved:upper() or nil
        if picker.state == "pairing" and selected and routes[selected:upper()] then address = selected:upper() end
        if not address then
            for route in pairs(routes) do
                if not address or route < address then address = route end
            end
        end
        if not address then return end
        local raw = nameOf(address)
        -- Closes as a successful pick does, stopping any scan or attempt first.
        if not picker:ready(address) then return end
        -- An earlier Disconnect holds off automatic requests. Only release
        -- it once a later Play actually has a usable output.
        if not plugin:allowReadAlongBluetooth() then plugin:holdReadAlongBluetooth(false) end
        plugin._bt_silent_warned = nil
        connectedTo(plugin, address, BtNames.original(address, raw), BtNames.display(address, raw),
            plugin:currentReadAlongBluetoothAction(), on_connected)
    end
    local function hook()
        local pending = bt._restore_request
        if not pending or pending == hooked then return end
        -- Listen only to a running request for the saved pair that already waits
        -- for its route (a callback is already listed): one more listener there
        -- changes nothing else about it.
        if pending.addr ~= plugin:getSetting("bt_device_addr") or type(pending.callbacks) ~= "table"
                or #pending.callbacks == 0 then return end
        hooked = pending
        table.insert(pending.callbacks, function(ok)
            if ok then check() end
        end)
    end
    local function tick()
        if not (watch.active and picker:isOpen()) then return end
        if live() then
            hook()
            check()
        end
        if watch.active and picker:isOpen() then UIManager:scheduleIn(1, tick) end
    end
    -- A tick already scheduled finds the watch stopped and ends the poll.
    function watch.stop() watch.active = false end
    hook()
    UIManager:scheduleIn(1, tick)
    return watch
end

-- Open directly from an explicit Play request that has no usable output.
-- One dialog owns the whole flow: list → connecting → closed (stereo ready),
-- or failed (Retry / Choose another device), or power. `on_connected(address)`
-- is set only when a specific sentence waits; it runs at most once, after the
-- dialog has closed. While it waits, headphones that become ready for audio
-- elsewhere close the dialog the same way. opts (all optional):
--   initial = "power", failure = text   open straight into the power failure state
--   valid()                             false once the queued request is stale
--   on_dismissed(reason)                the picker closed without a connection
function BtUI.showPlaybackDevicePicker(plugin, on_connected, opts)
    opts = opts or {}
    if plugin._bt_closed or plugin._bt_suspended then return end
    local bt = plugin.bt_manager
    local Picker = loadModule("headphonepicker")
    BtUI.closeHeadphonePicker(plugin, "superseded")

    local dialog, picker, watch
    local attempt, scan_hooks, scan_stop
    picker = Picker.new{
        queued = on_connected ~= nil,
        list = function() return liveAudioDevices(bt) end,
        valid = opts.valid,
        connect = function(dev, report, progress)
            local hooks = { progress = progress, valid = opts.valid }
            attempt = hooks
            hooks.report = function(ok, err, kind)
                if attempt ~= hooks then return false end
                attempt = nil
                return report(ok, err, kind)
            end
            hooks.canceled = function()
                if attempt ~= hooks then return end
                attempt = nil
                picker:invalidate("canceled")
            end
            local intent = { address = dev.address, name = dev.name, paired = dev.paired, connected = dev.connected }
            BtUI.btQuickConnect(plugin, dev, nil, on_connected, true, intent, hooks)
        end,
        cancel_connect = function(reason)
            local hooks = attempt
            attempt = nil
            -- Only an attempt still owned by this picker is withdrawn here; a newer
            -- request that already superseded it keeps its own action.
            local token = plugin._bt_connect_attempt
            if not (hooks and type(token) == "table" and token.on_canceled == hooks.canceled) then return end
            plugin._bt_connect_attempt = nil
            if token.stop_pairing then
                token.stop_pairing(reason == "cancel" or reason == "disconnect" or reason == "suspend" or reason == "closed")
            end
            -- Before Connect starts there is no route to cancel. Invalidating
            -- the token already ends our work. A global hold here would also
            -- cancel an independent scan or an explicit On started since.
            if picker.state == "pairing" and not hooks.joined then return end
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
            -- Keep power for an active connection request before its owner
            -- clears it. The early Connecting display alone is not a request.
            local pending = bt._restore_request
            if hooks.manual and pending and pending.manual == hooks.manual then
                plugin:keepBluetoothOn()
            end
            plugin:holdReadAlongBluetooth(nil)
            if wake and plugin._bt_wake_request == nil then plugin._bt_wake_request = wake end
        end,
        scan = function(report)
            local hooks = { by_list = true }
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
        on_close = function(reason, was)
            if watch then watch.stop() end
            if plugin._headphone_picker == picker then plugin._headphone_picker = nil end
            if dialog then dialog:dismiss() end
            if reason ~= "connected" and opts.on_dismissed then opts.on_dismissed(reason) end
            plugin:deviceListClosed(reason, was)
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
        UIManager:show(notice{ text = _("Couldn’t open the device list. Try again."), timeout = 3 })
        return nil
    end
    if on_connected then watch = watchReadyHeadphones(plugin, picker, on_connected) end
    return picker, dialog
end

-- `hooks` (optional, native stack only) lets the Choose a device dialog own the feedback:
--   hooks.powerOn(active, done)  optional settings-owned power request
--   hooks.started()               discovery began, including after powering on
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
                msg = _("Could not power on Bluetooth.\n\nOn some Kobo models, the Bluetooth hardware must first be initialized by the stock reading software. Please exit Fern, pair your audio device in Kobo Home, then return to Fern.")
            else
                msg = _("Could not power on Bluetooth.")
            end
            UIManager:show(notice{
                text = msg,
                timeout = 8,
            })
            return
        end
    end

    if not hooks then
        UIManager:show(notice{
            title = _("Searching for devices"),
            text = _("Searching…"),
            timeout = 2,
        })
    end

    local discovering, hold = false, nil
    local function stopScan()
        -- Ending the held session ends BlueZ's discovery (R83).
        if hold then hold(); hold = nil end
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
            -- An Off by hand writes for itself first. Each write that fails holds the screen: one for each Cancel.
            if not hooks.gave_back then UIManager:nextTick(function() plugin:bluetoothGivenUp() end) end
        end
    end
    if native then plugin._bt_scan = cancel end
    -- Run the scan in a deferred callback so the notice can render.
    local function active() return plugin._bt_scan == cancel end
    local function scan(powered)
        if native and not active() then return end
        if not powered then
            stopScan()
            if hooks then
                hooks.report(false, _("Could not turn Bluetooth on. Check Bluetooth on Kobo Home."), "power")
                return
            end
            UIManager:show(notice{
                text = _("Could not turn Bluetooth on. Check Bluetooth on Kobo Home."),
                timeout = 4,
            })
            return
        end
        discovering = bt:startDiscovery()
        -- StartDiscovery through dbus-send ends with that process: hold it
        -- in a bluetoothctl session for the whole scan.
        if discovering then hold = BtUI.holdDiscovery(bt) end
        if native and not discovering then
            stopScan()
            if hooks then
                hooks.report(false, _("Could not scan for devices. Try again."))
                return
            end
            UIManager:show(notice{ text = _("Could not scan for devices. Try again."), timeout = 4 })
            return
        end
        UIManager:scheduleIn(8, function()
            if native and not active() then return end
            if native then
                stopScan()
                plugin:keepBluetoothOn(false, hooks and hooks.by_list) -- it ran to its end: whoever gives up later leaves Bluetooth on
            else
                if hold then hold(); hold = nil end
                bt:stopDiscovery()
            end
            if hooks then
                hooks.report(true)
                return
            end
            if on_scanned then
                on_scanned()
                return
            end
            local devices = liveAudioDevices(bt)
            if package.loaded.fern_window then
                local lines = {}
                for _, dev in ipairs(devices) do
                    lines[#lines+1] = BtNames.display(dev.address, dev.name) .. "\n" .. deviceStatus(dev)
                end
                UIManager:show(notice{
                    title = _("Scan complete"), timeout = 6,
                    text = #lines > 0 and table.concat(lines, "\n\n") or _("No devices found"),
                })
                return
            end
            local lines = {}
            local fern = package.loaded.fern_dialogs_shared
            for _, dev in ipairs(devices) do
                local tag = ""
                if fern then
                    tag = "  ·  " .. deviceStatus(dev)
                elseif dev.connected then
                    tag = " [*]"
                elseif dev.paired then
                    tag = " ✓"
                end
                table.insert(lines, BtNames.display(dev.address, dev.name) .. tag)
            end
            if #lines == 0 then
                table.insert(lines, _("No devices found"))
            end
            UIManager:show(notice{
                alignment = "left",
                text = _("Scan complete") .. "\n\n" .. table.concat(lines, "\n"),
                timeout = 6,
            })
        end)
        if hooks and hooks.started then hooks.started() end
    end
    UIManager:scheduleIn(0.5, function()
        if bt.waitForWakeWrite then bt.waitForWakeWrite("a scan") end
        if native and not active() then return end
        -- Join a turn-on that is under way, also once the adapter is on: Wi-Fi's worker turns Bluetooth off again
        -- after an Off by hand, unless somebody waits for it.
        if native and (bt._readalong_power or not bt:isPowered()) then
            if hooks and hooks.powerOn then return hooks.powerOn(active, scan) end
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
    -- The Choose a device dialog already explains the missing route.
    if plugin._headphone_picker and plugin._headphone_picker:isOpen() then return false end
    plugin._bt_silent_warned = true

    local saved = plugin:getSetting("bt_device_name", nil)
    local address = plugin:getSetting("bt_device_addr", nil)
    local name = (saved or address and BtNames.nickname(address)) and BtNames.display(address, saved) or nil

    local dialog
    local function dismiss()
        UIManager:close(dialog)
    end
    local function reconnect()
        if bt.supportsAutoReadAlongBluetooth and bt:supportsAutoReadAlongBluetooth() then
            BtUI.btQuickConnect(plugin, {address = address, name = saved or address, paired = true})
            return
        end
        UIManager:show(notice{
            text = name and T(_("Reconnecting to %1..."), name)
                or _("Reconnecting..."),
            timeout = 2,
        })
        local ok, err = bt:connect(address)
        UIManager:show(notice{
            text = ok and (name and T(_("Connected to %1."), name)
                    or _("Connected."))
                or (err or _("Could not reconnect. Turn the device on and try again.")),
            timeout = ok and 2 or 6,
        })
        -- Let a later attempt warn again if it did not take.
        if ok then plugin._bt_silent_warned = nil end
    end

    -- Name it only when Bluetooth is actually on; otherwise the honest
    -- statement is that it is off, and the reconnect button simply fails.
    local powered = bt:isPowered()
    local W = package.loaded.fern_window
    local title
    if W or package.loaded.fern_dialogs_shared then
        title = _("No audio device connected")
    elseif package.loaded.kobo_theme then
        title = _("No audio device is connected.")
    elseif not powered then
        title = _("Bluetooth is off, so you will not hear anything.")
    elseif name then
        title = T(_("Bluetooth is on but %1 is not connected, so you will not hear anything."), name)
    else
        title = _("Bluetooth is on but no audio device is connected, so you will not hear anything.")
    end

    if W then
        local actions = {}
        if address then actions[1] = W.primary(_("Reconnect"), reconnect) end
        actions[#actions+1] = { id = "play", label = _("Play anyway") }
        dialog = bluetoothWindow{
            title = title, icon = "headphones", body = address and (name or address),
            actions = actions,
            onClose = function()
                if plugin._bt_silent_dialog == dialog then plugin._bt_silent_dialog = nil end
            end,
        }
        -- Keyboard navigation starts at ×, without drawing focus before a key.
        function dialog:onNext()
            self.focus = self.focus or "close"
            return self:move(1)
        end
        function dialog:onActivate() return self:activate(self.focus or "close") end
    else
        local buttons = {}
        if address then
            table.insert(buttons, { {
                text = name and T(_("Reconnect %1"), name) or _("Reconnect"),
                callback = function() dismiss(); reconnect() end,
            } })
        end
        table.insert(buttons, { { text = _("Play anyway"), callback = dismiss } })
        local dialogs = package.loaded.fern_dialogs_shared
        dialog = require("ui/widget/buttondialog"):new{
            title = title, width = dialogs and dialogs.unit(372), buttons = buttons,
        }
    end
    plugin._bt_silent_dialog = dialog
    UIManager:show(dialog)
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
        elseif plugin._bt_last_connected ~= any_connected then
            plugin._bt_last_connected = any_connected
            if not any_connected then
                local saved = plugin:getSetting("bt_device_name", nil)
                local address = plugin:getSetting("bt_device_addr", nil)
                local name = (saved or address and BtNames.nickname(address))
                    and BtNames.display(address, saved) or nil
                UIManager:show(notice{
                    text = name
                        and T(_("Bluetooth audio device %1 disconnected."), name)
                        or _("Bluetooth audio device disconnected."),
                    timeout = 4,
                })
            end
        end

        -- Reschedule next check while watcher is active
        if plugin._bt_disconnect_watching then
            BtUI._scheduleBTDisconnectCheck(plugin)
        end
    end)
end

-- ── The active Bluetooth output (Kobo PulseAudio path) ──────────────
-- One watch per plugin follows the Bluetooth device narration plays on.
--  * While playing it asks BlueZ, in the background, whether the device is
--    connected. A move off the device that PulseAudio logged (MediaEngine)
--    is a loss only once BlueZ says the device is gone; a drop with no move
--    logged is confirmed once more a second later. A query that fails or
--    times out is no answer, never "gone".
--  * Playing or paused, until read-along stops, it compares the device's
--    button node with the one held and opens it when it is new: the kernel
--    makes a new node at every connection, so a power cycle between two
--    checks, or a return long after the pause, is caught without having seen
--    the loss. It reads one /proc file.
--  * After a loss it asks BlueZ for the return for up to 10 minutes, for the
--    "Connected" sign. Playback stays paused.
-- Nothing here waits on a child process on the UI thread.
BtUI.OUTPUT_POLL_S = 5            -- BlueZ check while playing
BtUI.OUTPUT_RECHECK_S = 1         -- a miss, or a move off the device, is asked again this soon
BtUI.OUTPUT_PAUSED_POLL_S = 3     -- button node check while paused
BtUI.OUTPUT_RETURN_WATCH_S = 600  -- BlueZ check for the return after a loss
BtUI.QUERY_DEADLINE_S = 3         -- a query still running then is killed: no answer
BtUI.QUERY_UNKNOWN_RETRIES = 5    -- quick re-asks while a move waits for an answer
local BG_POLL_S = 0.1

-- Own each command, its writer and its timers as one group. KOReader
-- gives us the PID synchronously. Set the group on both sides of fork so
-- even a stop in this same UI turn reaches it. Only collection needs UI
-- callbacks: the timer and the Fern-exit check run inside the group.
local function backgroundSession(cmd, deadline, on_done)
    local util, C = require("ffi/util"), require("ffi").C
    -- An anonymous file survives neither exit nor cancellation and cannot
    -- collide with another copy of btui loaded by the quick panel.
    local out = on_done and io.tmpfile()
    -- A watchdog alone leaves up to a second after exit for a sleeping
    -- writer to wake up and issue Pair. Check again at each command.
    local script = string.format([[
        exec </dev/null %s 2>&1
        ( sleep %d; kill -9 0 ) &
        owner=%d
        ( while kill -0 "$owner" 2>/dev/null; do sleep 1; done; kill -9 0 ) &
        send() { kill -0 "$owner" 2>/dev/null || kill -9 0; echo "$1"; }
        %s
        kill -9 0
    ]], out and "" or ">/dev/null", deadline, C.getpid(), cmd)
    local pid = util.runInSubProcess(function()
        -- Never use kill(0) outside our own group.
        if C.setpgid(0, 0) ~= 0 then C._exit(126) end
        if out and C.dup2(C.fileno(out), 1) < 0 then C._exit(126) end
        C.execl("/bin/sh", "sh", "-c", script, nil)
        C._exit(127)
    end)
    if not pid then
        if out then out:close() end
        return nil
    end
    C.setpgid(pid, pid)
    local stopped, collected = false, false
    local function poll()
        if not util.isSubProcessDone(pid) then
            UIManager:scheduleIn(BG_POLL_S, poll)
            return
        end
        collected = true
        if stopped or not on_done then return end
        local output
        if out then
            out:seek("set")
            output = out:read("*a")
            out:close()
        end
        on_done(output or "")
    end
    UIManager:scheduleIn(BG_POLL_S, poll)
    return function()
        if stopped or collected then return end
        stopped = true
        C.kill(-pid, 9)
        C.kill(pid, 9)
        if out then out:close() end
    end
end

--- Capture the exit status in the anonymous output file. A deadline or
--- owner exit kills the whole group before it can append the status.
function BtUI.runInBackground(cmd, deadline_s, on_done)
    local stop = backgroundSession(cmd .. [[; printf '\nstatus=%d\n' "$?"]], deadline_s or 3, function(out)
        local output, status = out:match("^(.*)\nstatus=(%d+)\n$")
        local fine, err = pcall(on_done, output, tonumber(status) == 0)
        if not fine then logger.warn("BtUI: background query callback failed:", err) end
    end)
    return stop ~= nil, stop
end

--- Ask BlueZ, in the background, for one boolean property of `address`
--- (Connected, Paired): on_result(true), on_result(false), or on_result(nil)
--- when there is no answer (D-Bus failed or timed out).
function BtUI.queryDeviceProperty(plugin, address, property, on_result)
    if type(address) ~= "string" or not address:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then
        on_result(nil)
        return false
    end
    local bt = plugin and plugin.bt_manager
    local dest = "org.bluez"
    if bt and bt.getStackType then
        local ok, stack = pcall(bt.getStackType, bt)
        if ok and stack == "mtk" then dest = "com.kobo.mtk.bluedroid" end
    end
    local cmd = string.format("dbus-send --system --print-reply --reply-timeout=1500 --dest=%s"
        .. " /org/bluez/hci0/dev_%s org.freedesktop.DBus.Properties.Get"
        .. " string:org.bluez.Device1 string:%s", dest, (address:gsub(":", "_")), property)
    local started, stop = BtUI.runInBackground(cmd, BtUI.QUERY_DEADLINE_S, function(out)
        if out and out:find("boolean true", 1, true) then
            on_result(true)
        elseif out and (out:find("boolean false", 1, true) or out:find("UnknownObject", 1, true)) then
            on_result(false)
        else
            on_result(nil)
        end
    end)
    if not started then on_result(nil) end
    return started, stop
end

--- Ask BlueZ, in the background, whether `address` is connected:
--- on_result(true), on_result(false), or on_result(nil) when there is no
--- answer (D-Bus failed or timed out), which is never taken for a disconnect.
--- The same query the installed btmanager's isConnected sends.
function BtUI.queryConnected(plugin, address, on_result)
    return BtUI.queryDeviceProperty(plugin, address, "Connected", on_result)
end

-- ── bluetoothctl sessions (R83) ──────────────────────────────────────
-- The installed btmanager.lua (never deployed from the fork) talks to BlueZ
-- through one-shot dbus-send calls. BlueZ ties a discovery session to the
-- D-Bus client that asked for it and ends it when that client leaves, so its
-- StartDiscovery ended as soon as dbus-send exited: the adapter never
-- reported Discovering and no new device was ever found. Its pairing runs a
-- bluetoothctl script through io.popen, which held the UI thread for up to
-- ~30 s. Both now run here in one background bluetoothctl session each.

local function isBluez(bt)
    if not (bt and bt.getStackType) then return false end
    local ok, stack = pcall(bt.getStackType, bt)
    return ok and stack == "bluez"
end

--- bluetoothctl is on this device (checked once).
function BtUI.hasBluetoothctl()
    if BtUI._bluetoothctl == nil then
        local found = false
        pcall(function()
            local h = io.popen("command -v bluetoothctl 2>/dev/null")
            local out = h and h:read("*a") or ""
            if h then h:close() end
            found = type(out) == "string" and out:match("%S") ~= nil
        end)
        BtUI._bluetoothctl = found
    end
    return BtUI._bluetoothctl
end

-- Give the discovery client its own end after the scan's eight seconds.
BtUI.SCAN_HOLD_S = 12

--- One second for bluetoothctl to find the adapter before "scan on".
--- Ending this client also ends its BlueZ discovery session.
function BtUI.holdDiscovery(bt)
    if not (isBluez(bt) and BtUI.hasBluetoothctl()) then return nil end
    local cmd = string.format(
        "{ sleep 1; send 'scan on'; sleep %d; send 'scan off'; sleep 1; send quit; } | bluetoothctl",
        BtUI.SCAN_HOLD_S)
    return backgroundSession(cmd, BtUI.SCAN_HOLD_S + 5)
end

-- One pairing attempt's limit; its script takes ~19 s (~21 s with the
-- manual agent). A session still running then is killed.
BtUI.PAIR_DEADLINE_S = 30

-- The installed btmanager's two bluetoothctl strategies, with a short scan
-- first: the device found by the panel's scan may have been dropped by BlueZ
-- since (it keeps an unpaired device ~30 s after discovery), and pairing
-- runs with discovery stopped. All sleeps are whole seconds (busybox).
local function pairScript(address, manual_agent)
    return string.format("{ sleep 1; send 'power on'; sleep 1; "
        .. (manual_agent and "send 'agent NoInputNoOutput'; sleep 1; send 'default-agent'; sleep 1; " or "")
        .. "send 'scan on'; sleep 3; send 'scan off'; sleep 1; "
        .. "send 'trust %s'; sleep 1; send 'pair %s'; sleep 8; "
        .. "send 'connect %s'; sleep 4; send quit; } | bluetoothctl%s",
        address, address, address, manual_agent and "" or " --agent NoInputNoOutput")
end

local function stripAnsi(s)
    return (s:gsub("\27%[[%d;]*%a", ""):gsub("\27%[%?%d+[hl]", ""))
end

--- Pair `address` without holding the UI thread. After both strategies
--- fail, done(false, err, withdraw) supplies a withdrawal only for an
--- unanswered Pair. The caller checks the device list before giving up.
--- Returns false when BlueZ or bluetoothctl is unavailable.
function BtUI.pairInBackground(plugin, address, done)
    local bt = plugin and plugin.bt_manager
    if not (isBluez(bt) and BtUI.hasBluetoothctl()) then return false end
    if type(address) ~= "string" or not address:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then return false end
    if bt.clearAudioDeviceCache then pcall(bt.clearAudioDeviceCache, bt) end
    logger.warn("BtUI: pairing in the background with", address)
    local owner = plugin._bt_connect_attempt
    local function active()
        return plugin._bt_connect_attempt == owner and not plugin._bt_closed and not plugin._bt_suspended
    end
    local function cancelPairing()
        local path = "/org/bluez/hci0/dev_" .. address:gsub(":", "_")
        BtUI.runInBackground("dbus-send --system --type=method_call --dest=org.bluez "
            .. path .. " org.bluez.Device1.CancelPairing", 2, function() end)
    end
    -- Pair may have reached BlueZ before the command writer exited. Keep
    -- withdrawal available through both property queries. A completed step
    -- cannot stop the next step or withdraw a confirmed connection.
    local function ownStep(stop, answered)
        if not owner then return end
        local function withdraw(cancel)
            if owner.stop_pairing ~= withdraw then return end
            owner.stop_pairing = nil
            if stop then stop() end
            -- Sleep and teardown mark the plugin first, including when
            -- the status bar owns the attempt. Never wait for a D-Bus reply.
            if not answered and (cancel or owner.cancel_pair or plugin._bt_suspended or plugin._bt_closed) then
                cancelPairing()
            end
        end
        owner.stop_pairing = withdraw
    end
    local function paired(result_known, on_result)
        local function query(property, callback)
            local answered = false
            local started, stop = BtUI.queryDeviceProperty(plugin, address, property, function(value)
                if answered or not active() then return end
                answered = true
                if owner then owner.stop_pairing = nil end
                callback(value)
            end)
            if started and not answered then ownStep(stop, result_known) end
        end
        query("Paired", function(yes)
            if yes then return on_result(true) end
            query("Connected", function(up) on_result(up == true) end)
        end)
    end
    -- A second request can fail while the original Pair still runs.
    -- InProgress, a transport error or an empty reply decides nothing.
    local finalError = {
        Refused = true, AuthenticationCanceled = true, AuthenticationFailed = true,
        AuthenticationRejected = true, AuthenticationTimeout = true,
        ConnectionAttemptFailed = true, AlreadyExists = true, Rejected = true,
    }
    local withdraw
    local function attempt(manual_agent, on_failed)
        if not active() then return end
        local stop = backgroundSession(pairScript(address, manual_agent), BtUI.PAIR_DEADLINE_S,
            function(out)
                if not active() then return end
                if owner then owner.stop_pairing = nil end
                out = stripAnsi(out or "")
                logger.warn("BtUI: bluetoothctl pairing output:", out:sub(1, 800))
                local failure = out:match("Failed to pair:%s*([%w%.]+)")
                local code = failure and failure:gsub("^org%.bluez%.Error%.", "")
                local result_known = out:find("Pairing successful", 1, true) or finalError[code]
                paired(result_known, function(yes)
                    if not active() then return end
                    if yes then
                        logger.warn("BtUI: pairing succeeded", manual_agent and "(manual agent)" or "(--agent)")
                        if bt.clearAudioDeviceCache then pcall(bt.clearAudioDeviceCache, bt) end
                        return done(true)
                    end
                    withdraw = not result_known and cancelPairing or nil
                    on_failed(out)
                end)
            end)
        if stop then ownStep(stop) end
        if not stop then done(false, "could not start bluetoothctl", withdraw) end
    end
    attempt(false, function()
        -- As the installed pairing does: some BlueZ versions need the agent set by hand.
        attempt(true, function(out)
            local err = out:match("Failed to pair: (.-)\n") or out:match("org%.bluez%.Error%.([%w]+)")
                or "did not complete"
            logger.warn("BtUI: pairing failed:", err)
            done(false, err, withdraw)
        end)
    end)
    return true
end

-- A Disconnect with no answer (D-Bus NoReply: the installed btmanager waits
-- 700 ms on the Kobo) is no result: ask BlueZ this often before saying it failed.
BtUI.DISCONNECT_RECHECKS = { 0.5, 1, 1.5 }

--- After a Disconnect that reported failure: done(true) once BlueZ says the
--- device is not connected, done(false) when it still is or never answers.
function BtUI.confirmDisconnected(plugin, address, done)
    local owner = {}
    plugin._bt_disconnect_attempt = owner
    local function active()
        return plugin._bt_disconnect_attempt == owner and not plugin._bt_closed and not plugin._bt_suspended
    end
    local function finish(disconnected)
        plugin._bt_disconnect_attempt = nil
        done(disconnected)
    end
    local i = 0
    local function ask()
        i = i + 1
        local delay = BtUI.DISCONNECT_RECHECKS[i]
        if not delay then return finish(false) end
        UIManager:scheduleIn(delay, function()
            if not active() then return end
            local _, stop = BtUI.queryConnected(plugin, address, function(up)
                if not active() then return end
                owner.stop_query = nil
                if up == false then return finish(true) end
                ask()
            end)
            owner.stop_query = stop
        end)
    end
    ask()
end

--- Re-attach the headphones' media buttons through the plugin's own
--- BtMediaControl (the one whose handlers dispatch to it), by the device's
--- own address. Idempotent.
function BtUI.reattachMediaButtons(plugin, address)
    if not plugin or (plugin.getSetting and not plugin:getSetting("bt_media_control", true)) then
        return false
    end
    local media = plugin._bt_media_control
    if not (media and media.reattach) then return false end
    local ok, res = pcall(media.reattach, plugin, address)
    if not ok then logger.warn("BtUI: media buttons re-attach failed:", res) end
    return ok and res
end

local function noteConnection(connected)
    local PausedSleep = package.loaded["audiobook_pausedsleep"]
    if PausedSleep and PausedSleep.noteConnection then pcall(PausedSleep.noteConnection, connected) end
end

function BtUI._outputReturned(plugin, address)
    logger.warn("BtUI: active Bluetooth output connected again; playback unchanged")
    noteConnection(true)
    BtUI.reattachMediaButtons(plugin, address)
end

local function stopWatch(plugin, w)
    if plugin._output_watch == w then plugin._output_watch = nil end
    w.stopped = true
    UIManager:unschedule(w.tick)
end

local function kick(w, delay)
    if w.stopped then return end
    UIManager:unschedule(w.tick)
    UIManager:scheduleIn(delay, w.tick)
end

local function newWatch(plugin, address)
    local old = plugin._output_watch
    if old then stopWatch(plugin, old) end
    local w = { address = address, unknown = 0 }
    w.tick = function() BtUI._watchTick(plugin, w) end
    plugin._output_watch = w
    return w
end

--- Start (or keep) the watch for the output `engine` plays on; called at each
--- PulseAudio stream start. A stream that is not on a Bluetooth output
--- retires the watch.
function BtUI.watchActiveOutput(plugin, engine)
    if not plugin then return false end
    engine = engine or (plugin.media_sync and plugin.media_sync.media_engine)
    local address = engine and engine.activeBluetoothAddress and engine:activeBluetoothAddress()
    local w = plugin._output_watch
    if not (address and plugin.bt_manager) then
        if w then stopWatch(plugin, w) end
        return false
    end
    if w and w.address == address then
        w.lost = nil -- a stream started on it: it is here
        return true
    end
    w = newWatch(plugin, address)
    UIManager:scheduleIn(BtUI.OUTPUT_POLL_S, w.tick)
    return true
end

--- MediaEngine saw the stream move off its device: ask BlueZ now.
function BtUI.checkOutputSoon(plugin)
    local w = plugin and plugin._output_watch
    if not w and not BtUI.watchActiveOutput(plugin) then return false end
    w = plugin._output_watch
    w.unknown = 0
    kick(w, 0)
    return true
end

function BtUI._onLink(plugin, w, engine, clock, up)
    if plugin._output_watch ~= w or w.stopped then return end
    local ms = plugin.media_sync
    if not ms or ms.media_engine ~= engine then return end
    local current = clock and engine._pulse_clock == clock
    if up == nil then
        -- No answer. Ask again soon only while a move waits for one.
        if current and clock.move then
            w.unknown = w.unknown + 1
            if w.unknown <= BtUI.QUERY_UNKNOWN_RETRIES then kick(w, BtUI.OUTPUT_RECHECK_S) end
        end
        return
    end
    w.unknown = 0
    if up and w.lost then
        w.lost = nil
        BtUI._outputReturned(plugin, w.address)
    end
    if not current or ms.state ~= "playing" or not engine.outputLinkReport then return end
    local ok, res = pcall(engine.outputLinkReport, engine, up)
    if not ok then logger.warn("BtUI: output report failed:", res) end
    if res == "recheck" then kick(w, BtUI.OUTPUT_RECHECK_S) end
end

function BtUI._watchTick(plugin, w)
    if plugin._output_watch ~= w or w.stopped then return end
    local ms = plugin.media_sync
    if plugin._bt_closed or not ms or ms.state == "stopped" then return stopWatch(plugin, w) end
    if plugin._bt_suspended then
        -- Asleep: nothing to check; carry on after the wake.
        UIManager:scheduleIn(BtUI.OUTPUT_PAUSED_POLL_S, w.tick)
        return
    end
    local engine = ms.media_engine
    local clock = engine and engine._pulse_clock
    local move = clock and clock.move
    if clock then
        local route = engine.activeBluetoothAddress and engine:activeBluetoothAddress()
        if not route then return stopWatch(plugin, w) end -- now on a non-Bluetooth output
        if not move and route ~= w.address then w.address, w.lost = route, nil end
    end
    local playing = ms.state == "playing"
    local delay = playing and BtUI.OUTPUT_POLL_S or BtUI.OUTPUT_PAUSED_POLL_S
    if plugin._bt_media_control and plugin._bt_media_control.checkNode
            and not (plugin.getSetting and not plugin:getSetting("bt_media_control", true)) then
        local ok, err = pcall(plugin._bt_media_control.checkNode, plugin, w.address)
        if not ok then logger.warn("BtUI: button node check failed:", err) end
    end
    local ask
    if playing and clock then
        ask = move and move.address or w.address
    elseif w.lost then
        w.lost = w.lost - delay
        if w.lost > 0 then ask = w.address else w.lost = nil end
    end
    if ask and not w.querying then
        w.querying = true
        BtUI.queryConnected(plugin, ask, function(up)
            w.querying = nil
            BtUI._onLink(plugin, w, engine, clock, up)
        end)
    end
    UIManager:scheduleIn(delay, w.tick)
end

--- MediaEngine reports the stream's device gone while playing. Pause at the
--- engine's held mark (heard minus the rewind), release the stream so Play
--- starts it there on whatever output is then present, and watch for the
--- return. True when it paused.
function BtUI.onOutputLost(plugin, engine)
    local ms = plugin and plugin.media_sync
    if not (ms and ms.media_engine == engine and ms.state == "playing") then return false end
    local address = engine:activeBluetoothAddress()
    plugin:pauseReadAlong()
    if ms.state ~= "paused" then return false end
    if engine.releasePausedPulse then
        local ok, err = pcall(engine.releasePausedPulse, engine)
        if not ok then logger.warn("BtUI: could not release the paused stream:", err) end
    end
    logger.warn("BtUI: Bluetooth output lost; paused at", engine._paused_position)
    noteConnection(false)
    local w = plugin._output_watch
    if address and not (w and w.address == address) then w = newWatch(plugin, address) end
    if w then
        w.lost = BtUI.OUTPUT_RETURN_WATCH_S
        kick(w, BtUI.OUTPUT_PAUSED_POLL_S)
    end
    return true
end

return BtUI
