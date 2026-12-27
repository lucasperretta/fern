-- Names are for display. A choice and a confirmation refer to exactly one
-- identity, looked up again when the reader acts, never to a row number.
local _ = require("gettext")
local T = require("ffi/util").template
local A = {}

function A.resolve(list, id, choose, apply, missing)
    local used = false
    local function select(key)
        if used then return end
        used = true
        local found
        for _, item in ipairs(list()) do
            if item.id == key then
                if found then found = nil; break end
                found = item
            end
        end
        if found then return apply(found) end
        if missing then missing() end
    end
    if id ~= nil then return select(id) end
    return choose(list(), select)
end

function A.forget(W, owner, name, confirm, cancel, device)
    return W.question{ parent = owner, kind = "status", icon = device and "bluetooth" or "wifi",
        title = T(_("Forget %1?"), name),
        consequence = device and _("Its pairing is deleted from this Kobo. Pair again to use this device.")
            or _("The saved password will be deleted from this Kobo."),
        primary = W.primary(_("Forget"), confirm), cancel = cancel }
end

local function same(a, b)
    return a and b and a.ssid == b.ssid and (not b.id or a.id == b.id)
        and (not b.bssid or b.bssid == "any" or a.bssid == b.bssid)
end

-- Only run in the existing quiet worker. Keep the previous association's
-- profile until the requested network has an address. The native helper
-- otherwise accepts any active association, and saves drafts in loud mode.
function A.join(network, target, prior, progress)
    local before = network:getCurrentNetwork(true)
    if (prior or before) and not same(before, prior) then return { failure = "changed" } end
    local client = require("lj-wpaclient/wpaclient").__index
    local enable, read = client.enableNetworkByID, client.readEvent
    local requested, wrong_key
    -- Native authentication also reports generic disconnects and timeouts
    -- as failures. Only the driver's verdict for this profile is specific.
    function client:readEvent(...)
        local event, err = read(self, ...)
        local msg = event and event.msg or ""
        if requested and target.password and target.password ~= ""
                and msg:match("^CTRL%-EVENT%-SSID%-TEMP%-DISABLED ")
                and tonumber(msg:match(" id=(%d+)")) == requested
                and (msg .. " "):find(" reason=WRONG_KEY ", 1, true) then
            wrong_key = true
        end
        return event, err
    end
    function client:enableNetworkByID(id)
        requested = tonumber(id)
        if not requested then return end
        progress[1] = requested + 1
        if target.bssid and target.bssid ~= "any" then
            if not target.bssid:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") or
                self:setNetwork(id, "bssid", target.bssid) ~= "OK" then return end
        end
        if prior then
            local reply = self:disableNetworkByID(prior.id)
            if not reply or not reply:match("^OK") then return end
        end
        return enable(self, id)
    end
    local entry = { ssid = target.ssid, password = target.password, psk = target.psk, flags = target.flags }
    local ok, success = pcall(network.authenticateNetwork, network, entry, true)
    client.enableNetworkByID, client.readEvent = enable, read
    if not ok or not success then
        return { failure = wrong_key and "password" or "failed" }
    end
    local connected = network:getCurrentNetwork(true)
    if not requested or not same(connected, target) or tonumber(connected.id) ~= requested then
        return { failure = "changed" }
    end
    progress[2] = 1
    if network:obtainIP() ~= 0 or not network:isConnected() then return { failure = "address" } end
    if not same(network:getCurrentNetwork(true), connected) then return { failure = "changed" } end
    return { joined = target.ssid, id = connected.id }
end

-- After a failed or canceled switch, remove only the temporary profile.
-- Its numeric id is shared with the parent before it is enabled. Nothing
-- about the password crosses the worker's shared memory.
function A.restore(network, prior, id)
    if not id then return true end
    local client = require("lj-wpaclient/wpaclient").new(network.wpa_supplicant.ctrl_interface)
    if not client then return false end
    client:removeNetwork(id)
    if prior then client:enableNetworkByID(prior.id) end
    client:close()
    if not prior then
        if not network:getCurrentNetwork(true) then network:releaseIP() end
        return true
    end
    for _i = 1, 24 do
        if same(network:getCurrentNetwork(true), prior) then
            return network:obtainIP() == 0 and same(network:getCurrentNetwork(true), prior)
        end
        require("ffi/util").usleep(250000)
    end
    return false
end

return A
