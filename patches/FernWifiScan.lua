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

-- KOReader's own scan, for a list the reader waits for. When wpa_supplicant finds no saved
-- network it says so, and KOReader's scan then waits about 20 s for a rescan that may never
-- come. One scan can miss a network, so ask for a second one, and end after that.
-- Returns the list and whether both scans found no saved network. It runs in the worker.
local function scanTwice()
    local client = require("lj-wpaclient/wpaclient").__index
    local readAllEvents, missed, rescanned = client.readAllEvents, 0, false
    function client:readAllEvents(evs)
        evs = readAllEvents(self, evs)
        local kept = {}
        for _, ev in ipairs(evs) do
            local miss = ev.msg == "CTRL-EVENT-NETWORK-NOT-FOUND"
            if miss then missed = missed + 1 end
            -- Without this event a finished scan ends KOReader's scan.
            if not miss or missed < 2 then kept[#kept + 1] = ev end
        end
        for i = 1, #evs do evs[i] = kept[i] end
        if missed == 1 and not rescanned then
            rescanned = true
            self:doScan()
        end
        return evs
    end
    local ok, list = xpcall(Network.getNetworkList, quiet.worker_error or function(e) return e end, Network)
    client.readAllEvents = readAllEvents
    if not ok then error(list, 0) end
    return list, missed >= 2
end

-- Whether the scan lists a network saved in wpa_supplicant. It can report such a network as
-- not found for a while after a failed join. Its names are decoded as the scan's are.
local function savedListed(list)
    local function decoded(hex)
        local c = string.char(tonumber(hex, 16))
        return c == "\\" and "\\\\" or c
    end
    local saved = {}
    for _, entry in ipairs(Network:getConfiguredNetworks() or {}) do
        saved[(entry.ssid or ""):gsub("%f[\\]\\x(%x%x)", decoded):gsub("\\\\", "\\")] = true
    end
    for _, entry in ipairs(list) do
        if saved[entry.ssid] then return true end
    end
    return false
end

-- Match the native preference order. A network already joining takes
-- precedence over a saved network with a better signal.
local function join(list, away)
    quiet.worker_stage = "association"
    local current = Network:getCurrentNetwork(true)
    if not current and not Network:getCurrentNetwork() then
        for _, entry in ipairs(list) do
            if entry.password and Network:authenticateNetwork(entry, true) then
                current = Network:getCurrentNetwork(true)
                if current then break end
            end
        end
    end
    if not current and not (away and not savedListed(list) and not Network:getCurrentNetwork())
            and #(Network:getConfiguredNetworks() or {}) > 0 then
        for _ = 1, 60 do
            ffiutil.usleep(250000)
            current = Network:getCurrentNetwork(true)
            if current then break end
        end
    end
    if not current then return end
    if current.ssid == Network.lease_ssid and Network:isConnected() then return current end
    quiet.worker_stage = "address"
    if Network:obtainIP() ~= 0 then return end
    quiet.worker_stage = "verify"
    local after = Network:getCurrentNetwork(true)
    if after and after.ssid == current.ssid and Network:isConnected() then return after end
end

local function scan(powered, choose, interactive, report_empty)
    quiet.worker_stage = "power"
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
    quiet.worker_stage = "scan"
    local list, away
    if not browse and (choose or interactive) then
        list, away = scanTwice()
    else
        list = Network:getNetworkList()
    end
    if list and #list == 0 and (not browse or report_empty) then
        local watch = report_empty and { worker_error = quiet.worker_error } or nil
        list, away = Network:getNetworkList(watch), false
        -- Zero entries after a timeout are not evidence of an empty room.
        if watch and list and #list == 0 and (watch.failed or not watch.heard) then return end
    end
    if not list then return end
    table.sort(list, function(a, b) return a.signal_quality > b.signal_quality end)
    local current
    if not browse then current = join(list, away) end
    -- The supplicant can still join while an empty scan is retried.
    if #list == 0 then
        if current then return { joined = current.ssid } end
        if report_empty then return { failure = "empty" } end
        return
    end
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
local function worker(data, powered, choose, interactive, options)
    local result
    if options.work then
        quiet.worker_stage = "join"
        result = options.work(data)
    else
        result = scan(powered, choose, interactive, options.report_empty)
    end
    if not result then return false end
    quiet.worker_stage = "encode"
    local bytes = buffer.encode(result)
    if #bytes > capacity - 12 then return false end
    data[0] = #bytes
    ffi.copy(data + 3, bytes, #bytes)
    return true
end

local function readResult(data, public_only)
    local result = buffer.decode(ffi.string(data + 3, data[0]))
    if result.list and not public_only then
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
local function powerDown(force)
    if not force and Network:isConnected() then return quiet:retryAfterCleanup() end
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
    if quiet.suspended or quiet.disabling then return end
    if quiet.fern_scan then
        -- Asked for a list while a silent one runs: from now on it shows what it does.
        if quiet.fern_scan.fern_reveal then quiet.fern_scan.fern_reveal() end
        return
    end
    if quiet.restarting then
        if quiet:radioFault() then done("failed"); return end
        quiet:cancel()
    end

    local notice, job, data, powered, start, expire, progress
    local checking, checkTimeout, remember_on
    local disable, originalDisable
    local cancel, original = quiet.cancel, rawget(quiet, "cancel")
    local function finish(reason, result, already_closed)
        if quiet.fern_scan ~= notice then return end
        quiet.fern_scan, quiet.cancel = nil, original
        if disable and Network.disableWifi == disable then Network.disableWifi = originalDisable end
        UIManager:unschedule(start)
        UIManager:unschedule(expire)
        if not already_closed and not options.silent then UIManager:close(notice) end
        if progress then UIManager:unschedule(progress) end
        local function release()
            local id = data and data[1] > 0 and tonumber(data[1]) - 1
            if data then C.munmap(ffi.gc(data, nil), capacity); data = nil end
            return id
        end
        local released
        if not job or result or reason == "external" then released = release() end
        if checking then
            UIManager:unschedule(checkTimeout)
            if not result and quiet.manual_callbacks == job then
                Network:unscheduleConnectivityCheck()
            end
        end
        -- On success the native check clears pending_connection and
        -- drains this exact callback queue after its success callback.
        if job and not (checking and result) then
            Network.pending_connection = false
            if quiet.manual_callbacks == job then quiet.manual_callbacks = nil end
        end
        if not job and options.waiting then
            for _, cb in ipairs(options.waiting.failures or {}) do pcall(cb) end
        end
        if not result and options.cancel then options.cancel() end
        if reason == "external" then
            -- Exit has no later UI tick to run Cancel's cleanup.
            if quiet.exiting and not quiet.disabling and not quiet.connection and released and options.restore then
                local ok, restored = pcall(options.restore, released)
                if options.restored then options.restored(ok and restored) end
            end
            if job then
                for _, failed in ipairs(job.failures) do pcall(failed) end
            end
            if options.external then options.external() end
            return
        end
        if job and not result then
            if reason == "failed" and interactive and quiet:radioFault() then
                -- As in noticeRadioFault(true), with the message in the
                -- row instead of another notice over the panel.
                quiet:restartDidNotHelp()
                quiet.fault_noticed = true
            end
            local function reaped()
                local id = release()
                if id and options.restore then
                    local function restored(_, ok)
                        if options.restored then options.restored(ok) end
                        quiet:retryAfterCleanup()
                    end
                    if not quiet:start("cleanup", 24, function() return options.restore(id) end, restored) then
                        restored(nil, false)
                    end
                elseif not powered then
                    -- A first tap borrowed power. Cancel still returns it
                    -- if the worker got an address just before the tap.
                    powerDown(options.first_tap and reason == "cancelled")
                else quiet:retryAfterCleanup() end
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
            if checking then
                if remember_on then Network:setWifiTurnedOffByUser(false) end
                Network.lease_ssid = result.joined
                done("complete", result)
                done("connected")
                return
            elseif options.park and result.list and not result.joined and not Network:isConnected() then
                options.park(job)
            elseif powered and choose and Network:isConnected() then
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
                        if quiet.manual_callbacks ~= job or not job.expected_ssid then return end
                        if remember_on then Network:setWifiTurnedOffByUser(false) end
                        done("connected")
                    end)
                end
            end
        end
        done(reason, result)
    end
    local function cancelScan() finish("cancelled") end
    if options.window and not options.silent then
        notice = options.window.frame{ compact = true, icon = "wifi", body = _("Scanning for networks…"),
            actions = { { cancel = true, label = _("Cancel"), run = function() finish("cancelled", nil, true) end } } }
        notice.fern_wifi_scan, notice.fern_cancel = true, cancelScan
    else
        notice = InfoMessage:new{
            text = _("Scanning for networks…"), fern_wifi_scan = true, fern_close = true,
            fern_cancel = cancelScan, dismiss_callback = function() finish("cancelled", nil, true) end,
        }
    end
    expire = function() finish("failed") end
    start = function()
        if quiet.fern_scan ~= notice then return end
        if quiet.suspended or quiet.disabling or quiet.restarting then finish("external"); return end
        -- Home or wake may already be connecting. Never tear down that
        -- connection just to browse. Cancel while waiting leaves it alone.
        if quiet.connection or quiet.cleanup then UIManager:scheduleIn(0.25, start); return end
        if Network.pending_connection then finish("cancelled"); return end
        powered = Network:isWifiOn()
        if options.prepare and not options.prepare(powered) then finish("changed"); return end
        -- The Fern list reports a confirmed join even after a missed first
        -- tap. Borrow power until then. The stock picker owns its own join.
        if not options.keep_choice and not (choose and powered) then
            if options.stock_picker then Network:setWifiTurnedOffByUser(false)
            else remember_on = true end
        end
        local ptr = C.mmap(nil, capacity, bit.bor(C.PROT_READ, C.PROT_WRITE),
            bit.bor(C.MAP_SHARED, C.MAP_ANONYMOUS), -1, 0)
        if ptr == ffi.cast("void *", -1) then finish("failed"); return end
        -- Off can stop a pending reap, in which case the closure is
        -- dropped without running. Keep a finalizer for just that case.
        data = ffi.gc(ffi.cast("uint32_t *", ptr), function(p) C.munmap(p, capacity) end)
        local function complete(_, success)
            if quiet.fern_scan ~= notice then return end
            if not success then finish("failed"); return end
            local ok, result = pcall(readResult, data, options.report_empty)
            if not ok then finish("failed"); return end
            local function deliver()
                if quiet.fern_scan ~= notice then return end
                if quiet.suspended or (options.current and not options.current()) then
                    finish("cancelled")
                elseif result.failure then
                    finish(result.failure)
                elseif options.accept and not options.accept(result) then
                    finish("changed")
                elseif result.joined and not options.stock_picker then
                    -- A list can arrive with an association. Keep the same
                    -- Cancel and waiters through confirmation in either case.
                    checking = true
                    quiet.manual_callbacks = job
                    job.expected_ssid = result.joined
                    checkTimeout = function() finish(options.work and "address" or "failed") end
                    -- Restore the previous profile before the manager's
                    -- 45 s timeout would shut the whole radio down.
                    UIManager:scheduleIn(44, checkTimeout)
                    Network:scheduleConnectivityCheck(function()
                        if quiet.fern_scan ~= notice or quiet.manual_callbacks ~= job then return end
                        if quiet.suspended or options.current and not options.current() then finish("cancelled")
                        elseif options.accept and not options.accept(result) then finish("changed")
                        else finish("complete", result) end
                    end)
                else
                    finish("complete", result)
                end
            end
            -- Let a tap queued during the last poll cancel before a list
            -- can cover the notice. The worker has already been reaped.
            if (result.list or options.work or options.first_tap) and quiet.afterInputPoll and UIManager.insertZMQ and not quiet.poll_probe then
                -- Requests made during this last input poll still belong to the scan.
                quiet.manual_callbacks = job
                quiet:afterInputPoll(quiet.generation, deliver)
            else
                deliver()
            end
        end
        if not quiet:start("connection", timeout, function()
            return worker(data, powered, choose, interactive, options)
        end, complete) then finish("failed"); return end
        job = quiet.connection
        if options.switching then
            -- Kobo:exit calls disableWifi until the last poll collects the
            -- worker. Reap it before reading the temporary profile and use
            -- the same rollback as after that poll. Off and sleep still
            -- take the native shutdown path.
            local native = Network.disableWifi
            originalDisable = rawget(Network, "disableWifi")
            disable = function(self, ...)
                if quiet.exiting and quiet.connection == job then
                    cancel(quiet)
                    return finish("external")
                end
                return native(self, ...)
            end
            Network.disableWifi = disable
        end
        job.failures, job.persist = {}, true
        if options.waiting then
            job.seen = options.waiting.seen or job.seen
            job.actions, job.online_keys = options.waiting.actions, options.waiting.online_keys
            for _, cb in ipairs(options.waiting.callbacks or {}) do table.insert(job.callbacks, cb) end
            for _, cb in ipairs(options.waiting.failures or {}) do table.insert(job.failures, cb) end
        end
        if options.address then
            progress = function()
                if quiet.fern_scan ~= notice then return end
                if data[2] == 1 then options.address() else UIManager:scheduleIn(0.25, progress) end
            end
            UIManager:scheduleIn(0.25, progress)
        end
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
    -- Start SSH supplies its cancel callback only during the call.
    -- Keep that pair together even when the scan has no visible UI.
    notice.fern_wait = function(success, failure)
        if not success or quiet.fern_scan ~= notice then return false end
        -- A search may still be queued behind worker cleanup.
        if not job and not options.waiting then
            options.waiting = { callbacks={}, failures={} }
        end
        local queue = job or options.waiting
        queue.seen = queue.seen or {}
        if queue.seen[success] then return true end
        queue.seen[success] = true
        local settled
        local function fail()
            if settled then return end
            settled = true
            UIManager:unschedule(fail)
            if failure then failure() end
        end
        table.insert(queue.failures, fail)
        table.insert(queue.callbacks, function()
            if settled then return end
            settled = true
            UIManager:unschedule(fail)
            success()
        end)
        if failure then UIManager:scheduleIn(45, fail) end
        return true
    end
    if options.silent and options.detached then
        notice.fern_reveal = options.reveal
    elseif options.silent then
        notice.fern_reveal = function()
            notice.fern_reveal, options.silent = nil, nil
            UIManager:show(notice)
        end
    else
        UIManager:show(notice)
    end
    UIManager:scheduleIn(options.cancel and 45 or timeout, expire)
    start()
    return notice
end
