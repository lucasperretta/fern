-- run-host:
-- covers: patches/koreader-v2026.07.1-monza-manual-wifi.patch patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-fixes.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- Wi-Fi when Fern opens: Kobo:initNetworkManager of the built device file. Only the Libra Colour's MediaTek radio gets
-- the checked power-on and the quiet Wi-Fi; a radio that Kobo Home left on without an address is powered off; and the
-- rows both sides write in the launch trace. No command runs, and every path is a file of tests/support/wifi-world.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local check, eq = T.check, T.eq
local TRACE = "/mnt/onboard/.adds/kobo-launch/wifi-launch.trace"
local CHECKED, STOCK = "run ./enable-wifi.sh --monza-manual", "run ./enable-wifi.sh"
local OFF = { "run ./release-ip.sh", "run ./disable-wifi.sh" }

local name = "frontend/device/kobo/device.lua"
local file = assert(io.open(T.use("build")("koreader", { name }) .. "/" .. name))
local source = file:read("*a")
file:close()
local code = assert(source:match("\nlocal function koboEnableWifi%(.-\nend\n"))
    .. assert(source:match("\nfunction Kobo:initNetworkManager%(.-\nend\n"))

-- One opening. o.model, o.module: the Kobo; o.wifi: "off", "no address" or "connected"; o.trace, o.uptime.
local function open_fern(o)
    local env = { WIFI_MODULE = o.module or "wlan_drv_gen4m", INTERFACE = "wlan0", KOBO_APPS_WIFI_TRACE = o.trace and "1" or nil }
    local W = session{ settings = {}, getenv = env }
    W.radio.on, W.radio.connected = o.wifi ~= "off" and o.wifi ~= nil, o.wifi == "connected"
    if o.uptime then W.put("/proc/uptime", o.uptime) end
    W.status = 0
    function W.command(line) return line:find("enable-wifi.sh", 1, true) and W.status or line:find("disable", 1, true) and 2 or 0 end
    local network = {
        setWirelessBackend = function() end,
        sysfsWifiOn = function() return W.radio.on end,
        ifHasAnAddress = function() return W.radio.connected == true end,
        reloadNetworks = function() W.note("reload networks") end,
        reconnectOrShowNetworkMenu = function(_, _, interactive) return interactive and "menu" or "reconnect" end,
    }
    local Kobo = { model = o.model or "Kobo_monza" }
    setfenv(assert(loadstring(code)), setmetatable({ Kobo = Kobo, logger = require("logger") }, { __index = _G }))()
    for i = #W.rows, 1, -1 do W.rows[i] = nil end
    W.remove(TRACE) -- the row of the session's own network manager
    Kobo:initNetworkManager(network)
    return network, W
end
local function runs(W)
    local found = {}
    for _, row in ipairs(W.rows) do if row:find("^run ") or row == "reload networks" then found[#found + 1] = row end end
    for i = #W.rows, 1, -1 do W.rows[i] = nil end
    return table.concat(found, ", ")
end

-- ── Which Kobo gets what ────────────────────────────────────────────────────────────────────────────────────
do
    local network, W = open_fern{}
    eq(runs(W), "", "Libra Colour: opening with Wi-Fi off runs nothing")
    check(network.quietWifi, "Libra Colour: it has the quiet Wi-Fi")
    eq(network.quietWifi.enable_radio(), true, "Libra Colour: a background connection powers the radio on")
    eq(runs(W), CHECKED, "Libra Colour: and checks it")
    eq(network:turnOnWifi(nil, true), "menu", "Libra Colour: turning Wi-Fi on goes on to the network list")
    eq(runs(W), CHECKED, "Libra Colour: after a checked power-on")
    W.status, network.wifi_toggle_long_press = 3, true
    eq(network.quietWifi.enable_radio(), false, "Libra Colour: a background connection hears of a failed power-on")
    runs(W)
    eq(network:turnOnWifi(nil, true), false, "Libra Colour: a failed power-on ends there")
    eq(network.wifi_toggle_long_press, nil, "Libra Colour: and forgets the long press")
    -- With the radio on already, a tap reads the saved networks again; a long press, for the list, does not.
    W.status, W.radio.on = 0, true
    runs(W)
    network:turnOnWifi()
    eq(runs(W), CHECKED .. ", reload networks", "Libra Colour: on again reads the networks again")
    network.wifi_toggle_long_press = true
    network:turnOnWifi()
    eq(runs(W), CHECKED, "Libra Colour: a long press does not")
    local done = 0
    eq(network:turnOffWifi(function() done = done + 1 end), 2, "Off returns what the power-off said")
    eq(done, 1, "Off calls back once")
    eq(runs(W), table.concat(OFF, ", "), "Off gives the address back, then powers off")
end
for _, other in ipairs({ { "another Kobo", model = "Kobo_io" }, { "another radio", module = "moal" } }) do
    local network, W = open_fern(other)
    eq(network.quietWifi, nil, other[1] .. ": no quiet Wi-Fi")
    W.status = 1
    eq(network:turnOnWifi(), "reconnect", other[1] .. ": turning Wi-Fi on goes on as in stock KOReader")
    eq(runs(W), STOCK, other[1] .. ": with the stock power-on")
end

-- ── What Kobo Home left, and the trace ──────────────────────────────────────────────────────────────────────
for _, case in ipairs({ { "off" }, { "no address", cleanup = true }, { "connected" } }) do
    local _, W = open_fern{ wifi = case[1], trace = true, uptime = "9.50 1.25\n" }
    eq(runs(W), case.cleanup and table.concat(OFF, ", ") or "", "Wi-Fi " .. case[1] .. " at the opening")
    eq(W.read(TRACE), ("9.50 reader_before_cleanup iface=%s usable_address=%s cleanup=%s\n"):format(case[1] ~= "off",
        case[1] == "connected", case.cleanup == true), "Wi-Fi " .. case[1] .. ": its row")
    _, W = open_fern{ wifi = case[1], uptime = "9.50 1.25\n" }
    eq(W.read(TRACE), nil, "Wi-Fi " .. case[1] .. ": no row without the trace")
end
for _, uptime in ipairs({ "", false }) do
    local _, W = open_fern{ trace = true, uptime = uptime or nil }
    eq(W.read(TRACE), "unknown reader_before_cleanup iface=false usable_address=false cleanup=false\n",
        uptime and "an empty clock file" or "no clock file")
end

-- The network manager's own row, on the same clock.
for _, case in ipairs({
    { "9.50 1.25\n", "9.50", "wifi_was_on=unset auto_restore_wifi=unset", {} },
    { "9.50 1.25\n", "9.50", "wifi_was_on=false auto_restore_wifi=true", { wifi_was_on = false, auto_restore_wifi = true } },
    { "", "unknown", "wifi_was_on=unset auto_restore_wifi=unset", {} },
    { nil, "unknown", "wifi_was_on=unset auto_restore_wifi=unset", {} },
}) do
    local W = session{ settings = case[4], getenv = { KOBO_APPS_WIFI_TRACE = "1" }, before = function(world)
        if case[1] then world.put("/proc/uptime", case[1]) end
    end }
    eq(W.read(TRACE), ("%s reader_startup iface=false usable_address=false %s\n"):format(case[2], case[3]), "the row at startup")
end
eq(session{ settings = {} }.read(TRACE), nil, "no row at startup without the trace")
T.finish()
