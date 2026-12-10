local Device = require("device")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local Network = require("ui/network/manager")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Popup = dofile(directory .. "KoboPopup.lua")
local Popups = {}
local current
local header_icons = { screen = "sun", wifi = "wifi", bluetooth = "bluetooth" }
local wifi_failure, wifi_attempt
local bluetooth_ui = setmetatable({}, { __mode = "k" })

local function message(text)
    UIManager:show(InfoMessage:new{ text = text, timeout = 4 })
end

local function update(kind)
    if current and current.kind == kind then
        current:refreshSoon()
        if current.context.onChanged then current.context.onChanged(kind) end
    end
end

local function shown(kind, title, context, build, handlers)
    if current then current:close() end
    context = context or {}
    local popup
    local options = handlers or {}
    options.kind, options.title, options.context = kind, title, context
    options.header_icon = header_icons[kind]
    options.build = build
    options.closed = function()
        if current == popup then current = nil end
        if context.onClose then context.onClose(kind) end
    end
    popup = Popup:new(options)
    current = popup
    UIManager:show(popup, "ui", popup:bounds())
    return popup
end

local function control(text, run, width, pressed, id)
    return { text = text, run = run, width = width, pressed = pressed, id = id }
end

local function switch(on, run)
    return control(on and _("On") or _("Off"), run, 54, on, "power")
end

local function findMenu(items, id)
    for _, entry in ipairs(items or {}) do
        if entry.id == id then return entry end
        local child = findMenu(entry.sub_item_table or entry, id)
        if child then return child end
    end
end

local function advanced(popup, id, override)
    local context = popup.context
    local owner = context.ui and context.ui.menu
    if override then popup:close(); override(); return end
    if not owner then message(_("Settings are unavailable here.")); return end
    if not owner.tab_item_table then owner:setUpdateItemTable() end
    local entry = findMenu(owner.tab_item_table, id)
    if not entry then message(_("Settings are unavailable here.")); return end
    local items = entry.sub_item_table_func and entry.sub_item_table_func() or entry.sub_item_table
    if not items then message(_("Settings are unavailable here.")); return end
    local Center = require("ui/widget/container/centercontainer")
    local TouchMenu = require("ui/widget/touchmenu")
    local screen = Device.screen
    local parent = Center:new{ dimen = screen:getSize(), ignore = "height", covers_header = true }
    local tab = { icon = "appbar.settings" }
    for i, item in ipairs(items) do tab[i] = item end
    parent[1] = TouchMenu:new{
        width = screen:getWidth(), tab_item_table = { tab }, show_parent = parent,
        close_callback = function() UIManager:close(parent) end,
    }
    popup:close()
    UIManager:show(parent)
end

function Popups.openAdvancedScreen(popup)
    advanced(popup, "screen", popup.context.openAdvancedScreen)
end

function Popups.openNetworkSettings(popup)
    advanced(popup, "network", popup.context.openNetworkSettings)
end

local function screenBody(popup)
    local power = Device:getPowerDevice()
    if Device:hasFrontlight() then
        local lit = power:isFrontlightOn()
        popup:row(_("Frontlight"), nil, { switch(lit, function()
            if not power:toggleFrontlight() and not lit then power:setIntensity(power.fl_min + 1) end
            power:updateResumeFrontlightState()
            update("screen")
        end) })
    end
    local night = G_reader_settings:isTrue("night_mode")
    local function appearance(value)
        UIManager:broadcastEvent(Event:new("SetNightMode", value))
        update("screen")
    end
    popup:row(_("Appearance"), nil, {
        control(_("Light"), function() appearance(false) end, 62, not night),
        control(_("Dark"), function() appearance(true) end, 62, night),
    })
    if Device:hasFrontlight() then
        local lo, hi = power.fl_min + 1, power.fl_max
        local value = math.max(lo, power.fl_intensity or power:frontlightIntensity())
        local level = power:isFrontlightOn() and (math.floor(100 * value / hi + 0.5) .. "%") or _("Off")
        popup:range(_("Brightness"), value, level, lo, hi, { _("Min"), _("Max") }, function(n)
            power:setIntensity(math.min(hi, math.max(lo, n)))
            power:updateResumeFrontlightState()
            update("screen")
        end)
    end
    if Device:hasNaturalLight() then
        local lo, hi = power.fl_warmth_min, power.fl_warmth_max
        local warmth = power:frontlightWarmth()
        popup:range(_("Warmth"), power:toNativeWarmth(warmth), warmth .. "%", lo, hi,
            { _("Cool"), _("Warm") }, function(n)
                power:setWarmth(power:fromNativeWarmth(math.min(hi, math.max(lo, n))))
                update("screen")
            end)
        -- The stock dialog exposes calibration only on devices with separate LEDs.
        if not Device:hasNaturalLightMixer() and not Device:hasNaturalLightApi() then
            popup:action(_("Calibrate warmth"), "sun", function()
                popup:close()
                UIManager:broadcastEvent(Event:new("ShowFlDialog"))
            end)
        end
    end
    popup:action(_("Advanced Screen settings"), "settings", function()
        Popups.openAdvancedScreen(popup)
    end)
end

function Popups.openScreen(context)
    return shown("screen", _("Screen settings"), context, screenBody, {
        onFrontlightStateChanged = function(self) self:refreshSoon() end,
        onResume = function(self) self:refreshSoon() end,
    })
end

local function clearWifiAttempt()
    if wifi_attempt then UIManager:unschedule(wifi_attempt); wifi_attempt = nil end
end

local function failedWifi()
    -- A MediaTek radio that stopped taking power changes only recovers after a restart.
    local fault = Network.quietWifi and Network.quietWifi.radioFault and Network.quietWifi:radioFault()
    wifi_failure = { text = fault and _("Wi-Fi isn’t responding. Restart the Kobo to fix it.")
        or _("Couldn’t connect to Wi-Fi.") }
    update("wifi")
end

local function wifiConnect()
    if Network.pending_connection or wifi_attempt then return end
    wifi_failure = nil
    -- An explicit On: the launcher may bring Wi-Fi up again (nickelmenu/wifi.py --keep-off).
    if Network.setWifiTurnedOffByUser then Network:setWifiTurnedOffByUser(false) end
    wifi_attempt = function()
        wifi_attempt = nil
        if not (Network:isWifiOn() and Network:getCurrentNetwork() and Network:isConnected()) then
            failedWifi()
        else
            update("wifi")
        end
    end
    local attempt = wifi_attempt
    update("wifi")
    local ok = Network:enableWifi(function()
        if wifi_attempt ~= attempt then return end
        clearWifiAttempt()
        update("wifi")
    end, false)
    if ok == false and wifi_attempt == attempt then
        clearWifiAttempt()
        failedWifi()
    elseif wifi_attempt == attempt then
        -- Start the fallback after synchronous bring-up, scan and DHCP return.
        UIManager:scheduleIn(47, attempt)
    end
end

local function wifiOff()
    clearWifiAttempt()
    wifi_failure = nil
    Network:disableWifi(function()
        if Network:isWifiOn() then wifi_failure = { text = _("Couldn’t turn Wi-Fi off.") } end
        update("wifi")
    end, true)
    update("wifi")
end

local function chooseNetwork(popup)
    if Network.quietWifi and (Network.quietWifi.connection or Network.quietWifi.cleanup) then
        Network:disableWifi()
    elseif Network.pending_connection or wifi_attempt then
        return
    end
    if not Network:isWifiOn() then
        wifi_failure = nil
        local changed = popup.context.onChanged
        popup:close()
        Network:toggleWifiOn(changed and function() changed("wifi") end, true, true)
        return
    end
    local networks, err = Network:getNetworkList()
    if not networks then
        wifi_failure = { text = err or _("Couldn’t scan for networks.") }
        update("wifi")
        return
    end
    table.sort(networks, function(a, b) return (a.signal_quality or 0) > (b.signal_quality or 0) end)
    local changed = popup.context.onChanged
    local function onChanged()
        if changed then changed("wifi") end
    end
    wifi_failure = nil
    popup:close()
    local picker = require("ui/widget/networksetting"):new{
        network_list = networks, connect_callback = onChanged, disconnect_callback = onChanged,
    }
    UIManager:show(picker)
    UIManager:setDirty(picker, function()
        return "ui", picker.popup.dimen
    end)
end

local function wifiDisconnect()
    local network = Network:getCurrentNetwork()
    if network then
        local ok, err = Network:disconnectNetwork(network)
        if ok == false or err then
            wifi_failure = { text = err or _("Couldn’t disconnect from Wi-Fi.") }
        else
            Network:releaseIP()
            Network.lease_ssid = nil
            UIManager:broadcastEvent(Event:new("NetworkDisconnected"))
        end
    end
    update("wifi")
end

local function wifiBody(popup)
    local powered = Network:isWifiOn()
    local pending = Network.pending_connection or wifi_attempt
    local association = powered and Network:getCurrentNetwork()
    local ready = association and Network:isConnected()
    popup:row(_("Wi-Fi"), nil, { switch(powered, (powered or pending) and wifiOff or wifiConnect) })
    if pending then
        popup:row((association and association.ssid) or _("Wi-Fi connection"), _("Connecting…"),
            { control(_("Cancel"), wifiOff, 76) })
    elseif powered then
        local subtitle = ready and _("Connected to local network")
            or association and _("Associated · No local network address") or _("Not connected")
        local primary = (association and association.ssid) or _("Wi-Fi connection")
        popup:row(util.fixUtf8(primary, "�"), subtitle,
            { control(ready and _("Disconnect") or wifi_failure and _("Retry") or _("Connect"),
                ready and wifiDisconnect or wifiConnect, ready and 106 or 86) })
    else
        popup:row(_("No network connection"), nil, wifi_failure and { control(_("Retry"), wifiConnect, 68) })
    end
    if wifi_failure and not wifi_failure.dismissed then
        popup:row(wifi_failure.text, nil, { { icon = "x", id = "dismiss-wifi-message", run = function()
            wifi_failure.dismissed = true
            update("wifi")
        end } })
    end
    if not pending or (Network.quietWifi and (Network.quietWifi.connection or Network.quietWifi.cleanup)) then
        popup:action(_("Choose network…"), "wifi", function() chooseNetwork(popup) end)
    end
    popup:action(_("Network settings"), "settings", function()
        Popups.openNetworkSettings(popup)
    end)
end

function Popups.openWifi(context)
    local function changed(self)
        self:refreshSoon()
    end
    local function disconnected(self)
        clearWifiAttempt()
        changed(self)
    end
    return shown("wifi", _("Wi-Fi"), context, wifiBody, {
        onNetworkConnecting = changed, onNetworkConnected = changed,
        onNetworkDisconnecting = changed, onNetworkDisconnected = disconnected, onResume = changed,
    })
end

local function getBtUI(plugin)
    if not plugin then return end
    if bluetooth_ui[plugin] then return bluetooth_ui[plugin] end
    local path = plugin.path or "plugins/audiobook.koplugin"
    local ok, ui = pcall(dofile, path .. "/btui.lua")
    if ok then bluetooth_ui[plugin] = ui; return ui end
end

local function bluetoothState(plugin, fresh)
    local bt = plugin and plugin.bt_manager
    if not bt then return {} end
    local stack = bt:getStackType()
    if not stack or stack == "none" then return {} end
    local powered = bt:isPowered()
    local state = { bt = bt, powered = powered, devices = {} }
    if not powered then return state end
    if fresh then bt:clearAudioDeviceCache() end
    local known = bt:listAudioDevices()
    local routes = #known > 0 and bt.readAlongPulseRoutes and bt:readAlongPulseRoutes() or nil
    local engine = plugin.media_engine
    local active_sink = engine and engine._pulse_sink
    local playing = engine and engine:isPlaying()
    local saved = plugin:getSetting("bt_device_addr", nil)
    for _, dev in ipairs(known) do
        local address = dev.address:upper()
        if dev.paired or dev.connected or dev.address == saved then
            local pending = bt._restore_request
            -- The installed plugin has an exact per-device sink lookup.
            local has_route = routes and routes[address] == true
                or not routes and dev.connected and bt:readAlongPulseSink(address, true) ~= nil
            -- Pulse routes are checked against live BlueZ state. The cached
            -- device list can still report disconnected when a route arrives.
            local device = {
                address = dev.address, name = dev.name or "", paired = dev.paired, connected = has_route or dev.connected,
                waiting = pending and pending.addr == dev.address, ready = has_route,
            }
            if device.ready and playing then
                -- The installed player does not expose its selected stream sink.
                device.unverified = active_sink == nil
                device.ready = active_sink ~= nil
                    and active_sink:upper():find(address:gsub(":", "_"), 1, true) ~= nil
            end
            state.devices[#state.devices + 1] = device
        end
    end
    return state
end

local function notifyBluetooth(popup, text)
    popup.bt_error = text
    update("bluetooth")
end

local function quickConnect(popup, dev, disconnect)
    local plugin, ui = popup.plugin, popup.bt_ui
    if not disconnect and (plugin._bt_connect_attempt or popup.bt_connecting) then return end
    if not disconnect then popup.bt_connecting = dev.address end
    local completion = { updateItems = function()
        local active = current
        if active and active.kind == "bluetooth" and active.plugin == plugin then
            active.bt_connecting = nil
            update("bluetooth")
        end
    end }
    -- Both plugin versions use the passed device state. The installed version
    -- predates the separate intent argument.
    local intent = { address = dev.address, name = dev.name, paired = dev.paired, connected = disconnect }
    ui.btQuickConnect(plugin, intent, completion, nil, nil, intent)
    if disconnect then popup.bt_connecting = nil end
    if not disconnect then popup:watchBluetooth() end
    update("bluetooth")
end

local function confirmForget(popup, dev)
    local plugin, bt = popup.plugin, popup.plugin.bt_manager
    popup.bt_confirm = dev
    popup.focus_id, popup.keyboard_focus = "cancel-forget", true
    popup.forget = function()
        local removed = bt:remove(dev.address)
        if removed then
            if plugin.holdReadAlongBluetooth then plugin:holdReadAlongBluetooth(nil) end
            if dev.address == plugin:getSetting("bt_device_addr", nil) then
                plugin:setSetting("bt_device_addr", nil)
                plugin:setSetting("bt_device_name", nil)
            end
        else
            notifyBluetooth(popup, _("Couldn’t forget this device."))
        end
        popup.bt_confirm = nil
        popup.focus_id = removed and _("Pair new headphones…") or dev.address .. "-actions"
        update("bluetooth")
    end
    update("bluetooth")
end

local function btPower(popup, bt, powered)
    local plugin = popup.plugin
    if popup.bt_powering then return end
    if powered then
        if plugin.holdReadAlongBluetooth then plugin:holdReadAlongBluetooth(true) end
        if not bt:powerOff() then notifyBluetooth(popup, _("Couldn’t turn Bluetooth off.")) end
    else
        -- Reuse the shared async power worker where available. Follow the
        -- plugin's saved-device preference after explicitly lifting manual Off.
        local action = plugin:currentReadAlongBluetoothAction()
        local function allowed()
            return not plugin._bt_closed and not plugin._bt_suspended
                and plugin:currentReadAlongBluetoothAction() == action
        end
        local restore = bt._restore_request
        popup.bt_powering = true
        local function finish(ok)
            if ok and allowed() then
                if not plugin:allowReadAlongBluetooth() then plugin:holdReadAlongBluetooth(false) end
                if not restore and bt:autoReadAlongBluetoothEnabled(plugin) then bt:restoreSavedDevice(plugin) end
            end
            local active = current
            if active and active.kind == "bluetooth" and active.plugin == plugin then
                active.bt_powering = nil
                if not ok and allowed() then active.bt_error = _("Couldn’t turn Bluetooth on. Check Bluetooth on Kobo Home.") end
                active:watchBluetooth()
                update("bluetooth")
            elseif not ok and allowed() then
                message(_("Couldn’t turn Bluetooth on. Check Bluetooth on Kobo Home."))
            end
        end
        UIManager:nextTick(function()
            if not allowed() then finish(false); return end
            if bt:supportsAutoReadAlongBluetooth() and bt.powerOnReadAlong then
                bt:powerOnReadAlong(allowed, finish)
            else
                finish(bt:powerOn())
            end
        end)
    end
    update("bluetooth")
end

local function showDiscovered(bt, active)
    active.bt_scanning = nil
    bt:clearAudioDeviceCache()
    active.bt_discovered = {}
    for _, dev in ipairs(bt:listAudioDevices()) do
        if not dev.paired and not dev.connected then active.bt_discovered[#active.bt_discovered + 1] = dev end
    end
    update("bluetooth")
end

local function scanBluetooth(popup, plugin, bt, ui)
    if plugin._bt_scan or plugin._bt_connect_attempt then return end
    popup.bt_discovered = nil
    local scan = {}
    popup.bt_scanning = scan
    local function done()
        local active = current
        if active and active.kind == "bluetooth" and active.plugin == plugin and active.bt_scanning == scan then
            showDiscovered(bt, active)
        end
    end
    if bt.powerOnReadAlong then
        ui.btScanAndShow(plugin, done)
        scan.cancel = plugin._bt_scan
    else
        -- The installed UI's scan schedules an unconditional result after
        -- eight seconds. Use the same discovery service with a cancellable timer.
        local task
        local function stop()
            if plugin._bt_scan ~= stop then return end
            plugin._bt_scan = nil
            UIManager:unschedule(task)
            bt:stopDiscovery()
        end
        task = function()
            stop()
            done()
        end
        if bt:startDiscovery() then
            plugin._bt_scan, scan.cancel = stop, stop
            UIManager:scheduleIn(8, task)
        else
            popup.bt_scanning = nil
            notifyBluetooth(popup, _("Couldn’t scan for headphones. Try again."))
        end
    end
    popup:watchBluetooth()
    update("bluetooth")
end

local function bluetoothBody(popup)
    local plugin, ui = popup.plugin, popup.bt_ui
    local state = popup.bt_snapshot or bluetoothState(plugin, true)
    popup.bt_snapshot = state
    local bt = state.bt
    if not bt or not ui then
        popup:row(_("Bluetooth adapter"), _("Unavailable"), { control(_("Retry"), function()
            popup.bt_ui = getBtUI(plugin)
            update("bluetooth")
        end, 64) })
        return
    end
    if popup.bt_confirm then
        local dev = popup.bt_confirm
        popup:row(T(_("Forget %1?"), dev.name ~= "" and dev.name or dev.address),
            _("Pair again to use this device."), {
                control(_("Cancel"), function()
                    popup.bt_confirm = nil
                    popup.focus_id = dev.address .. "-actions"
                    update("bluetooth")
                end, 76, false, "cancel-forget"),
                control(_("Forget"), popup.forget, 76),
            })
        return
    end
    popup:row(_("Bluetooth"), popup.bt_powering and _("Turning on…") or nil,
        { switch(state.powered, function() btPower(popup, bt, state.powered) end) })
    if state.powered then
        for i, dev in ipairs(state.devices) do
            local waiting = dev.waiting or popup.bt_connecting == dev.address
            local status = waiting and _("Waiting for audio…") or dev.ready and _("Ready for audiobook audio")
                or dev.unverified and _("Audio output connected · Playback route unverified")
                or dev.connected and _("Bluetooth connected · No audio output") or _("Not connected")
            local cancel = function()
                if plugin.holdReadAlongBluetooth then plugin:holdReadAlongBluetooth(nil) end
                popup.bt_connecting = nil
                update("bluetooth")
            end
            local can_disconnect = dev.ready or dev.unverified
            local primary = waiting and _("Cancel") or can_disconnect and _("Disconnect")
                or dev.connected and _("Retry") or _("Connect")
            local run = waiting and cancel or function() quickConnect(popup, dev, can_disconnect) end
            local actions = { control(primary, run, can_disconnect and 102 or 78, false, dev.address .. "-primary") }
            if dev.paired or dev.connected then
                actions[#actions + 1] = { icon = "ellipsis", id = dev.address .. "-actions", run = function()
                    popup.bt_device = popup.bt_device == dev.address and nil or dev.address
                    update("bluetooth")
                end }
            end
            popup:row(dev.name ~= "" and util.fixUtf8(dev.name, "�") or dev.address, status, actions)
            if popup.bt_device == dev.address then
                if dev.connected then
                    popup:action(_("Disconnect"), "bluetooth", function() quickConnect(popup, dev, true) end)
                end
                if dev.paired then
                    popup:action(_("Forget device…"), "x", function() confirmForget(popup, dev) end)
                end
            end
        end
        if #state.devices == 0 then popup:row(_("No paired headphones")) end
        if popup.bt_scanning then
            popup:row(_("Pair new headphones"), _("Scanning…"), { control(_("Cancel"), function()
                local scan = popup.bt_scanning
                if scan and scan.cancel and plugin._bt_scan == scan.cancel then scan.cancel() end
                popup.bt_scanning = nil
                update("bluetooth")
            end, 76) })
        elseif popup.bt_discovered then
            if #popup.bt_discovered == 0 then popup:row(_("No new audio devices found")) end
            for _, dev in ipairs(popup.bt_discovered) do
                popup:row(dev.name ~= "" and util.fixUtf8(dev.name, "�") or dev.address, nil,
                    { control(_("Pair"), function()
                        popup.bt_discovered = nil
                        quickConnect(popup, dev, false)
                    end, 62) })
            end
        end
        if not popup.bt_scanning then
            popup:action(_("Pair new headphones…"), "headphones", function()
                scanBluetooth(popup, plugin, bt, ui)
            end)
        end
    end
    if popup.bt_error then
        popup:row(popup.bt_error, nil, { { icon = "x", id = "dismiss-bluetooth-message", run = function()
            popup.bt_error = nil
            update("bluetooth")
        end } })
    end
    popup:action(_("Bluetooth settings"), "settings", function()
        advanced(popup, "audiobook_bluetooth", popup.context.openBluetoothSettings)
    end)
end

local function watchBluetooth(popup)
    local plugin = popup.plugin
    local bt = plugin and plugin.bt_manager
    if not popup.visible or popup.bt_watch or not bt then return end
    if not (popup.bt_scanning or popup.bt_connecting or bt._restore_request or plugin._bt_connect_attempt) then return end
    local checks = 0
    popup.bt_watch = function()
        checks = checks + 1
        local scanning = popup.bt_scanning
        local connecting = bt._restore_request or plugin._bt_connect_attempt
            or (popup.bt_connecting and plugin._bt_connect_notice)
        if checks < 20 and (connecting or scanning and plugin._bt_scan) then
            UIManager:scheduleIn(1, popup.bt_watch)
            return
        end
        popup.bt_watch = nil
        if scanning then
            popup.bt_scanning = nil
            popup.bt_error = _("Couldn’t scan for headphones. Try again.")
        end
        popup.bt_connecting = nil
        update("bluetooth")
    end
    UIManager:scheduleIn(1, popup.bt_watch)
end

function Popups.openBluetooth(context)
    context = context or {}
    local plugin = context.audiobook or (context.ui and context.ui.audiobook)
    local popup = shown("bluetooth", _("Bluetooth"), context, bluetoothBody, {
        plugin = plugin, bt_ui = context.bluetoothUI or getBtUI(plugin), watchBluetooth = watchBluetooth,
        before_rebuild = function(self) self.bt_snapshot = nil end,
        onResume = function(self)
            self:refreshSoon()
            -- Let the audiobook widget handle the same Resume event first.
            if self.bt_resume then return end
            self.bt_resume = function()
                self.bt_resume = nil
                self:watchBluetooth()
            end
            UIManager:nextTick(self.bt_resume)
        end,
    })
    local closed = popup.closed
    popup.closed = function()
        if popup.bt_watch then UIManager:unschedule(popup.bt_watch); popup.bt_watch = nil end
        if popup.bt_resume then UIManager:unschedule(popup.bt_resume); popup.bt_resume = nil end
        closed()
    end
    popup:watchBluetooth()
    return popup
end

-- Report current state without enabling radios, joining networks or initiating a
-- Bluetooth action. The manager's short device cache is sufficient for the bar.
function Popups.status(host)
    local wifi = "off"
    if Network.pending_connection or wifi_attempt then
        wifi = "joining"
    elseif Network:isWifiOn() then
        wifi = Network:isConnected() and Network:getCurrentNetwork() and "connected" or "idle"
    end
    local plugin = host and host.audiobook
    local state = bluetoothState(plugin)
    local bluetooth = "unavailable"
    if state.bt then
        local popup = current
        local own_action = popup and popup.kind == "bluetooth" and popup.plugin == plugin
            and (popup.bt_connecting or popup.bt_powering)
        if state.bt._restore_request or plugin._bt_connect_attempt or own_action then
            bluetooth = "routing"
        elseif not state.powered then
            bluetooth = "off"
        else
            bluetooth = "idle"
            for _, dev in ipairs(state.devices) do
                if dev.ready then bluetooth = "ready"; break end
                if dev.connected then bluetooth = "linked" end
            end
        end
    end
    return { wifi = wifi, bluetooth = bluetooth }
end

return Popups
