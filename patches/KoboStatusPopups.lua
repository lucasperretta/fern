local Device = require("device")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local Network = require("ui/network/manager")
local time = require("ui/time")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Popup = dofile(directory .. "KoboPopup.lua")
local Popups = {}

-- The windows are separate files and can be deleted on their own. Both load
-- here, at startup, so opening one reads no file.
local function window(file, export)
    local loaded, module = pcall(dofile, directory .. file .. ".lua")
    return loaded and type(module) == "table" and type(module[export]) == "function" and module or nil
end
local bluetooth_popup = window("FernBluetoothPopup", "new")
local light = window("FernLightWindow", "open")
if light and not (Device.model == "Kobo_monza" and Device:hasNaturalLightMixer()) then light = nil end

local current, wifi_list
local wifi_failure, wifi_attempt, wifi_panel
local bluetooth_ui = setmetatable({}, { __mode = "k" })

-- Every caller reports a failure, so the message stays until the next tap or
-- key (stock InfoMessage without a timeout), and a reader who looks up late
-- still sees why something failed.
local function message(text)
    if wifi_list then return package.loaded.fern_window.notice{ text = text } end
    UIManager:show(InfoMessage:new{ text = text })
end

local function update(kind)
    if kind == "wifi" and wifi_panel then
        local menu = wifi_panel.menu
        if menu.visible and menu.item_table == wifi_panel.page then
            menu:refreshSoon()
        else
            wifi_panel = nil
        end
    end
    local popup = kind == "wifi" and wifi_list and wifi_list.window or current
    if popup and popup.kind == kind then
        popup:refreshSoon()
        if popup.context.onChanged then popup.context.onChanged(kind) end
    end
end

local function shown(kind, title, context, build, handlers)
    if current then current:handOff() end
    context = context or {}
    local popup
    local options = handlers or {}
    options.kind, options.title, options.context = kind, title, context
    options.header_icon = kind
    options.build = build
    options.closed = function()
        if current == popup then current = nil end
        if context.onClose then context.onClose(kind) end
    end
    if kind == "bluetooth" then
        popup = bluetooth_popup.new(options, options.radio)
    else
        popup = Popup:new(options)
    end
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

local function activeUI()
    local reader = package.loaded["apps/reader/readerui"]
    local home = package.loaded["apps/filemanager/filemanager"]
    return reader and reader.instance or home and home.instance
end

local function advanced(popup, id, override)
    local context = popup.context
    if id == "network" and not context.ui then context.ui = activeUI() end
    local owner = context.ui and context.ui.menu
    if override then popup:handOff(); override(); return end
    if not owner then message(_("Settings are unavailable here.")); return end
    if not owner.tab_item_table then owner:setUpdateItemTable() end
    local entry = findMenu(owner.tab_item_table, id)
    -- The Fern panel's own page for these settings (D5: the same native
    -- items, in the panel the reader already knows), when the panel is on
    -- and the item exists (F7: never a panel opened on its first page for
    -- an item that isn't there). openAt says false when the panel is off or
    -- failed: the plain list below.
    local Panel = package.loaded.kobo_menu_panel
    if entry and type(Panel) == "table" and Panel.openAt then
        popup:handOff()
        local ok, opened = pcall(Panel.openAt, context.ui, id)
        if ok and opened then return end
    end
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
    if not popup.hand_off then popup:handOff() end
    UIManager:show(parent)
end

function Popups.openAdvancedScreen(popup)
    advanced(popup, "screen", popup.context.openAdvancedScreen)
end

function Popups.openNetworkSettings(popup)
    advanced(popup, "network", popup.context.openNetworkSettings)
end

-- Without the window's file, or on another device, stock's own dialog has
-- both levels, and the calibration of a device with separate LEDs.
function Popups.openScreen(context)
    if current then current:handOff() end
    context = context or {}
    if not light then
        Device:showLightDialog()
        return
    end
    local popup
    popup = light.open(context, function(win, id)
        if id == "screen" then return Popups.openAdvancedScreen(win) end
        advanced(win, id)
    end, function()
        if current == popup then current = nil end
        if context.onClose then context.onClose("screen") end
    end)
    current = popup
    return popup
end
-- The Frontlight gesture opens the same window.
if light then light.install(Popups.openScreen) end

local function clearWifiAttempt()
    if wifi_attempt then UIManager:unschedule(wifi_attempt); wifi_attempt = nil end
end

local wifi_radio_fault_text = _("Wi-Fi isn’t responding. Restart the Kobo to fix it.")

local function currentWifiFailure()
    if wifi_failure and wifi_failure.radio_fault and not Network.quietWifi:radioFault() then
        wifi_failure = nil
    end
    return wifi_failure
end

local function failedWifi()
    -- A MediaTek radio that stopped taking power changes only recovers after a restart.
    local fault = Network.quietWifi and Network.quietWifi.radioFault and Network.quietWifi:radioFault()
    wifi_failure = { radio_fault = fault, text = fault and wifi_radio_fault_text
        or _("Couldn’t connect to Wi-Fi.") }
    update("wifi")
end

local function returnToWifi(popup, picker)
    local close = picker.onCloseWidget
    local quiet = Network.quietWifi
    local generation = quiet and quiet.generation
    function picker:onCloseWidget(...)
        close(self, ...)
        local context = popup.context
        UIManager:nextTick(function()
            if current or Device.screen_saver_mode then return end
            if quiet and (quiet.suspended or quiet.generation ~= generation) then return end
            if context.ui and not UIManager:isWidgetShown(context.ui) then return end
            Popups.openWifi(context)
        end)
    end
end

-- A tap on the icon that didn't connect: the next one opens the popup. Off, sleep and
-- exit start a new generation of the quiet Wi-Fi, and with it a new first tap.
local tap_missed

-- `tapped`: the icon's callback, for a list that a tap on the icon opened.
local function showNetworks(popup, networks, ready, tapped)
    local changed = tapped or popup and popup.context.onChanged
    local function onChanged()
        if changed then changed("wifi") end
        update("wifi")
    end
    if wifi_list then
        local function abandon()
            UIManager:forceRePaint()
            Popups.stopWifi(false)
            tap_missed = Network.quietWifi.generation
            onChanged()
        end
        wifi_list:receive(networks, ready, tapped and abandon)
        if not tapped and not wifi_list.window then Popups.openWifi{ onChanged = changed } end
        return
    end
    if popup then popup:close() end
    -- Install callbacks after construction. The native list otherwise
    -- repeats DHCP and dismisses itself when already connected.
    local picker = require("ui/widget/networksetting"):new{ network_list = networks }
    local quiet = Network.quietWifi
    local waiting = quiet and quiet.manual_callbacks
    local generation = quiet and quiet.generation
    local closed
    picker.connect_callback = function()
        if closed or (quiet and quiet.generation ~= generation) then return end
        if Network.pending_connectivity_check then Network:unscheduleConnectivityCheck() end
        -- The list has requested a fresh lease for the selected network.
        if waiting and quiet.manual_callbacks == waiting then waiting.expected_ssid = nil end
        Network:scheduleConnectivityCheck(function()
            if quiet and quiet.generation ~= generation then return end
            onChanged()
            if ready then ready() end
        end)
    end
    picker.disconnect_callback = function()
        if closed or (quiet and quiet.generation ~= generation) then return end
        if Network.pending_connectivity_check then Network:unscheduleConnectivityCheck() end
        Network.lease_ssid = nil
        onChanged()
    end
    local close = picker.onCloseWidget
    function picker:onCloseWidget(...)
        closed = true
        close(self, ...)
        if waiting and quiet.manual_callbacks == waiting and not Network.pending_connectivity_check then
            quiet.manual_callbacks = nil
        end
        -- The tap turned the radio on. Without a network it goes off again, once the list
        -- has left the screen.
        if tapped then
            UIManager:nextTick(function()
                if quiet.generation ~= generation or Network.pending_connectivity_check
                        or Network:isConnected() then return end
                UIManager:forceRePaint() -- turning the radio off blocks for a moment
                Popups.stopWifi(false)
                tap_missed = quiet.generation
                tapped("wifi")
            end)
        end
        if not popup then update("wifi") end
    end
    if popup then
        returnToWifi(popup, picker)
    end
    UIManager:show(picker)
    UIManager:setDirty(picker, function() return "ui", picker.popup.dimen end)
end

local function foregroundScan()
    local quiet = Network.quietWifi
    if quiet and quiet.start and quiet.cancel and quiet.enable_radio and Network.wpa_supplicant then
        local ok, scan = pcall(dofile, directory .. "FernWifiScan.lua")
        if ok and type(scan) == "function" then return scan end
    end
end

local function scanWifi(scan, popup, interactive, native)
    wifi_failure = nil
    local panel = native and native.panel or not native and not popup and wifi_panel
    local function stillHere()
        if Device.screen_saver_mode then return false end
        if panel then return panel.menu.visible and panel.menu.item_table == panel.page end
        if not popup then return true end
        local owner = popup.context.ui
        return current == popup and (not owner or UIManager:isWidgetShown(owner))
    end
    local function ready()
        if native and native.callback then
            local callback = native.callback
            native.callback = nil
            callback()
        end
    end
    scan(popup ~= nil or native and native.choose, interactive, function(reason, result)
        if wifi_list and not popup and (reason == "empty" or reason == "failed")
                and not Network.quietWifi:radioFault() and stillHere() then
            local empty = reason == "empty"
            wifi_failure = { code=empty and "empty" or "scan",
                text=empty and _("No networks found") or _("Couldn’t scan for networks.") }
            update("wifi")
            local generation = Network.quietWifi.generation
            local failure = wifi_list.scanFailure(empty, function()
                if generation ~= Network.quietWifi.generation or not stillHere() then return end
                -- A canceled service no longer owns this retry.
                local again = native
                if native and native.cancel then again = { choose=native.choose, panel=native.panel } end
                scanWifi(scan, popup, interactive, again)
            end)
            failure.onSuspend = failure.close
            UIManager:show(failure)
        elseif reason == "empty" then
            wifi_failure = { code = "empty", text = _("No networks found") }
            update("wifi")
            if native and (not native.panel or stillHere()) then message(wifi_failure.text) end
        elseif reason == "failed" then
            if popup and not Network.quietWifi:radioFault() then
                wifi_failure = { text = _("Couldn’t scan for networks.") }
                update("wifi")
            else
                failedWifi()
            end
            if native and (not native.panel or stillHere()) then message(wifi_failure.text) end
        elseif result and result.list then
            showNetworks(popup, result.list, ready)
        else
            update("wifi")
            if reason == "connected" then ready() end
        end
    end, { current = stillHere, report_empty = wifi_list ~= nil, window = wifi_list and package.loaded.fern_window,
        stock_picker = not wifi_list, cancel = native and native.cancel, keep_choice = native and native.keep_choice })
    update("wifi")
end

-- Also serve KOReader's hold, gesture, prompt and explicit connection
-- wait. Its manager falls back to the stock path without this module.
function Network:fernScan(callback, interactive, choose, cancel, keep_choice)
    local running = self.quietWifi and self.quietWifi.fern_scan
    if keep_choice and not running and wifi_list and wifi_list:waitForChoice(callback, cancel) then return true end
    if not choose and running and running.fern_wait and running.fern_wait(callback,cancel) then return true end
    local scan = foregroundScan()
    if not scan then return false end
    self.wifi_toggle_long_press = nil
    scanWifi(scan, nil, interactive, {
        callback = callback, choose = choose, cancel = cancel, keep_choice = keep_choice,
    })
    return true
end

local function wifiConnect(interactive)
    if Network.pending_connection or wifi_attempt then return end
    local scan = foregroundScan()
    if scan then return scanWifi(scan, nil, interactive == true) end
    -- Other backends retain KOReader's own connection path.
    wifi_failure = nil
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
    end, interactive == true)
    if ok == false and wifi_attempt == attempt then
        clearWifiAttempt()
        failedWifi()
    elseif wifi_attempt == attempt then
        UIManager:scheduleIn(47, attempt)
    end
end

local function stopWifi(explicit_off)
    clearWifiAttempt()
    wifi_failure = nil
    Network:disableWifi(function(off)
        if off == false or Network:isWifiOn() then wifi_failure = { code = "off", keep = true, text = _("Couldn’t turn Wi-Fi off.") } end
        update("wifi")
    end, explicit_off)
    update("wifi")
end

local function wifiOff() stopWifi(true) end
local function cancelConnection()
    -- Connections can cancel the same switch after the popup closes.
    -- Let its worker undo the switch without powering down a working link.
    if wifi_list and wifi_list.request and not wifi_list.request.began_off and Network.quietWifi.fern_scan then
        return Network.quietWifi.fern_scan.fern_cancel()
    end
    -- A connection may have finished while the tap was waiting.
    if wifi_attempt or Network.pending_connection then stopWifi(false) end
end

local function chooseNetwork(popup)
    local scan = foregroundScan()
    if scan then return scanWifi(scan, popup, true) end
    if Network.pending_connection or wifi_attempt then return end
    wifi_failure = nil
    if not Network:isWifiOn() then
        Network:toggleWifiOn(function() update("wifi") end, true, true)
    else
        local networks, err = Network:getNetworkList()
        if networks then return showNetworks(popup, networks) end
        wifi_failure = { text = err or _("Couldn’t scan for networks.") }
    end
    update("wifi")
end

local function wifiDisconnect()
    local network = Network:getCurrentNetwork()
    if network then
        -- getCurrentNetwork() names wpa_supplicant's network `id`; disconnectNetwork does
        -- nothing without `wpa_supplicant_id`, which the stock picker's entries carry.
        local ok, err = Network:disconnectNetwork({ wpa_supplicant_id = network.id, ssid = network.ssid })
        local still = wifi_list and Network:getCurrentNetwork(true)
        if ok == false or err or still and still.id == network.id then
            wifi_failure = { code = "disconnect", keep = true, text = err or _("Couldn’t disconnect from Wi-Fi.") }
        else
            Network:releaseIP()
            Network.lease_ssid = nil
            -- releaseIP discards a pending read. Drop its cached predecessor too.
            if Network.quietWifi then Network.quietWifi.status_answer = nil end
            UIManager:broadcastEvent(Event:new("NetworkDisconnected"))
        end
    end
    update("wifi")
end

Popups.stopWifi = stopWifi

-- The first tap on the icon with Wi-Fi off: turn it on and connect while the reader goes
-- on. A list comes up when no saved network joins. False: open the popup instead.
function Popups.tapWifi(changed)
    local quiet = Network.quietWifi
    local missed = tap_missed and quiet and tap_missed == quiet.generation
    tap_missed = nil
    local scan = not missed and foregroundScan()
    if not scan or quiet.connection or quiet.cleanup or quiet.fern_scan
            or Network.pending_connectivity_check or Popups.status().wifi ~= "off" then
        return false
    end
    -- Only a restart helps then: the popup says so.
    if quiet.radioFault and quiet:radioFault() then failedWifi(); return false end
    local function redraw()
        update("wifi")
        if changed then changed("wifi") end
    end
    wifi_failure = nil
    local owner = activeUI()
    local function here() return not Device.screen_saver_mode and not quiet.suspended and owner == activeUI() end
    scan(false, true, function(reason, result)
        if not here() then return redraw() end
        if reason == "failed" or reason == "empty" then
            if reason == "empty" then wifi_failure = { code = "empty", text = _("No networks found") }
            else failedWifi() end
            tap_missed = quiet.generation
            if not wifi_list then message(wifi_failure.text) end
        elseif result and result.list then
            showNetworks(current and current.kind == "wifi" and current or nil, result.list, nil, changed or function() end)
        else return redraw() end
        if wifi_list and not wifi_list.window then Popups.openWifi{ onChanged = changed, first_tap = true } end
        redraw()
    end, { silent = true, first_tap = true, stock_picker = not wifi_list, report_empty = wifi_list ~= nil, current = here })
    redraw()
    return true
end

function Popups.toggleWifiFromPanel(menu)
    wifi_panel = { menu = menu, page = menu.item_table }
    if wifi_attempt or Network.pending_connection then
        cancelConnection()
    elseif not Network:isWifiOn() then
        -- The switch can go straight to a scan, bypassing enableWifi.
        if Network.setWifiTurnedOffByUser then Network:setWifiTurnedOffByUser(false) end
        wifiConnect(true)
    elseif Network:isConnected() then
        wifiOff()
    else
        -- Keep the native choice dialog. Only its Connect action needs
        -- the cancellable scan, and Off still runs on the real manager.
        local prompt = Network
        if foregroundScan() then
            prompt = setmetatable({
                toggleWifiOn = function() wifiConnect(true) end,
                toggleWifiOff = function(_, ...) Network:toggleWifiOff(...) end,
            }, { __index = Network })
        end
        prompt:promptWifi(function() update("wifi") end, false, true)
    end
end

function Popups.chooseNetworkFromPanel(menu)
    local scan = foregroundScan()
    if not scan then return chooseNetwork(nil) end
    wifi_panel = { menu = menu, page = menu.item_table }
    return scanWifi(scan, nil, true, { choose = true, panel = wifi_panel })
end

-- The supplicant can still be busy after Cancel. Keep the popup's last
-- name and use the local interface address until the worker is gone.
local function statusNetwork(popup)
    local quiet = Network.quietWifi
    if quiet and (quiet.cleanup or quiet.fern_scan) then
        if popup and popup.last_network then return popup.last_network end
        if Network:isConnected() then return { ssid = Network.lease_ssid } end
        return
    end
    local network
    if quiet and quiet.statusNetwork then
        network = quiet:statusNetwork(function() update("wifi") end)
        if network == nil and quiet.status and Network:isConnected() and Network.lease_ssid then
            return { ssid = Network.lease_ssid, pending = true }
        end
    else
        network = Network:getCurrentNetwork()
    end
    if popup then popup.last_network = network end
    return network
end

function Popups.wifiRowValue()
    if wifi_attempt or Network.pending_connection then
        return T(_("%1 · %2"), _("Turning on…"), _("Cancel"))
    end
    if currentWifiFailure() then return wifi_failure.text end
    if Network:isWifiOn() and Network:isConnected() then
        local network = statusNetwork()
        if network == false then return _("Not connected") end
        return network and network.ssid and T(_("Connected · %1"), util.fixUtf8(network.ssid, "�")) or _("Connected")
    end
    return Network:isWifiOn() and _("Not connected") or _("Off")
end

local function wifiBody(popup)
    currentWifiFailure()
    local powered = Network:isWifiOn()
    local pending = Network.pending_connection or wifi_attempt
    local association = powered and not pending and statusNetwork(popup)
    local ready = association and Network:isConnected()
    popup:row(_("Wi-Fi"), nil, { switch(powered, (powered or pending) and wifiOff or wifiConnect) })
    if pending then
        popup:row((association and association.ssid) or _("Wi-Fi connection"), _("Connecting…"),
            { control(_("Cancel"), cancelConnection, 76) })
    elseif powered then
        local subtitle = ready and _("Connected to local network")
            or association and _("No network address") or _("Not connected")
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

local function makeWifi(context, picker)
    -- Only the final list returns power borrowed by a first tap. Close the
    -- former owner before installing the replacement results and callbacks.
    local borrowed
    if picker and wifi_list:current() then borrowed, wifi_list.borrowed = wifi_list.borrowed, nil end
    -- Keep the popup underneath active.
    local prior = wifi_list.window or current
    if prior and not context.first_tap then prior:handOff() end
    if picker then
        wifi_list:receive(picker.network_list, picker.connect_callback, borrowed, picker.disconnect_callback)
    end
    local win
    win = wifi_list:make(context, function()
        if current == win then current = nil end
        if context.onClose then context.onClose("wifi") end
    end)
    current = current or win
    return win
end

function Popups.openWifi(context)
    if wifi_list then
        local win = makeWifi(context or {})
        UIManager:show(win, "ui", win:bounds())
        return win
    end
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

-- The audiobook plugin's btnames.lua (through its btui.lua): the one lookup for
-- the name shown for a device, a Fern nickname or the device's own name. An
-- older plugin without it shows the device's own name and offers no Rename.
local function btNames(popup)
    local ui = popup.bt_ui
    local names = type(ui) == "table" and ui.names
    if type(names) == "table" and names.display and names.set then return names end
end

local function deviceName(popup, dev)
    local names = btNames(popup)
    local name = names and names.display(dev.address, dev.name)
        or (dev.name or "") ~= "" and dev.name or dev.address
    return util.fixUtf8(name, "�")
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
    local operation = { address = dev.address }
    if disconnect then
        popup.bt_disconnect = operation
    else
        if not dev.paired and not dev.connected then operation.pairing = dev end
        popup.bt_operation, popup.bt_disconnect = operation, nil
        popup.bt_connecting, popup.bt_pairing = dev.address, operation.pairing
    end
    popup.bt_error = nil
    popup.bt_device_error = nil
    local function finish(ok, reason, kind)
        if plugin._bt_closed then return end
        local active = current
        if not (active and active.kind == "bluetooth" and active.plugin == plugin) then return end
        if disconnect then
            if active.bt_disconnect ~= operation then return end
            active.bt_disconnect = nil
        else
            if active.bt_operation ~= operation then return end
            active.bt_operation, active.bt_connecting, active.bt_pairing = nil, nil, nil
        end
        if ok == false then
            active.bt_device_error = { address = dev.address, name = deviceName(active, dev),
                device = dev, kind = kind, disconnect = disconnect,
                reason = reason or _("Couldn’t connect to the device.") }
        end
        update("bluetooth")
    end
    local completion = { updateItems = function() finish() end }
    -- Both plugin versions use the passed device state. The installed version
    -- predates the separate intent argument.
    local intent = { address = dev.address, name = dev.name, paired = dev.paired, connected = disconnect }
    intent.onPaired = function()
        local active = current
        operation.pairing = nil
        if active and active.bt_operation == operation then
            active.bt_pairing = nil
            update("bluetooth")
        end
    end
    ui.btQuickConnect(plugin, intent, completion, nil, nil, intent, nil, finish)
    -- A NoReply recheck, like a pairing, can outlive the popup.
    local attempt
    if disconnect then attempt = plugin._bt_disconnect_attempt else attempt = plugin._bt_connect_attempt end
    if type(attempt) == "table" then attempt.quick_operation = operation end
    if not disconnect then popup:watchBluetooth() end
    update("bluetooth")
end

-- A Home tap and a reopened popup must see the same request, even before
-- the power worker starts. Sleep and manual actions can drop its callback.
-- It goes on after its window closes, unless an older plugin would then end what the next window asks for.
local power_requests = setmetatable({}, { __mode = "k" })
-- The canceled ones that wait for their turn-on to end, by what they say to the power worker.
local canceled_requests = setmetatable({}, { __mode = "k" })
local function powerRequest(plugin)
    local request = power_requests[plugin]
    if request and (plugin._bt_closed and not plugin.liftBluetoothHold or plugin._bt_suspended
            or request.action ~= plugin:currentReadAlongBluetoothAction()) then
        power_requests[plugin] = nil
        return
    end
    return request
end

local function btPower(plugin, powered, popup, home)
    local previous = powerRequest(plugin)
    if previous and previous.pending then return end
    local bt = plugin.bt_manager
    if powered then
        if plugin.holdReadAlongBluetooth then plugin:holdReadAlongBluetooth(true) end
        if not bt:powerOff() then notifyBluetooth(popup, _("Couldn’t turn Bluetooth off.")) end
    else
        -- After a wake, its power-on may still run in the background (audiobook.koplugin/wakewrite.lua).
        if bt.waitForWakeWrite then bt.waitForWakeWrite("Bluetooth on") end
        -- Reuse the shared async power worker where available. Follow the
        -- plugin's saved-device preference after explicitly lifting manual Off.
        local request = { action = plugin:currentReadAlongBluetoothAction(), pending = true }
        power_requests[plugin] = request
        request.wanted_before = plugin.bluetoothWantedBeforeOn and plugin:bluetoothWantedBeforeOn()
        -- A scan in Bluetooth settings that is canceled, or ends with its book, leaves this turn-on alone.
        if plugin.keepBluetoothOn then request.on = plugin:keepBluetoothOn(true) end
        local function allowed()
            -- Canceled, it stays listed until the turn-on ends, as a canceled scan does (btui.lua): only then does the
            -- driver take an off. An Off by hand or a sleep since then turns Bluetooth off itself.
            if request.withdrawn then
                return not plugin._bt_suspended and request.action == plugin:currentReadAlongBluetoothAction()
            end
            return request.pending and powerRequest(plugin) == request
        end
        request.allowed = allowed
        local restore = bt._restore_request
        if popup then popup.bt_error = nil end
        local function finish(ok)
            if not allowed() then return end
            if request.withdrawn then
                if not request.wanted_before and not plugin:endWithdrawnBluetoothOn(request.list, canceled_requests) then
                    local active = current
                    if active and active.kind == "bluetooth" and active.plugin == plugin then
                        active.bt_error = _("Couldn’t turn Bluetooth off.")
                    end
                end
                return update("bluetooth")
            end
            request.pending = false
            power_requests[plugin] = nil
            if plugin.liftBluetoothHold then plugin:liftBluetoothHold(not ok) end
            if ok then
                restore = restore or bt._restore_request
                if not plugin.liftBluetoothHold and not plugin:allowReadAlongBluetooth() then plugin:holdReadAlongBluetooth(false) end
                if not restore and bt:autoReadAlongBluetoothEnabled(plugin) then bt:restoreSavedDevice(plugin) end
            end
            local failure = not ok and _("Couldn’t turn Bluetooth on. Check Bluetooth on Kobo Home.")
            local active = current
            if active and active.kind == "bluetooth" and active.plugin == plugin then
                if failure then active.bt_error = failure end
                active:watchBluetooth()
                update("bluetooth")
            elseif home then
                -- Keep the next tap available for the popup, even on failure.
                if failure and not request.seen then
                    request.failure = failure
                    power_requests[plugin] = request
                end
                if home.onChanged then home.onChanged("bluetooth") end
            elseif failure then
                message(failure)
            end
        end
        UIManager:nextTick(function()
            if request.withdrawn or not allowed() then return end
            if bt:supportsAutoReadAlongBluetooth() and bt.powerOnReadAlong then
                bt:powerOnReadAlong(allowed, finish)
                request.list = bt._readalong_power
            else
                finish(bt:powerOn())
            end
        end)
        if home and home.onChanged then home.onChanged("bluetooth") end
    end
    update("bluetooth")
end

local function showDiscovered(bt, active)
    bt:clearAudioDeviceCache()
    active.bt_discovered = {}
    for _, dev in ipairs(bt:listAudioDevices()) do
        if not dev.paired and not dev.connected then
            active.bt_discovered[#active.bt_discovered + 1] = dev
            if active.bt_device_error and active.bt_device_error.address == dev.address then
                active.bt_device_error = nil
            end
        end
    end
    update("bluetooth")
end

local function scanBluetooth(popup, plugin, bt, ui)
    -- The search of Bluetooth settings already runs: the popup shows that one, and its Cancel ends it.
    local running = plugin._bt_settings_scan
    if running and (running.cancel ~= plugin._bt_scan or plugin._bt_quick_scan) then running = nil end
    if plugin._bt_scan and not running or plugin._bt_connect_attempt or plugin._bt_closed or plugin._bt_suspended then
        return update("bluetooth") -- the tap can have cleared a failure
    end
    local scan = { settings = running }
    plugin._bt_quick_scan = scan
    popup.bt_discovered, popup.bt_error, popup.bt_scanning = nil, nil, scan
    -- Discovery has its own completion timer. It must never inherit the
    -- connect watcher's elapsed checks, even on the same event-loop turn.
    local function finish(ok, err)
        if plugin._bt_quick_scan ~= scan then return end
        plugin._bt_quick_scan = nil
        local active = current
        if not (active and active.plugin == plugin and active.bt_scanning == scan) then return end
        active.bt_scanning = nil
        if ok then
            showDiscovered(bt, active)
        elseif ok == false then
            active.bt_scan_failed = true
            notifyBluetooth(active, err or _("Couldn’t scan for devices. Try again."))
        else
            update("bluetooth")
        end
    end
    if running then
        local report, canceled = running.report, running.canceled
        running.report = function(ok, err, ...) report(ok, err, ...); finish(ok, err) end
        running.canceled = function() finish(); return canceled() end
        scan.cancel = running.cancel
    elseif bt.powerOnReadAlong then
        ui.btScanAndShow(plugin, function() finish(true) end, {
            report = finish,
            canceled = function() finish() end,
        })
        scan.cancel = plugin._bt_scan
    else
        -- The installed UI's scan schedules an unconditional result after
        -- eight seconds. Use the same discovery service with a cancellable timer.
        local task
        local function stop(ok)
            if plugin._bt_scan ~= stop then return end
            plugin._bt_scan = nil
            UIManager:unschedule(task)
            bt:stopDiscovery()
            finish(ok)
        end
        task = function() stop(true) end
        if bt:startDiscovery() then
            plugin._bt_scan, scan.cancel = stop, stop
            UIManager:scheduleIn(8, task)
        else
            finish(false)
        end
    end
    update("bluetooth")
end

-- Withdraws this On only. A Play or a scan that waits for the same turn-on goes on (main.lua of the plugin).
local function cancelPower(plugin, request)
    if request ~= powerRequest(plugin) or not request.pending then return end
    request.pending, power_requests[plugin] = false, nil
    if plugin.withdrawBluetoothOn then
        request.withdrawn, canceled_requests[request.allowed] = true, true
        plugin:withdrawBluetoothOn(request.on, request.wanted_before)
    elseif plugin.liftBluetoothHold then plugin:liftBluetoothHold(true) end -- an older plugin
    update("bluetooth")
end

local function watchBluetooth(popup)
    local plugin = popup.plugin
    local bt = plugin and plugin.bt_manager
    if not popup.visible or popup.bt_watch or not bt then return end
    if not (popup.bt_connecting or bt._restore_request or plugin._bt_connect_attempt) then return end
    local checks = 0
    popup.bt_watch = function()
        checks = checks + 1
        local connecting = bt._restore_request or plugin._bt_connect_attempt
            or (popup.bt_connecting and plugin._bt_connect_notice)
        -- Pairing a new device runs ~20 s (up to ~45 s with the second
        -- strategy) before the connect, in the background.
        local attempt = plugin._bt_connect_attempt
        local owns_attempt = popup.bt_operation and type(attempt) == "table"
            and attempt.quick_operation == popup.bt_operation
        if owns_attempt or checks < (popup.bt_pairing and 75 or 20) and connecting then
            UIManager:scheduleIn(1, popup.bt_watch)
            return
        end
        popup.bt_watch = nil
        popup.bt_operation, popup.bt_connecting, popup.bt_pairing = nil, nil, nil
        update("bluetooth")
    end
    UIManager:scheduleIn(1, popup.bt_watch)
end

function Popups.openBluetooth(context)
    context = context or {}
    local plugin = context.audiobook or (context.ui and context.ui.audiobook)
    local attempt = plugin and plugin._bt_connect_attempt
    local operation = type(attempt) == "table" and attempt.quick_operation or nil
    local disconnect = plugin and plugin._bt_disconnect_attempt
    local failure
    if context.homeBluetooth and plugin then
        local request = powerRequest(plugin)
        local bt = plugin.bt_manager
        if request then
            request.seen = true
            failure = request.failure
            if failure then power_requests[plugin] = nil end
        elseif bt and type(plugin.bluetoothTurnedOffByUser) == "function" and plugin:bluetoothTurnedOffByUser() == true
                and not (plugin._bt_closed or plugin._bt_suspended or plugin._bt_restore_pending
                    or plugin._bt_wake_request or plugin._wake_route or plugin._bt_scan
                    or plugin._bt_pending_scan_power or disconnect or attempt or bt._readalong_power or bt._restore_request)
                and Popups.status(context.ui).bluetooth == "off" and getBtUI(plugin) then
            btPower(plugin, false, nil, context)
            return
        end
    end
    if not bluetooth_popup then
        -- Bluetooth settings have the same power, devices and pairing.
        if current then current:handOff() end
        advanced({ context = context, handOff = function() end }, "audiobook_bluetooth", context.openBluetoothSettings)
        return
    end
    local popup = shown("bluetooth", _("Bluetooth"), context, nil, {
        radio = { state = bluetoothState, power = btPower, request = powerRequest,
            cancelPower = cancelPower, connect = quickConnect, scan = scanBluetooth,
            settings = advanced, ui = getBtUI },
        bt_error = failure,
        bt_operation = operation, bt_connecting = operation and operation.address, bt_pairing = operation and operation.pairing,
        bt_disconnect = disconnect and disconnect.quick_operation, bt_scanning = plugin and plugin._bt_quick_scan,
        plugin = plugin, bt_ui = context.bluetoothUI or getBtUI(plugin), watchBluetooth = watchBluetooth,
        onFernBluetoothPowerChanged = function(self, owner)
            if self == current and owner == self.plugin then self:refreshSoon() end
        end,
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
    popup:watchBluetooth()
    return popup
end

-- Every new screen's plugin, and every wake, checks the saved headphones once.
-- While that automatic check runs, a device that BlueZ reports as connected keeps
-- the connected mark. The one the check asked to connect is connecting.
-- Display only: this reads the devices just listed and touches no request.
local function staysConnected(request, devices)
    if request.manual or request.explicit then return false end
    for _, dev in ipairs(devices or {}) do
        if dev.connected and not (dev.waiting and request.sent) then return true end
    end
    return false
end

-- Bluetooth's last answer (Popups.status), whichever window asked.
local last_answer
local SAME_MOMENT = time.s(1)

-- The Kobo Libra Colour's driver takes hci0 away while Bluetooth is off. Looking for it starts no program.
local function bluetoothAdapterPresent()
    local uevent = io.open("/sys/class/bluetooth/hci0/uevent", "r")
    if uevent then uevent:close() end
    return uevent ~= nil
end

-- What Fern itself did to links, as the plugin remembers it: whether the reader disconnected the saved headphones,
-- the last sleep that turned the radio off, and the headphones its wake reconnected.
local function bluetoothNotes(plugin)
    if type(plugin.bluetoothTurnedOffByUser) ~= "function" then return {} end
    local slept = plugin.lastBluetoothSleep and plugin:lastBluetoothSleep()
    return { slept = slept, restored = slept and slept.restored,
        disconnected = not (plugin:bluetoothTurnedOffByUser() or plugin._bt_closed or plugin._bt_suspended
            or plugin:allowReadAlongBluetooth()) }
end

-- bluetoothState without asking: the last answer, and what Fern itself did since. nil when there is no answer yet.
local function lastBluetoothState(plugin)
    if not last_answer then return end
    local bt = plugin and plugin.bt_manager
    if not bt or not last_answer.stack then return {} end
    local adapter, powered = bluetoothAdapterPresent(), last_answer.powered
    if adapter ~= last_answer.adapter then powered = adapter end
    local state = { bt = bt, powered = powered, devices = {} }
    if not powered then return state end
    local pending, saved = bt._restore_request, plugin:getSetting("bt_device_addr", nil)
    -- The saved headphones, when the reader disconnected or forgot them since.
    local notes, before = bluetoothNotes(plugin), last_answer.notes
    local gone = notes.disconnected and not before.disconnected and saved or not saved and last_answer.saved
    -- A radio that was off has dropped every link, also when a sleep turned it off and the wake on again.
    local dropped = notes.slept ~= before.slept
    local restored = (dropped or notes.restored ~= before.restored) and notes.restored
    local function add(address, connected, ready)
        if address == gone then connected, ready = false, false end
        state.devices[#state.devices + 1] = { address = address, connected = connected, ready = ready,
            waiting = pending and pending.addr == address }
    end
    for _, dev in ipairs(last_answer.powered and not dropped and last_answer.devices or {}) do
        add(dev.address, dev.connected, dev.ready)
    end
    if restored then add(restored, true, true) end
    local engine = plugin.media_engine
    if engine and engine:isPlaying() and (engine._pulse_sink or ""):find("^bluez") then
        state.devices[#state.devices + 1] = { connected = true }
    end
    return state
end

-- Report current state without enabling radios, joining networks or initiating a
-- Bluetooth action. The manager's short device cache is sufficient for the bar.
-- known: only what Fern knows without asking the radios or starting a program, for a picture that must not wait.
-- That is nil before the first answer, and `fresh` when the last answer is of this same moment.
function Popups.status(host, known)
    local plugin = host and host.audiobook
    local state
    if known then
        state = lastBluetoothState(plugin)
        if not state then return end
    end
    local wifi, address = "off", nil
    if Network.pending_connection or wifi_attempt then
        wifi = "joining"
    elseif Network:isWifiOn() then
        address = Network:isConnected()
        local network
        if known then
            -- An address may be there without a network, which only the Wi-Fi service can tell: its last answer
            -- stands while the address does. A new address counts as connected.
            network = not last_answer.address or last_answer.wifi == "connected"
        else
            network = address and statusNetwork()
        end
        wifi = address and network and "connected" or "idle"
    end
    state = state or bluetoothState(plugin)
    local bluetooth = "unavailable"
    if state.bt then
        local popup = current
        local own_action = popup and popup.kind == "bluetooth" and popup.plugin == plugin and popup.bt_connecting
        local request = powerRequest(plugin)
        local check = state.bt._restore_request
        if plugin._bt_connect_attempt or own_action or request and request.pending
                or check and not staysConnected(check, state.devices) then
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
    if known then
        return { wifi = wifi, bluetooth = bluetooth, fresh = time.now() - last_answer.at < SAME_MOMENT
            and wifi == last_answer.wifi and bluetooth == last_answer.bluetooth }
    end
    if plugin and plugin.bt_manager then
        last_answer = { at = time.now(), wifi = wifi, address = address, bluetooth = bluetooth, stack = state.bt ~= nil,
            powered = state.powered, devices = state.devices, adapter = bluetoothAdapterPresent(),
            notes = bluetoothNotes(plugin), saved = plugin:getSetting("bt_device_addr", nil) }
    end
    return { wifi = wifi, bluetooth = bluetooth }
end

-- Replace the pinned picker at its constructor too. This keeps the direct
-- Forget and early password save in its local NetworkItem out of every
-- supported route, including a gesture or the manager's own fallback.
local function installNetworkList()
    if not Network.saveNetwork or not Network.deleteNetwork then return end
    local scan = foregroundScan()
    if not scan then return end
    local ok, picker = pcall(require, "ui/widget/networksetting")
    if not ok or type(picker) ~= "table" or not picker.is_network_picker
        or type(picker.new) ~= "function" or type(picker.getConnectedItem) ~= "function" then return end
    local loaded, list = pcall(dofile, directory .. "FernWifiPopup.lua")
    if not loaded or type(list) ~= "table" or not list.new then return end
    wifi_list = list.new{
        update = function() update("wifi") end, open = Popups.openWifi,
        off = wifiOff, cancel = cancelConnection, settings = Popups.openNetworkSettings,
        network = statusNetwork, disconnect = wifiDisconnect,
        scan = function(...)
            wifi_failure = nil
            return scan(...)
        end,
        failure = currentWifiFailure,
        clear = function() wifi_failure = nil end,
    }
    list.installPrompts()
    local new = picker.new
    function picker:new(options, ...)
        if self ~= picker or not options or type(options.network_list) ~= "table" then
            return new(self, options, ...)
        end
        return makeWifi({}, options)
    end
end
installNetworkList()

return Popups
