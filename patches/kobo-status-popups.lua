-- Adapter used by the shared Home and reader Status Bar.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Popups = dofile(directory .. "KoboStatusPopups.lua")

local openers = {
    wifi = Popups.openWifi,
    bluetooth = Popups.openBluetooth,
    screen = Popups.openScreen,
}

return {
    status = Popups.status,
    advancedScreen = Popups.openAdvancedScreen,
    networkSettings = Popups.openNetworkSettings,
    toggleWifiFromPanel = Popups.toggleWifiFromPanel,
    wifiRowValue = Popups.wifiRowValue,
    open = function(action, host, on_status_changed)
        local open = openers[action]
        if not open then return end
        -- With Wi-Fi off, the first tap turns it on, on Home and in a book.
        if action == "wifi" and Popups.tapWifi(on_status_changed) then return end
        local chrome = package.loaded.kobo_reader_chrome
        return open{
            ui = host,
            homeBluetooth = action == "bluetooth" and host and host.file_chooser
                and chrome and chrome.isHome and chrome.isHome(host.file_chooser),
            onChanged = on_status_changed and function() on_status_changed() end,
        }
    end,
}
