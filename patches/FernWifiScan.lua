-- Foreground Wi-Fi shares the checked power path and the worker that Off,
-- suspend and exit already stop and reap. Only the parent owns widgets.
local Network = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local InfoMessage = require("ui/widget/infomessage")
local ffi = require("ffi")
local bit = require("bit")
local ffiutil = require("ffi/util")
local buffer = require("string.buffer")
local _ = require("gettext")
require("ffi/posix_h")
local C = ffi.C
local quiet = Network.quietWifi
local timeout = 65 -- same budget as a quiet connection
local capacity = 256 * 1024

-- Match the native preference order. A network already joining takes
-- precedence over a saved network with a better signal.
local function join(list)
    local current = Network:getCurrentNetwork(true)
    if not current and not Network:getCurrentNetwork() then
        for _, entry in ipairs(list) do
            if entry.password and Network:authenticateNetwork(entry, true) then
                current = Network:getCurrentNetwork(true)
                if current then break end
            end
        end
    end
    if not current and #(Network:getConfiguredNetworks() or {}) > 0 then
        for _ = 1, 60 do
            ffiutil.usleep(250000)
            current = Network:getCurrentNetwork(true)
            if current then break end
        end
    end
    if not current then return end
    if current.ssid == Network.lease_ssid and Network:isConnected() then return current end
    if Network:obtainIP() ~= 0 then return end
    local after = Network:getCurrentNetwork(true)
    if after and after.ssid == current.ssid and Network:isConnected() then return after end
end

local function scan(powered, choose, interactive)
    local browse = powered and choose
    if powered and not browse and Network.lease_ssid and Network:isConnected() then
        local current = Network:getCurrentNetwork(true)
        if current and current.ssid == Network.lease_ssid then return { joined = current.ssid } end
    end
    if not powered and quiet.waitForBluetooth then quiet:waitForBluetooth() end
    if not browse then
        if not quiet.enable_radio() then return end
        if powered then Network:reloadNetworks() end
    end
    local list = Network:getNetworkList()
    if list and #list == 0 and not browse then list = Network:getNetworkList() end
    if not list then return end
    table.sort(list, function(a, b) return a.signal_quality > b.signal_quality end)
    local current
    if not browse then current = join(list) end
    -- The supplicant can still join while an empty scan is retried.
    if #list == 0 then return current and { joined = current.ssid } end
    if not current and not choose and not interactive then return end
    local result = { joined = current and current.ssid }
    if choose or not current then
        -- Only public scan fields cross the process boundary. Reattach
        -- saved credentials from the parent's settings for the native list.
        result.list = {}
        if not browse then current = current or Network:getCurrentNetwork(true) end
        for i, entry in ipairs(list) do
            local connected = browse and entry.connected or current and current.ssid == entry.ssid
                and (current.bssid == "any" or current.bssid == entry.bssid)
            result.list[i] = {
                ssid = entry.ssid, bssid = entry.bssid, flags = entry.flags,
                frequency = entry.frequency, signal_level = entry.signal_level,
                signal_quality = entry.signal_quality, connected = connected,
                wpa_supplicant_id = connected and (current and current.id or entry.wpa_supplicant_id),
            }
        end
    end
    return result
end

-- Shared anonymous memory, as in ReaderRolling. A pipe could survive
-- in the supplicant or fill up before the worker can report completion.
local function worker(data, powered, choose, interactive)
    local result = scan(powered, choose, interactive)
    if not result then return false end
    local bytes = buffer.encode(result)
    if #bytes > capacity - 4 then return false end
    data[0] = #bytes
    ffi.copy(data + 1, bytes, #bytes)
    return true
end

local function readResult(data)
    local result = buffer.decode(ffi.string(data + 1, data[0]))
    if result.list then
        local saved = Network:getAllSavedNetworks()
        for _, entry in ipairs(result.list) do
            local setting = saved:readSetting(entry.ssid)
            if setting then entry.password, entry.psk = setting.password, setting.psk end
        end
    end
    return result
end

-- Only undo power we requested ourselves. Leave the user's choice,
-- an existing connection and a powered Choose network scan alone.
local function powerDown()
    if Network:isConnected() then return quiet:retryAfterCleanup() end
    local function disconnected()
        Network:queryNetworkState()
        UIManager:broadcastEvent(Event:new("NetworkDisconnected"))
        quiet:retryAfterCleanup()
    end
    if not quiet:start("cleanup", 15, function() Network:turnOffWifi() end, disconnected) then
        disconnected()
    end
end

return function(choose, interactive, done, options)
    options = options or {}
    if quiet.suspended or quiet.disabling or quiet.fern_scan then return end
    if quiet.restarting then
        if quiet:radioFault() then done("failed"); return end
        quiet:cancel()
    end

    local notice, job, data, powered, start, expire
    local cancel, original = quiet.cancel, rawget(quiet, "cancel")
    local function finish(reason, result, already_closed)
        if quiet.fern_scan ~= notice then return end
        quiet.fern_scan, quiet.cancel = nil, original
        UIManager:unschedule(start)
        UIManager:unschedule(expire)
        if not already_closed then UIManager:close(notice) end
        if data then C.munmap(data, capacity) end
        if job then Network.pending_connection = false end
        if job and quiet.manual_callbacks == job then quiet.manual_callbacks = nil end
        if not result and options.cancel then options.cancel() end
        -- Off, suspend and exit own their own cleanup and notifications.
        if reason == "external" then return end
        if job and not result then
            if reason == "failed" and interactive and quiet:radioFault() then
                -- As in noticeRadioFault(true), with the message in the
                -- row instead of another notice over the panel.
                quiet:restartDidNotHelp()
                quiet.fault_noticed = true
            end
            local function reaped()
                if not powered then powerDown() else quiet:retryAfterCleanup() end
            end
            if quiet.connection ~= job then
                reaped()
            elseif not (job.cancelScan and job.cancelScan(reaped)) then
                quiet:cancel()
                reaped()
            end
            for _, failed in ipairs(job.failures) do pcall(failed) end
        end
        if result then
            if powered and choose and Network:isConnected() then
                quiet:runCallbacks(job.callbacks, quiet.generation)
            else
                -- Keep requests queued during an offline scan with the
                -- native list until it closes or connects.
                Network.pending_connection = true
                quiet.manual_callbacks = job
                if result.joined then
                    Network.lease_ssid = result.joined
                    job.expected_ssid = result.joined
                    Network:scheduleConnectivityCheck(function()
                        if quiet.manual_callbacks == job and job.expected_ssid then done("connected") end
                    end)
                end
            end
        end
        done(reason, result)
    end
    notice = InfoMessage:new{
        text = _("Scanning for networks…"), fern_wifi_scan = true, fern_close = true,
        fern_cancel = function() finish("cancelled") end,
        dismiss_callback = function() finish("cancelled", nil, true) end,
    }
    expire = function() finish("failed") end
    start = function()
        if quiet.fern_scan ~= notice then return end
        if quiet.suspended or quiet.disabling or quiet.restarting then finish("external"); return end
        -- Home or wake may already be connecting. Never tear down that
        -- connection just to browse. Cancel while waiting leaves it alone.
        if quiet.connection or quiet.cleanup then UIManager:scheduleIn(0.25, start); return end
        if Network.pending_connection then finish("cancelled"); return end
        powered = Network:isWifiOn()
        if not options.keep_choice and not (choose and powered) then Network:setWifiTurnedOffByUser(false) end
        local ptr = C.mmap(nil, capacity, bit.bor(C.PROT_READ, C.PROT_WRITE),
            bit.bor(C.MAP_SHARED, C.MAP_ANONYMOUS), -1, 0)
        if ptr == ffi.cast("void *", -1) then finish("failed"); return end
        data = ffi.cast("uint32_t *", ptr)
        local function complete(_, success)
            if quiet.fern_scan ~= notice then return end
            if not success then finish("failed"); return end
            local ok, result = pcall(readResult, data)
            if not ok then finish("failed"); return end
            local function deliver()
                if quiet.fern_scan ~= notice then return end
                if quiet.suspended or (options.current and not options.current()) then
                    finish("cancelled")
                else
                    finish("complete", result)
                end
            end
            -- Let a tap queued during the last poll cancel before a list
            -- can cover the notice. The worker has already been reaped.
            if result.list and quiet.afterInputPoll and UIManager.insertZMQ and not quiet.poll_probe then
                -- Requests made during this last input poll still belong to the scan.
                quiet.manual_callbacks = job
                quiet:afterInputPoll(quiet.generation, deliver)
            else
                deliver()
            end
        end
        if not quiet:start("connection", timeout, function()
            return worker(data, powered, choose, interactive)
        end, complete) then finish("failed"); return end
        job = quiet.connection
        job.failures, job.persist = {}, true
        Network.pending_connection = true
        if not (choose and powered) then UIManager:broadcastEvent(Event:new("NetworkConnecting")) end
    end
    quiet.fern_scan = notice
    -- QuietWifi:cancel is the common exit, suspend and explicit Off path.
    -- Restore the instance method before calling it, also on normal finish.
    function quiet:cancel()
        finish("external")
        return cancel(self)
    end
    UIManager:show(notice)
    UIManager:scheduleIn(options.cancel and 45 or timeout, expire)
    start()
end
