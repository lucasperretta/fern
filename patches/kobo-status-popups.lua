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
        return open{
            ui = host,
            onChanged = on_status_changed and function() on_status_changed() end,
        }
    end,
}
