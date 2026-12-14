-- Adapter used by the shared Home and reader Status Bar.
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Popups = dofile(directory .. "KoboStatusPopups.lua")
local Network = require("ui/network/manager")

local openers = {
    wifi = Popups.openWifi,
    bluetooth = Popups.openBluetooth,
    screen = Popups.openScreen,
}

-- Temporary radio loss and sleep still open the popup. Only a tap
-- after the user's Off is an On, and that tap clears the choice.
local function startHomeWifi(host, changed)
    local chrome = package.loaded.kobo_reader_chrome
    if not (host and host.file_chooser and chrome and chrome.isHome and chrome.isHome(host.file_chooser)) then
        return false
    end
    local quiet = Network.quietWifi
    if not (quiet and quiet.request and G_reader_settings
            and G_reader_settings:isTrue("fern_wifi_user_off")) then return false end
    if quiet.connection or quiet.cleanup or not Network.setWifiTurnedOffByUser
            or Network.pending_connectivity_check or Popups.status().wifi ~= "off" then
        return false
    end
    Network:setWifiTurnedOffByUser(false)
    quiet:request(changed, { on_failure = changed })
    if changed then changed() end
    return true
end

return {
    status = Popups.status,
    advancedScreen = Popups.openAdvancedScreen,
    networkSettings = Popups.openNetworkSettings,
    toggleWifiFromPanel = Popups.toggleWifiFromPanel,
    wifiRowValue = Popups.wifiRowValue,
    open = function(action, host, on_status_changed)
        local open = openers[action]
        if not open then return end
        if action == "wifi" and startHomeWifi(host, on_status_changed) then return end
        local chrome = package.loaded.kobo_reader_chrome
        return open{
            ui = host,
            homeBluetooth = action == "bluetooth" and host and host.file_chooser
                and chrome and chrome.isHome and chrome.isHome(host.file_chooser),
            onChanged = on_status_changed and function() on_status_changed() end,
        }
    end,
}
