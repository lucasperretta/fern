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
local wifi_failure, wifi_attempt, wifi_panel
local bluetooth_ui = setmetatable({}, { __mode = "k" })

-- Every caller reports a failure, so the message stays until the next tap or
-- key (stock InfoMessage without a timeout), and a reader who looks up late
-- still sees why something failed.
local function message(text)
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
    if current and current.kind == kind then
        current:refreshSoon()
        if current.context.onChanged then current.context.onChanged(kind) end
    end
end

local function shown(kind, title, context, build, handlers)
    if current then current:handOff() end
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
                -- The stock frontlight dialog is smaller than this popup, so
                -- this is a plain close: its regional flash merges with the
                -- dialog's first paint and clears the uncovered text.
                popup:close()
                UIManager:broadcastEvent(Event:new("ShowFlDialog"))
            end)
        end
    end
    popup:action(_("Advanced screen settings"), "settings", function()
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

local wifi_radio_fault_text = _("Wi-Fi isn’t responding. Restart the Kobo to fix it.")

local function failedWifi()
    -- A MediaTek radio that stopped taking power changes only recovers after a restart.
    local fault = Network.quietWifi and Network.quietWifi.radioFault and Network.quietWifi:radioFault()
    wifi_failure = { text = fault and wifi_radio_fault_text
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

local function showNetworks(popup, networks, ready)
    local changed = popup and popup.context.onChanged
    local function onChanged()
        if changed then changed("wifi") end
        update("wifi")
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
        if reason == "failed" then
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
    end, { current = stillHere, cancel = native and native.cancel, keep_choice = native and native.keep_choice })
    update("wifi")
end

-- Also serve KOReader's hold, gesture, prompt and explicit connection
-- wait. Its manager falls back to the stock path without this module.
function Network:fernScan(callback, interactive, choose, cancel, keep_choice)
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
    Network:disableWifi(function()
        if Network:isWifiOn() then wifi_failure = { text = _("Couldn’t turn Wi-Fi off.") } end
        update("wifi")
    end, explicit_off)
    update("wifi")
end

local function wifiOff() stopWifi(true) end
local function cancelConnection()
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

function Popups.toggleWifiFromPanel(menu)
    wifi_panel = { menu = menu, page = menu.item_table }
    if wifi_attempt or Network.pending_connection then
        cancelConnection()
    elseif not Network:isWifiOn() then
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
    local network = Network:getCurrentNetwork()
    if popup then popup.last_network = network end
    return network
end

function Popups.wifiRowValue()
    if wifi_attempt or Network.pending_connection then
        return T(_("%1 · %2"), _("Turning on…"), _("Cancel"))
    end
    if wifi_failure then return wifi_failure.text end
    if Network:isWifiOn() and Network:isConnected() then
        local network = statusNetwork()
        return network and network.ssid and T(_("Connected · %1"), util.fixUtf8(network.ssid, "�")) or _("Connected")
    end
    return Network:isWifiOn() and _("Not connected") or _("Off")
end

local function wifiBody(popup)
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
    local function finish(ok, reason)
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
                reason = reason or _("Couldn’t connect to the device.") }
        end
        update("bluetooth")
    end
    local completion = { updateItems = function() finish() end }
    -- Both plugin versions use the passed device state. The installed version
    -- predates the separate intent argument.
    local intent = { address = dev.address, name = dev.name, paired = dev.paired, connected = disconnect }
    ui.btQuickConnect(plugin, intent, completion, nil, nil, intent, nil, finish)
    -- A NoReply recheck, like a pairing, can outlive the popup.
    local attempt
    if disconnect then attempt = plugin._bt_disconnect_attempt else attempt = plugin._bt_connect_attempt end
    if type(attempt) == "table" then attempt.quick_operation = operation end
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
        popup.focus_id = removed and _("Pair new device…") or dev.address .. "-actions"
        update("bluetooth")
    end
    update("bluetooth")
end

-- R82: a Fern-only nickname, saved by address in Fern's settings (never a
-- BlueZ alias). Empty saves back to the device's own name; Reset appears only
-- while a nickname exists. Forget keeps it, so pairing again brings it back.
local function renameDevice(popup, dev)
    local names = btNames(popup)
    if not names then return end
    local InputText = require("ui/widget/inputtext")
    local Horizontal = require("ui/widget/horizontalgroup")
    local HSpace = require("ui/widget/horizontalspan")
    local screen = Device.screen
    local original = names.original(dev.address, dev.name)
    local nickname = names.nickname(dev.address)
    local dialog, field
    local paint = popup.paintTo

    local function save()
        -- The keyboard schedules Enter after its press animation.
        if not dialog.visible then return end
        names.set(dev.address, field:getText(), original)
        dialog:close()
    end

    dialog = Popup:new{
        title = _("Rename device"),
        header_icon = "bluetooth",
        header_detail = _("This name appears only in Fern."),
        hand_off = true,
        is_always_active = true, -- Receive taps outside the modal keyboard.
        focus_id = "device-name",
        build = function(card)
            local border, pad = math.max(1, card:u(1)), card:u(5)
            field = InputText:new{
                id = "device-name", parent = card, text = nickname or original, hint = original,
                width = card.body_width - 2 * (border + pad), height = card:u(28),
                bordersize = border, padding = pad, margin = 0,
                scroll = true, enter_callback = save,
            }
            function field:onActivate()
                save()
                return true
            end
            card:add(field, { field })
            local function button(label, run, limit, style)
                local text = card:text(label, 16, limit)
                local width = math.min(limit, math.max(card:u(62), text:getSize().w + card:u(16)))
                text:free()
                return card:control({ text = label, run = run }, width, style), width
            end
            local save_button, save_width = button(_("Save"), save, math.floor(card.body_width / 3))
            local actions, targets = Horizontal:new{ align = "center" }, {}
            local gap = card.body_width - save_width
            if nickname then
                local reset, reset_width = button(_("Reset to original name"), function()
                    names.reset(dev.address, original)
                    card:close()
                end, gap - card:u(6), "plain")
                actions[1], targets[1] = reset, reset
                gap = gap - reset_width
            end
            actions[#actions + 1] = HSpace:new{ width = gap }
            actions[#actions + 1], targets[#targets + 1] = save_button, save_button
            card:add(actions, targets)
        end,
        closed = function()
            field:onCloseKeyboard()
            popup.paintTo = paint
            popup.bt_device = nil
            popup.focus_id = dev.address .. "-actions"
            if popup.visible then UIManager:setDirty(popup, "ui", popup:bounds()) end
            update("bluetooth")
        end,
    }

    function dialog:onKeyboardHeightChanged()
        local old = self.painted_bounds
        -- Keep the original full-screen tap range, even when the keyboard is hidden.
        local area = screen:getSize()
        area.h = area.h - field:getKeyboardDimen().h
        self[1].dimen, self.dimen = area, area
        if old then
            UIManager:setDirty("all", "ui", old:combine(self:bounds()))
        end
    end

    function dialog:onOutside(_, ges)
        if ges and ges.pos and not self:bounds():contains(ges.pos) and field:isKeyboardVisible() then
            if not field:getKeyboardDimen():contains(ges.pos) then field:onCloseKeyboard() end
            return true
        end
        return Popup.onOutside(self, nil, ges)
    end

    -- The Bluetooth card stays live, but only the rename card paints until it closes.
    popup.paintTo = function() end
    UIManager:setDirty("all", "ui", popup:bounds())
    dialog:onKeyboardHeightChanged()
    UIManager:show(dialog)
    if not ((Device:hasKeyboard() or Device:hasScreenKB()) and G_reader_settings:nilOrFalse("virtual_keyboard_enabled")) then
        field:onShowKeyboard()
    end
end

-- A Home tap and a reopened popup must see the same request, even before
-- the power worker starts. Sleep and manual actions can drop its callback.
local power_requests = setmetatable({}, { __mode = "k" })
local function powerRequest(plugin)
    local request = power_requests[plugin]
    if request and (plugin._bt_closed or plugin._bt_suspended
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
        -- Reuse the shared async power worker where available. Follow the
        -- plugin's saved-device preference after explicitly lifting manual Off.
        local request = { action = plugin:currentReadAlongBluetoothAction(), pending = true }
        power_requests[plugin] = request
        local function allowed()
            return request.pending and powerRequest(plugin) == request
        end
        local restore = bt._restore_request
        if popup then popup.bt_error = nil end
        local function finish(ok)
            if not allowed() then return end
            request.pending = false
            power_requests[plugin] = nil
            if ok then
                restore = restore or bt._restore_request
                if not plugin:allowReadAlongBluetooth() then plugin:holdReadAlongBluetooth(false) end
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
            if not allowed() then return end
            if bt:supportsAutoReadAlongBluetooth() and bt.powerOnReadAlong then
                bt:powerOnReadAlong(allowed, finish)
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
    if plugin._bt_scan or plugin._bt_connect_attempt or plugin._bt_closed or plugin._bt_suspended then return end
    local scan = {}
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
            notifyBluetooth(active, err or _("Couldn’t scan for devices. Try again."))
        else
            update("bluetooth")
        end
    end
    if bt.powerOnReadAlong then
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
        popup:row(T(_("Forget %1?"), deviceName(popup, dev)),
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
    local request = powerRequest(plugin)
    popup:row(_("Bluetooth"), request and request.pending and _("Turning on…") or nil,
        { switch(state.powered, function() btPower(plugin, state.powered, popup) end) })
    local failure = popup.bt_device_error
    if state.powered then
        for i, dev in ipairs(state.devices) do
            local waiting = dev.waiting or popup.bt_connecting == dev.address
            local status = waiting and _("Waiting for audio…")
                or failure and failure.address == dev.address and failure.reason
                or dev.ready and _("Ready for audiobook audio")
                or dev.unverified and _("Connected · Audio not confirmed yet")
                or dev.connected and _("Connected · No audio") or _("Not connected")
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
            popup:row(deviceName(popup, dev), status, actions)
            if failure and failure.address == dev.address then failure = nil end
            if popup.bt_device == dev.address then
                if dev.connected then
                    popup:action(_("Disconnect"), "bluetooth", function() quickConnect(popup, dev, true) end)
                end
                if btNames(popup) then
                    popup:action(_("Rename…"), "bluetooth", function() renameDevice(popup, dev) end)
                end
                if dev.paired then
                    popup:action(_("Forget device…"), "x", function() confirmForget(popup, dev) end)
                end
            end
        end
        local pairing = popup.bt_pairing
        if pairing then
            for _i, dev in ipairs(state.devices) do
                if dev.address == pairing.address then pairing = nil; break end
            end
        end
        if pairing then
            popup:row(deviceName(popup, pairing), _("Pairing…"), { control(_("Cancel"), function()
                if plugin.holdReadAlongBluetooth then plugin:holdReadAlongBluetooth(nil) end
                popup.bt_connecting, popup.bt_pairing = nil, nil
                update("bluetooth")
            end, 78, false, pairing.address .. "-primary") })
        elseif #state.devices == 0 and not failure then
            popup:row(_("No paired devices"))
        end
        if popup.bt_scanning then
            popup:row(_("Pair new device"), _("Scanning…"), { control(_("Cancel"), function()
                local scan = popup.bt_scanning
                if scan and scan.cancel and plugin._bt_scan == scan.cancel then scan.cancel() end
                popup.bt_scanning = nil
                update("bluetooth")
            end, 94, false, "cancel-headphone-scan") })
        elseif popup.bt_discovered then
            if #popup.bt_discovered == 0 then popup:row(_("No new audio devices found")) end
            -- Not `_`: that would hide gettext for the Pair label below.
            for _i, dev in ipairs(popup.bt_discovered) do
                popup:row(deviceName(popup, dev), nil,
                    { control(_("Pair"), function()
                        popup.bt_discovered = nil
                        quickConnect(popup, dev, false)
                    end, 62) })
            end
        end
        if not popup.bt_scanning then
            popup:action(_("Pair new device…"), "headphones", function()
                scanBluetooth(popup, plugin, bt, ui)
            end)
        end
    end
    -- A failed new device may never enter the paired/saved list.
    if failure then
        popup:row(failure.name, failure.reason, { { icon = "x", id = "dismiss-bluetooth-failure", run = function()
            popup.bt_device_error = nil
            update("bluetooth")
        end } })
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
    local popup = shown("bluetooth", _("Bluetooth"), context, bluetoothBody, {
        bt_error = failure,
        bt_operation = operation, bt_connecting = operation and operation.address, bt_pairing = operation and operation.pairing,
        bt_disconnect = disconnect and disconnect.quick_operation, bt_scanning = plugin and plugin._bt_quick_scan,
        plugin = plugin, bt_ui = context.bluetoothUI or getBtUI(plugin), watchBluetooth = watchBluetooth,
        before_rebuild = function(self) self.bt_snapshot = nil end,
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
        wifi = Network:isConnected() and statusNetwork() and "connected" or "idle"
    end
    local plugin = host and host.audiobook
    local state = bluetoothState(plugin)
    local bluetooth = "unavailable"
    if state.bt then
        local popup = current
        local own_action = popup and popup.kind == "bluetooth" and popup.plugin == plugin and popup.bt_connecting
        local request = powerRequest(plugin)
        if state.bt._restore_request or plugin._bt_connect_attempt or own_action or request and request.pending then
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
