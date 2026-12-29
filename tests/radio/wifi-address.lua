-- run-host:
-- covers: patches/koreader-v2026.07.1-wifi-address-renewal.patch patches/koreader-v2026.07.1-quiet-wake.patch
-- covers: patches/koreader-v2026.07.1-wifi-fixes.patch patches/koreader-v2026.07.1-monza-manual-wifi.patch
-- covers: patches/FernWifiScan.lua
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- Fern takes over the connection Kobo Home made, and nobody renews its address any more: 5 s later it starts the
-- renewal, "./obtain-ip.sh --adopt", once and in a worker (what the script does: tests/radio/obtain-ip.py). Whatever
-- ends or replaces the address ends the timer and the worker before its own command; busy Wi-Fi only puts them off.
-- The network manager, the quiet Wi-Fi, the network listener and the Kobo's own obtainIP, releaseIP and exit are the
-- built ones; the radio, the workers and the commands are stand-ins.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local check, eq = T.check, T.eq
local ADOPT = "run ./obtain-ip.sh --adopt"
local JOINED, OTHER = "test", "other" -- the network of the stand-ins' radio, and another one

local name = "frontend/device/kobo/device.lua"
local file = assert(io.open(T.use("build")("koreader", { name }) .. "/" .. name))
local source = file:read("*a")
file:close()
local function part(pattern) return assert(source:match(pattern), "device.lua has no " .. pattern) end
local addresses = part("\n    function NetworkMgr:obtainIP%(.-\n    end\n") .. part("\n    function NetworkMgr:releaseIP%(.-\n    end\n")
local exit = part("\nfunction Kobo:exit%(.-\nend\n")

-- The only address of the interface is a link-local one: what the network manager's own check makes of it.
local function link_local(world)
    local ffi = require("ffi")
    local address, entry = ffi.new("struct sockaddr_in6"), ffi.new("struct ifaddrs[1]")
    local label = ffi.new("char[6]", "wlan0")
    world.put("/sys/class/net/wlan0/operstate", "up\n")
    local system = setmetatable({
        getifaddrs = function(list) list[0] = entry; return 0 end,
        freeifaddrs = function() end,
        getnameinfo = function(_, _, host) ffi.copy(host, "fe80::1"); return 0 end,
    }, { __index = ffi.C })
    entry[0].ifa_name, entry[0].ifa_addr = label, ffi.cast("struct sockaddr *", address)
    entry[0].ifa_addr.sa_family = ffi.C.AF_INET6
    function world.backend.isConnected(network)
        T.upvalue(network.ifHasAnAddress, "C", system)
        return world.radio.on and network:ifHasAnAddress() and address ~= nil and label ~= nil
    end
end

-- Fern opens. o.wifi: "off", "no address", else connected; o.link_local: only by such an address; o.unknown: nobody
-- says yet to which network; o.older: koboquietwifi.lua is the one before the renewal; o.takes: how long the script takes (3 s); o.status: what it returns.
local function open_fern(o)
    o = o or {}
    local W
    W = session{ settings = { wifi_was_on = true, auto_restore_wifi = o.restore, wifi_enable_action = "turn_on" }, before = function(world)
        world.radio.on, world.radio.connected = o.wifi ~= "off", not o.wifi
        if o.link_local then link_local(world) end
        if o.older then
            require("ui/network/koboquietwifi")
            world.QuietWifi.keepAddress, world.QuietWifi.dropAddress = nil, nil
            local cancel = world.QuietWifi.cancel -- the older one calls neither
            function world.QuietWifi:cancel()
                self.dropAddress = function() end
                cancel(self)
                self.dropAddress = nil
            end
        end
        if o.unknown then world.backend.getCurrentNetwork = function() end end
        local network = setmetatable({}, { __index = function(_, key) return rawget(world.backend, key) end,
            __newindex = function(_, key, value) world.backend[key] = value end })
        setfenv(assert(loadstring(addresses)), setmetatable({ NetworkMgr = network }, { __index = _G }))()
        function world.backend.turnOffWifi(self, done) -- as Kobo:initNetworkManager has it
            self:releaseIP()
            world.note("turn off")
            world.radio.on, world.radio.connected = false, false
            if done then done() end
            return 0
        end
        function world.command(line)
            if line:find("--adopt", 1, true) then
                check(coroutine.running(), "the script runs in a worker")
                world.radio.adopting = true
                world.sleep(o.takes or 3)
                world.radio.adopting = false
                return o.status or 0
            elseif line:find("-ip.sh", 1, true) and not coroutine.running() then
                check(not W.quiet.address and not W.quiet.address_task, line .. ": the renewal ended before it")
            end
            return 0
        end
    end }
    -- A status read at launch is independent of the delayed renewal.
    W.launch = W.quiet.status and 1 or 0
    return W, W.network, W.quiet
end
local function idle(W) return not W.quiet.address and not W.quiet.address_task end
local function events(W)
    local found = {}
    for _, row in ipairs(W.rows) do found[#found + 1] = row:match("^event (Network.*)") or row:match("^show .*") end
    return table.concat(found, ", ")
end

-- ── Which openings start it ──────────────────────────────────────────────
for _, case in ipairs({ { "connected" }, { "connected, no network named yet", unknown = true },
    { "only a link-local address", link_local = true } }) do
    local W, network, quiet = open_fern(case)
    eq((#W.workers - W.launch), 0, case[1] .. ": opening starts no renewal")
    W.pass(4.9)
    eq((#W.workers - W.launch), 0, case[1] .. ": nor do the first seconds")
    W.pass(0.2)
    eq(W.count(ADOPT), 1, case[1] .. ": after 5 s the renewal starts")
    eq(network.pending_connection, false, case[1] .. ": nothing waits for it")
    check(network:isConnected(), case[1] .. ": the connection is up meanwhile")
    W.pass(7200)
    eq(W.count(ADOPT), 1, case[1] .. ": once")
    check(idle(W) and (#W.workers - W.launch) == 1, case[1] .. ": nothing is left")
    eq(events(W), "NetworkConnected", case[1] .. ": nobody hears of it, and nothing shows")
    eq(network.lease_ssid, not case.unknown and "test" or nil, case[1] .. ": the network taken over")
    eq(quiet.generation, 0, case[1] .. ": nothing was canceled")
end
for _, wifi in ipairs({ "off", "no address" }) do
    local W = open_fern{ wifi = wifi }
    W.pass(120)
    eq(W.count(ADOPT), 0, "Wi-Fi " .. wifi .. ": nothing to renew")
end

-- ── It ends in every way ─────────────────────────────────────────────────
for _, case in ipairs({ { "it fails", status = 1 }, { "it never ends", takes = 1000 }, { "no process", no_fork = true } }) do
    local W, network, quiet = open_fern(case)
    W.no_fork = case.no_fork
    W.pass(4.9)
    local began, settings = W.k.clock, {}
    for key, value in pairs(W.k.settings) do settings[key] = value end
    W.pass(200)
    check(idle(W), case[1] .. ": nothing is left")
    eq(W.count(ADOPT), case.no_fork and 0 or 1, case[1] .. ": no second try")
    eq(events(W), "NetworkConnected", case[1] .. ": nothing shows")
    check(network:isConnected() and network.wifi_was_on and not network.pending_connection, case[1] .. ": the connection stays")
    for key, value in pairs(W.k.settings) do eq(value, settings[key], case[1] .. ": the choice " .. key) end
    check(not quiet:radioFault() and not quiet.restarting and not W.exists(quiet.restart_guard_path) and W.count("reboot") == 0,
        case[1] .. ": no radio fault, and the loop guard hears nothing")
    if case.takes then check((W.workers[1 + W.launch].stopped or 0) - began > 45 * 1000000, case[1] .. ": it has time enough first") end
end

-- ── What ends it: before second 5, and while the worker runs ─────────────
local item = { info = { ssid = OTHER } }
local ways = {
    { "sleep", function() require("ui/network/networklistener"):onSuspend() end, off = true },
    { "Off", function(network) network:disableWifi(nil, true) end, off = true },
    { "Exit", function()
        local Kobo = { toggleKeyRepeat = function() end }
        setfenv(assert(loadstring(exit)), setmetatable({ Kobo = Kobo, Generic = { exit = function() end } }, { __index = _G }))()
        Kobo:exit()
    end },
    { "Disconnect", function(network) network:disconnectNetwork(item.info); network:releaseIP() end },
    { "another network", function(network) network:obtainIP() end },
    { "an address of another network", function(network) network.lease_ssid = "other"; network:turnOnWifiAndWaitForConnection() end },
}
for _, way in ipairs(ways) do
    for _, at in ipairs({ 0.5, 4.9, 5.1, 7 }) do
        local W, network = open_fern()
        W.backend.disconnectNetwork = nil
        network.disconnectNetwork = function() return true end
        W.pass(at)
        local worker = W.workers[1 + W.launch]
        eq(worker ~= nil, at > 5, way[1] .. ": the worker runs")
        way[2](network)
        local label = ("%s after %.1f s"):format(way[1], at)
        check(idle(W), label .. ": it ends the renewal")
        if worker then check(worker.stopped and worker.collected, label .. ": and its worker") end
        W.pass(120)
        eq(W.count(ADOPT), at > 5 and 1 or 0, label .. ": and it does not start again")
        if way.off then check(not network:isWifiOn(), label .. ": Wi-Fi is off") end
    end
end

-- ── Busy Wi-Fi puts it off ───────────────────────────────────────────────
local function scan(W, busy_from)
    local answer
    function W.network.getNetworkList() W.sleep(30); return { { ssid = JOINED, signal_quality = 50 } } end
    local start = T.patch("FernWifiScan")
    W.pass(busy_from)
    start(true, true, function(reason) answer = reason end)
    local windows = W.k.ui.windows()
    check(W.quiet.connection, "the scan runs")
    check(not W.quiet.address and W.quiet.address_task, "the renewal waits for the scan")
    return windows[#windows], function() return answer end
end
for _, from in ipairs({ 3, 6 }) do -- before second 5, and while the worker runs
    local W = open_fern()
    local worker = W.workers[1 + W.launch]
    local notice, answer = scan(W, from)
    worker = W.workers[W.launch + (from > 5 and 1 or 2)]
    if from > 5 then check(worker.stopped, "a scan stops the worker") end
    W.pass(8)
    local before = W.count(ADOPT)
    eq(before, from > 5 and 1 or 0, "nothing starts beside a scan")
    notice.fern_cancel()
    eq(answer(), "cancelled", "the scan is canceled")
    W.pass(20)
    eq(W.count(ADOPT), before + 1, "after a canceled scan the renewal comes, once")
    W.pass(300)
    check(idle(W) and W.count(ADOPT) == before + 1, "and that is all")
end
do -- a connection by hand that is still under way
    local W, network = open_fern()
    network.pending_connection = true
    W.pass(31)
    eq(W.count(ADOPT), 0, "a connection under way: nothing starts beside it")
    network.pending_connection = false
    W.pass(6)
    eq(W.count(ADOPT), 1, "after it the renewal looks: the script sees whether there is one")
end
do -- a cleanup that is still running at the first look, with the connection still up
    local W, network, quiet = open_fern()
    W.pass(1)
    quiet:start("cleanup", 15, function() W.sleep(6) end, function() end)
    W.pass(5)
    check(quiet.cleanup and network:isConnected() and quiet.address_task, "a cleanup: the renewal waits for it")
    eq(W.count(ADOPT), 0, "and nothing starts beside it")
    W.pass(5)
    eq(W.count(ADOPT), 1, "after it the renewal starts")
end
do -- the connection is gone for a moment at second 5 and comes back by itself, with its address
    local W = open_fern()
    W.pass(4)
    W.radio.connected = false
    W.pass(3)
    check(W.count(ADOPT) == 0 and not idle(W), "no connection: the renewal waits for it")
    W.radio.connected = true
    W.pass(5)
    eq(W.count(ADOPT), 1, "the connection is back: the renewal starts")
    W.pass(300)
    check(idle(W) and W.count(ADOPT) == 1, "once")
end
do -- it stays away: Fern looks every 5 s for a minute, then once a minute
    local W, network = open_fern()
    W.radio.connected = false
    local looks, connected = 0, network.isConnected
    function network.isConnected(...) looks = looks + 1; return connected(...) end
    W.pass(61)
    check(looks >= 12 and looks <= 24, "the first minute: every 5 s")
    local before = looks
    W.pass(3600)
    check(looks - before >= 60 and looks - before <= 120, "after it: once a minute")
    check(W.count(ADOPT) == 0 and (#W.workers - W.launch) == 0 and events(W) == "NetworkConnected", "looking starts and shows nothing")
    W.radio.connected = true
    W.pass(61)
    eq(W.count(ADOPT), 1, "back after an hour: the renewal starts")
end
do -- Wi-Fi is off without a word to the quiet Wi-Fi
    local W = open_fern()
    W.radio.on, W.radio.connected = false, false
    W.pass(6)
    check(W.count(ADOPT) == 0 and idle(W), "Wi-Fi is off: it gives up")
    W.pass(3600)
    local lines = 0
    for _, row in ipairs(W.rows) do if row:find("^log .*renewal of the address") then lines = lines + 1 end end
    eq(lines, 1, "and says so once")
end
do -- sleep, with Wi-Fi off already and the timer still waiting
    local W, network = open_fern()
    W.pass(1)
    W.radio.on, W.radio.connected = false, false
    require("ui/network/networklistener"):onSuspend()
    check(not network:isWifiOn() and idle(W), "sleep with Wi-Fi off: the timer ends too")
    W.radio.on, W.radio.connected = true, true
    W.pass(120)
    eq(W.count(ADOPT), 0, "and nothing starts later")
end
do -- only sleep, Off and Exit drop it when workers are stopped
    local W, _, quiet = open_fern()
    W.pass(1)
    quiet:cancel()
    W.pass(10)
    eq(W.count(ADOPT), 1, "another stop of the workers leaves it")
end

-- ── Beside the older koboquietwifi.lua ───────────────────────────────────
do
    local W, network = open_fern{ older = true }
    W.pass(1)
    eq(events(W), "NetworkConnected", "Fern opens")
    network:obtainIP()
    network:disableWifi(nil, true)
    check(not network:isWifiOn(), "Off works")
    network:releaseIP()
    require("ui/network/networklistener"):onSuspend()
    W.pass(120)
    check(W.count("run ./release-ip.sh") > 0 and W.count(ADOPT) == 0, "sleep works, and nothing is renewed")
end

-- ── After a sleep ────────────────────────────────────────────────────────
do
    local W, network, quiet = open_fern{ restore = true }
    function W.enable() W.radio.on = true; return true end
    function network.getConfiguredNetworks() return W.radio.on and { { ssid = JOINED } } or nil end
    network.getCurrentNetwork = function() return W.radio.on and { ssid = JOINED } or nil end
    function W.command(line)
        if line == "./obtain-ip.sh" then W.radio.connected = true end
        return 0
    end
    W.pass(2)
    local listener = require("ui/network/networklistener")
    listener:onSuspend()
    W.wake_after(600)
    listener:onResume()
    W.pass(120)
    check(network:isConnected() and not quiet.connection, "the wake connects")
    eq(W.count("run ./obtain-ip.sh"), 1, "the wake asks for its own address")
    eq(W.count(ADOPT), 0, "and takes over nothing")
end
T.finish()
