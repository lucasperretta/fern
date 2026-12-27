-- run-host:
-- covers: patches/KoboBatteryIcon.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua patches/KoboStatusPopups.lua patches/KoboPopup.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: forks/audiobook.koplugin/btnames.lua forks/audiobook.koplugin/btui.lua
-- covers: patches/FernBluetoothPopup.lua patches/FernWindow.lua
-- covers: patches/FernConnectionActions.lua patches/FernLightWindow.lua patches/FernNumber.lua
-- tier: everyday
-- The status bar's Wi-Fi and Bluetooth marks: a state change redraws only its own slot and never moves its
-- neighbor, a paint that reads new radio states queues a refresh for every mark it changed, and on the Libra
-- Colour the bar waits for the screen before a tap opens something and before a changed mark is painted.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ settings = { kobo_theme_bars = false } }
local bar = T.use("status-bar")
local BB = require("ffi/blitbuffer")
local WIFI, BLUETOOTH = 3, 4
local radios, refreshes = bar.radios, bar.refreshes
local height = bar.StatusBar.height()

do -- At Home the Bluetooth mark's refresh goes through Home's queue for color refreshes.
    local status = bar.open(false)
    bar.frame(status):free()
    local region, menu, parent
    status.host.file_chooser = {}
    package.loaded.fern_home_progress = { queueHomeColorRefresh = function(of, on, get_region)
        menu, parent, region = of, on, get_region()
        return true
    end }
    radios.bluetooth = "ready"
    bar.settle()
    status:refreshRadios(true)
    local slot = status.slots[BLUETOOTH].region
    check(menu == status.host.file_chooser and parent == status.host, "the color refresh is asked for Home's own list")
    check(region and region.x == slot.x and region.w == slot.w,
        "Home Bluetooth offers exactly its own region for the color refresh")
    eq(#refreshes, 0, "accepted Home Bluetooth refresh skips the ordinary dispatch")
    package.loaded.fern_home_progress = nil
    radios.bluetooth = "idle"
    status:free()
end

-- Every text drawn on the bar itself; the small pictures it measures ink in and the battery's digits are not.
local drawn = {}
local paintText = bar.widgets.TextWidget.paintTo
function bar.widgets.TextWidget:paintTo(bb, ...)
    if bb:getWidth() == k.screen:getWidth() then drawn[#drawn + 1] = self.text end
    return paintText(self, bb, ...)
end
-- The audiobook plugin with a device, whose name is wherever the plugin keeps it.
local NAME, NETWORK = "Headphones", "Fixture"
local function player()
    local settings = { bt_device_name = NAME, bt_device_address = "AA:00:00:00:00:01",
        bluetooth_nicknames = { ["AA:00:00:00:00:01"] = NAME } }
    return { bt_device_name = NAME, settings = settings, getSetting = function(_, key, default)
        if settings[key] ~= nil then return settings[key] end
        return default
    end, bt_manager = { bt_device_name = NAME, _device = { name = NAME, connected = true } } }
end
for _, reader in ipairs({ true, false }) do -- A dot beside the Bluetooth mark says that audio is connected.
    local kind = reader and "reader" or "home"
    for _, state in ipairs({ "ready", "linked", "connected", "routing", "idle", "off", "unavailable" }) do
        radios.bluetooth = state
        local status = bar.open(reader)
        bar.window.audiobook = player()
        drawn = {}
        local bb, slot = bar.frame(status), status.slots[BLUETOOTH]
        for i, other in ipairs(status.slots) do
            check(i == 5 or not other.label, kind .. " Bluetooth " .. state .. ": no name, only the clock has text")
        end
        eq(table.concat(drawn, " | "), "19:42", kind .. " Bluetooth " .. state .. ": the texts the bar draws")
        local ink = slot.icon_x + slot.icon_ink.right -- the dot is in the slot, right of all of the mark's ink
        local dot
        for x = ink + 1, slot.region.x + slot.region.w - 1 do
            for y = 0, height - 1 do
                if bar.is(bb, x, y, { 0, 0, 0 }) then
                    dot = dot or { left = x, right = x, top = y, bottom = y }
                    dot.right, dot.top, dot.bottom = x, math.min(dot.top, y), math.max(dot.bottom, y)
                end
            end
        end
        if state == "ready" or state == "linked" or state == "connected" then
            local width, tall = dot and dot.right - dot.left + 1, dot and dot.bottom - dot.top + 1
            check(dot and width == tall and width >= 9 and width <= 13 and not bar.is(bb, dot.left, dot.top, { 0, 0, 0 })
                and dot.top > height / 2, kind .. " Bluetooth " .. state .. ": a round dot at the foot of the mark, "
                .. tostring(width) .. " by " .. tostring(tall))
        else
            check(not dot, kind .. " Bluetooth " .. state .. ": no dot")
        end
        bb:free(); status:free()
    end
end
radios.bluetooth = "idle"
bar.widgets.TextWidget.paintTo = paintText

do -- What tells the bar that a radio changed: events, and calls that stock and the plugin send no event for.
    local network, picker = bar.network, package.loaded["ui/widget/networksetting"]
    local function lease(_, answer) return answer end
    network.obtainIP, network.releaseIP, picker.onCloseWidget = lease, lease, lease
    local manager = { restoreReadAlongBluetooth = lease, clearAudioDeviceCache = lease }
    local status = bar.open(false)
    bar.window.audiobook = { bt_manager = manager }
    local restore, clear = manager.restoreReadAlongBluetooth, manager.clearAudioDeviceCache
    bar.frame(status):free()
    local Event = require("ui/event")
    local function follows(what, radio, tell)
        radios[radio] = radio == "wifi" and (radios.wifi == "off" and "connected" or "off")
            or radios.bluetooth == "off" and "idle" or "off"
        bar.settle()
        tell()
        k.ui.tick()
        local slot = status.slots[radio == "wifi" and WIFI or BLUETOOTH]
        check(#refreshes == 1 and slot.icon_name:find("off") == (radios[radio] == "off" and #slot.icon_name - 2 or nil),
            what .. " updates the " .. radio .. " mark, got " .. slot.icon_name .. " and " .. #refreshes .. " refreshes")
    end
    for _, event in ipairs({ "NetworkConnecting", "NetworkConnected", "NetworkDisconnected" }) do
        follows(event, "wifi", function() status:handleEvent(Event:new(event)) end)
    end
    follows("FernBluetoothPowerChanged", "bluetooth", function() status:handleEvent(Event:new("FernBluetoothPowerChanged")) end)
    follows("a new lease", "wifi", function() eq(network:obtainIP(7), 7, "stock's answer is passed on") end)
    follows("a lease given back", "wifi", function() network:releaseIP() end)
    follows("closing the network list", "wifi", function() picker:onCloseWidget() end)
    follows("the plugin's reconnect", "bluetooth", function() manager:restoreReadAlongBluetooth() end)
    follows("the end of that reconnect", "bluetooth", function()
        status.bluetooth_request = {} -- the request the bar saw last is gone
        manager:clearAudioDeviceCache()
    end)
    bar.settle()
    radios.bluetooth = "idle"
    manager:clearAudioDeviceCache()
    k.ui.tick()
    eq(#refreshes, 0, "a cache cleared during playback is not a change")
    status:free()
    check(network.obtainIP == lease and network.releaseIP == lease and picker.onCloseWidget == lease
        and manager.restoreReadAlongBluetooth == restore and manager.clearAudioDeviceCache == clear,
        "a closed bar listens to nothing")
    radios.wifi, radios.bluetooth = "connected", "idle"
end

local STATES = { "connected", "joining", "idle", "off", "unavailable" }
local WIFI_ICONS = { connected = "wifi", joining = "wifi-idle", idle = "wifi-idle", off = "wifi-off", unavailable = "wifi-off" }
local BLUETOOTH_ICONS = { connected = "bluetooth", linked = "bluetooth", ready = "bluetooth",
    routing = "bluetooth-idle", idle = "bluetooth-idle", off = "bluetooth-off", unavailable = "bluetooth-off" }

-- A patterned Home background shows any opaque rectangle left by a partial refresh.
package.loaded.kobo_home_background = { paintStrip = function(bb, x, y, w, h, bottom)
    assert(bottom == false)
    bb:paintRect(x, y, w, h, BB.Color8(0xe0))
    for column = 0, w - 1, 7 do bb:paintRect(x + column, y, 1, h, BB.Color8(0xd0)) end
    return true
end }

for _, reader in ipairs({ true, false }) do
    local kind = reader and "reader" or "home"
    local status = bar.open(reader)
    local before = bar.frame(status)
    local slot = status.slots[WIFI]
    local x, y = slot.icon_x + 10, math.floor(height / 2)
    local taps, waited = 0, nil
    slot.action = function() taps, waited = taps + 1, bar.vsyncs end
    bar.settle()
    bar.vsyncs = 0
    bar.gesture(status, "touch", x, y)
    bar.gesture(status, "release", x, y)
    local pressed = bar.frame(status)
    check(#refreshes == 0 and bar.stale(before, pressed) == 0 and bar.vsyncs == 0, kind .. " no press-only repaint")
    check(bar.gesture(status, "tap", x, y) and taps == 1 and waited == 1 and bar.vsyncs == 1, kind .. " tap waits before dispatch")
    status:refreshRadios(true)
    eq(bar.vsyncs, 1, kind .. " unchanged radios do not wait")
    radios.wifi = "off"
    status:refreshRadios(true)
    check(bar.vsyncs == 2 and #refreshes == 1, kind .. " one wait before the changed radio refresh")
    k.settings.color_rendering, radios.wifi = false, "connected"
    status:refreshRadios(true)
    eq(bar.vsyncs, 2, kind .. " grayscale refresh does not wait")
    k.settings.color_rendering = nil
    pressed:free()

    for _, state in ipairs({ "ready", "linked", "connected", "routing", "idle", "off", "unavailable", "idle" }) do
        local expected = BLUETOOTH_ICONS[state]
        local slot = status.slots[BLUETOOTH]
        local old = slot.icon_name
        radios.bluetooth = state
        bar.settle()
        status:refreshRadios(true)
        local after = bar.frame(status)
        check(slot.icon_name == expected and slot.icon.alpha, kind .. " Bluetooth " .. state)
        eq(#refreshes, old == expected and 0 or 1, kind .. " Bluetooth refresh " .. state)
        eq(bar.stale(before, after), 0, kind .. " stale Bluetooth " .. state)
        before:free()
        before = after
    end
    bar.network.pending_connectivity_check = true
    status:refreshRadios(true)
    eq(status.slots[WIFI].icon_name, "wifi-idle", kind .. " checking a connection")
    bar.network.pending_connectivity_check = nil
    before:free(); status:free()

    for _, a in ipairs(STATES) do
        for _, b in ipairs(STATES) do
            if a ~= b then
                local where = ("%s %s->%s"):format(kind, a, b)
                -- A Wi-Fi event: only the Wi-Fi slot is redrawn, Bluetooth stays put.
                radios.wifi = a
                local status = bar.open(reader)
                local before = bar.frame(status)
                local wifi, bluetooth = status.slots[WIFI], status.slots[BLUETOOTH]
                local bluetooth_x, region = bluetooth.icon_x, wifi.region:copy()
                radios.wifi = b
                bar.settle()
                status:refreshRadios(true)
                local after = bar.frame(status)
                eq(bluetooth.icon_x, bluetooth_x, where .. ": the Bluetooth mark stays")
                check(wifi.region.x == region.x and wifi.region.w == region.w, where .. ": the Wi-Fi touch region stays")
                check(wifi.icon_name == WIFI_ICONS[b] and wifi.icon.alpha, where .. ": the Wi-Fi icon")
                eq(#refreshes, WIFI_ICONS[a] == WIFI_ICONS[b] and 0 or 1, where .. ": regions refreshed")
                eq(after:getPixel(0, 0):getColor8().a, reader and 255 or 0xd0, where .. ": background")
                eq(bar.stale(before, after), 0, where .. ": stale pixels after the event")
                before:free(); after:free(); status:free()

                -- A paint that reads the radios (the audiobook's Bluetooth manager appeared) while Wi-Fi
                -- changed without an event.
                radios.wifi = a
                status = bar.open(reader)
                before = bar.frame(status)
                radios.wifi = b
                status.host.audiobook = { bt_manager = {} }
                bar.settle()
                after = bar.frame(status)
                eq(bar.stale(before, after), 0, where .. ": stale pixels after a paint that read new radios")
                before:free(); after:free(); status:free()
            end
        end
    end
    radios.wifi = "connected"
end

-- ── A tap opens the popup of the radio under the finger ─────────────────
do
    package.loaded.kobo_home_background = nil
    T.module("audiobook_gettext", require("gettext"))
    T.patch("KoboTheme").tintedIcon = function(file, size) -- the drawing needs stock's renderer
        return T.use("widgets").IconWidget:new{ file = file, width = size, height = size }
    end
    local popups = T.patch("kobo-status-popups")
    local on, asked = {}, {} -- which radio is on; the calls that would switch one
    local function switches(object, ...)
        for _, name in ipairs({ ... }) do object[name] = function() asked[#asked + 1] = name end end
    end
    local network = bar.network
    function network:isWifiOn() return on.wifi end
    function network:isConnected() return on.wifi end
    function network:getCurrentNetwork() return on.wifi and { ssid = NETWORK } or nil end
    switches(network, "toggleWifiOn", "toggleWifiOff", "turnOnWifi", "turnOffWifi", "disableWifi", "promptWifi",
        "setWifiTurnedOffByUser")
    local bt = { getStackType = function() return "bluez" end, listAudioDevices = function() return {} end,
        clearAudioDeviceCache = function() end }
    function bt:isPowered() return on.bluetooth end
    switches(bt, "powerOn", "powerOff", "powerOnReadAlong")
    local function power(popup)
        if popup.kind == "bluetooth" then return popup.model.powered and "On" or "Off" end
        for _, row in ipairs(popup.layout) do
            for _, target in ipairs(row) do if target.id == "power" then return target[1][1][1].text end end
        end
    end
    for combination = 0, 3 do
        on.wifi, on.bluetooth = combination % 2 == 1, combination >= 2
        local where = ("Wi-Fi %s, Bluetooth %s: "):format(on.wifi and "on" or "off", on.bluetooth and "on" or "off")
        local status = bar.open(true)
        status.popups = popups
        bar.window.audiobook = { bt_manager = bt, path = T.plugin(), getSetting = function() end }
        bar.frame(status):free()
        k.ui.advance(2) -- the first picture shows the marks as last seen; the radios are asked after it
        eq(status.slots[WIFI].icon_name, on.wifi and "wifi" or "wifi-off", where .. "the Wi-Fi mark")
        eq(status.slots[BLUETOOTH].icon_name, on.bluetooth and "bluetooth-idle" or "bluetooth-off", where .. "the Bluetooth mark")
        for _, kind in ipairs({ "wifi", "bluetooth" }) do
            local slot = status.slots[kind == "wifi" and WIFI or BLUETOOTH]
            local x, y = slot.icon_x + 10, math.floor(height / 2)
            local before = #k.ui.windows()
            bar.gesture(status, "touch", x, y)
            eq(#k.ui.windows(), before, where .. "touching " .. kind .. " opens nothing yet")
            check(bar.gesture(status, "tap", x, y), where .. "the bar takes the tap on " .. kind)
            local windows = k.ui.windows()
            local popup = windows[#windows]
            check(#windows == before + 1 and popup.kind == kind, where .. "a tap on the " .. kind .. " mark opens its popup, got "
                .. tostring(popup.kind))
            eq(power(popup), on[kind] and "On" or "Off", where .. "the switch in the " .. kind .. " popup")
            k.ui.manager:close(popup)
        end
        eq(table.concat(asked, " "), "", where .. "a tap on a mark switches no radio")
        status:free()
    end
end
T.finish()
