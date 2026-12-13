-- run-host: {repo} {stock} {tmp}
-- Status-bar Wi-Fi popup Disconnect, then Connect from every entry point (bug hunt M7 and
-- its reviews).
--
-- Disconnect must tell wpa_supplicant to drop the network, as the stock network picker
-- does. getCurrentNetwork() returns the network's `id` but no `wpa_supplicant_id`, and
-- WpaSupplicant:disconnectNetwork does nothing without the latter; the popup used to pass
-- that table as is, so only the DHCP lease went and the Kobo stayed associated.
--
-- The fix sends REMOVE_NETWORK, which also drops the network from the running
-- wpa_supplicant. enable-wifi.sh keeps a running wpa_supplicant, so a network saved only in
-- its config file (Nickel's wpa_supplicant.conf, not in KOReader's list) was gone for every
-- Connect until Wi-Fi went off and on. Kobo's turnOnWifi, which every Connect reaches (the
-- popup, the menu toggle, the "Turn on Wi-Fi?" prompt, turnOnWifiAndWaitForConnection), and
-- a quiet connection now reread the config file (WpaSupplicant:reloadNetworks, RECONFIGURE)
-- when the radio was already on and nothing is associated or joining; not for a long
-- press, whose network list mustn't rejoin by itself.
--
-- Usage: luajit tests/status-popup-wifi-disconnect.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the shipped wpa_supplicant.lua, manager.lua, koboquietwifi.lua and Kobo's
-- device.lua (stock v2026.07.1 plus every core patch that touches them) into <tmp dir> and
-- loads wpa_supplicant.lua over the stock lj-wpaclient/wpaclient.lua, with a fake wpa_ctrl
-- control socket. The fake keeps a config file with one network, TEST_NET, which is in
-- range; wpa_supplicant joins it on its own whenever it is configured and nothing is
-- associated (as after RECONFIGURE, or a fresh start). Taken verbatim: the popup's Wi-Fi
-- functions from patches/KoboStatusPopups.lua; Kobo's turnOnWifi from the built device.lua
-- (enable-wifi.sh reduced to "power on and start wpa_supplicant if the radio was off");
-- the Wi-Fi menu toggle, promptWifi, promptWifiOn, beforeWifiAction, enableWifi,
-- toggleWifiOn, requestToTurnOnWifi, turnOnWifiAndWaitForConnection, _abortWifiConnection
-- and reconnectOrShowNetworkMenu from the built manager.lua; QuietWifi:connect from the
-- built koboquietwifi.lua. The scan (getNetworkList) is reduced to TEST_NET in range,
-- marked connected as stock does; KOReader's saved network list is empty; the
-- connectivity check is reduced to running its callback.
-- Expected:
--   1. Disconnect sends REMOVE_NETWORK 0 and the Kobo is no longer associated (control: the
--      stock picker's entry does the same).
--   2. Then the popup's Connect rejoins: RECONFIGURE, associated, DHCP, no failure, Wi-Fi on.
--   3. Control: Connect while associated without an address sends no RECONFIGURE.
--   4. Disconnect, then a quiet network action: QuietWifi:connect rejoins. Control: while
--      wpa_supplicant is still joining, it sends no RECONFIGURE and waits for that join.
--   5. Disconnect, then the menu's Wi-Fi toggle → Connect rejoins.
--   6. Disconnect, then a network action with "Action when Wi-Fi is off" = prompt →
--      Turn on rejoins and the action runs.
--   7. Disconnect, then turnOnWifiAndWaitForConnection rejoins and the action runs.
--   8. Controls: a long press on the menu toggle → Connect shows the network list and
--      doesn't reread; with the radio off, turning Wi-Fi on doesn't reread.
local TEST_NET = "home" -- a made-up network name for the stand-ins
local repo, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock tree"), assert(arg[3], "tmp dir")

-- Build the four modules from stock plus every core patch that touches them.
local koreader_dir = ".adds/koreader"
local network_dir = koreader_dir .. "/frontend/ui/network"
local kobo_dir = koreader_dir .. "/frontend/device/kobo"
local build_dir = tmp .. "/build"
local script = tmp .. "/build.sh"
local file = assert(io.open(script, "wb"))
file:write([==[
set -e
patch_files() { # patch file...
    awk -v want=" ${*:2} " '
        left > 0 || right > 0 {
            c = substr($0, 1, 1)
            if (c != "+" && c != "\\") left--
            if (c != "-" && c != "\\") right--
            if (keep) print
            next
        }
        /^--- / { from = $0; next }
        /^\+\+\+ / {
            name = $2; sub(/^b\//, "", name)
            keep = index(want, " " name " ") > 0
            if (keep) { print from; print }
            next
        }
        /^@@ / {
            split($2, a, ","); split($3, b, ",")
            left = (2 in a) ? a[2] : 1; right = (2 in b) ? b[2] : 1
            if (keep) print
        }' "$1"
}
rm -rf "$2"; mkdir -p "$2/$4" "$2/$5"
cp "$3/frontend/ui/network/wpa_supplicant.lua" "$3/frontend/ui/network/manager.lua" "$2/$4/"
cp "$3/frontend/device/kobo/device.lua" "$2/$5/"
# The Monza patch applies inside the KOReader directory.
patch_files "$1/patches/koreader-v2026.07.1-monza-manual-wifi.patch" "frontend/device/kobo/device.lua" |
    (cd "$2/$6" && patch -s -F0 -p1)
for patch in wifi-launch-trace quiet-wake wifi-radio-fault wifi-auto-restart radio-log-autosave wifi-fixes; do
    patch_files "$1/patches/koreader-v2026.07.1-$patch.patch" "$4/wpa_supplicant.lua" "$4/manager.lua" \
        "$4/koboquietwifi.lua" "$5/device.lua" | (cd "$2" && patch -s -F0 -p1)
done
]==])
file:close()
assert(os.execute(string.format("bash '%s' '%s' '%s' '%s' '%s' '%s' '%s'", script, repo, build_dir, stock,
    network_dir, kobo_dir, koreader_dir)) == 0, "could not build the network modules")
local function built(name)
    return assert(io.open(build_dir .. "/" .. name, "rb")):read("*a")
end

-- A fake wpa_supplicant: its config file holds TEST_NET, which is in range.
local commands = {}
local networks, associated, joining
local function reconfigure() -- rereads the config file and joins TEST_NET on its own
    networks = { ["0"] = { ssid = TEST_NET, bssid = "any" } }
    associated, joining = "0", nil
end
local function status()
    if joining then return "wpa_state=ASSOCIATING\n" end
    if not associated then return "wpa_state=DISCONNECTED\n" end
    return "bssid=aa:bb:cc:dd:ee:ff\nfreq=2412\nssid=" .. networks[associated].ssid .. "\nid=" .. associated
        .. "\nmode=station\nwpa_state=COMPLETED\n"
end
local wpa_ctrl = {
    open = function() return {} end,
    close = function() end,
    command = function(_, cmd)
        commands[#commands + 1] = cmd
        if cmd == "STATUS" then return status() end
        if cmd == "LIST_NETWORKS" then
            local out = "network id / ssid / bssid / flags\n"
            for id, nw in pairs(networks) do
                out = out .. string.format("%s\t%s\t%s\t%s\n", id, nw.ssid, nw.bssid, associated == id and "[CURRENT]" or "")
            end
            return out
        end
        return "OK\n"
    end,
    control_command = function(_, cmd)
        commands[#commands + 1] = cmd
        local id = cmd:match("^REMOVE_NETWORK (%S+)")
        if id then
            networks[id] = nil
            if associated == id then associated, joining = nil, nil end -- it disassociates from a removed network
        elseif cmd == "RECONFIGURE" then
            reconfigure() -- (it deauthenticates first when associated)
        end
        return "OK\n"
    end,
}
local loaded = package.loaded
loaded["lj-wpaclient/wpa_ctrl"] = wpa_ctrl
local WpaClient = assert(loadfile(stock .. "/common/lj-wpaclient/wpaclient.lua"))("lj-wpaclient/wpaclient")
loaded["lj-wpaclient/wpaclient"] = WpaClient
loaded["ffi/crypto"] = {}
loaded["ffi/sha2"] = { bin_to_hex = function() end }
loaded["ffi/util"] = { template = function(text) return text end }
loaded["ui/widget/infomessage"] = { new = function(_, data) return data end }
local shown = {} -- every widget shown, in order
local dialog -- the last ConfirmBox or MultiConfirmBox
local function dialogClass()
    return { new = function(_, data) dialog = data; return data end }
end
loaded["ui/widget/networksetting"] = { new = function(_, data) data.network_list_shown = true; return data end }
local broadcasts = {}
local UIManager = {
    show = function(_, widget) shown[#shown + 1] = widget end, close = function() end, forceRePaint = function() end,
    scheduleIn = function() end, unschedule = function() end,
    broadcastEvent = function(_, event) broadcasts[#broadcasts + 1] = event.name end,
}
loaded["ui/uimanager"] = UIManager
loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end }
loaded["util"] = { fixUtf8 = function(text) return text end }
loaded["gettext"] = function(text) return text end
local WpaSupplicant = assert(loadstring(built(network_dir .. "/wpa_supplicant.lua"), "=wpa_supplicant.lua"))()

-- NetworkMgr with the Kobo wpa_supplicant backend.
local released, leases, radio, address, enables = 0, 0, true, false, 0
local enable_action = "prompt"
local Network = {}
WpaSupplicant.init(Network, { ctrl_interface = "/var/run/wpa_supplicant/eth0" })
function Network:isWifiOn() return radio end
function Network:isConnected() return radio and address and associated ~= nil and not joining end
function Network:hasLeaseForCurrentNetwork() return true end
function Network:releaseIP() released = released + 1; address = false end
function Network:obtainIP()
    leases = leases + 1
    address = associated ~= nil and not joining
    return address and 0 or 1
end
function Network:turnOffWifi(complete_callback) -- disable-wifi.sh: wpa_supplicant and the radio go
    radio, address, associated, joining, networks = false, false, nil, nil, {}
    if complete_callback then complete_callback() end
end
-- The connectivity check, reduced: the connection attempt is over, run its callback.
function Network:scheduleConnectivityCheck(callback)
    self.pending_connection = false
    if callback then callback() end
end
function Network:unscheduleConnectivityCheck() end
function Network:getAllSavedNetworks() return { data = {}, readSetting = function() end } end
function Network:getNetworkList()
    local current = self:getCurrentNetwork()
    local connected = current and current.ssid == TEST_NET
    return { { ssid = TEST_NET, signal_quality = 80, connected = connected or nil,
        wpa_supplicant_id = connected and current.id or nil } }
end
-- enable-wifi.sh: powers the radio on and starts wpa_supplicant, which reads its config file,
-- only if it isn't running; a running one is kept.
local function koboEnableWifi(toggle)
    assert(toggle == true, "koboEnableWifi(false) is turnOffWifi")
    enables = enables + 1
    if not radio then
        radio = true
        reconfigure()
    end
    return 0
end
local settings = {}
local G_reader_settings = {
    readSetting = function(_, key) return key == "wifi_enable_action" and enable_action or settings[key] end,
    makeTrue = function(_, key) settings[key] = true end,
    makeFalse = function(_, key) settings[key] = false end,
    delSetting = function(_, key) settings[key] = nil end,
}

local function extract(source, from, label, finish)
    local start = assert(source:find(from), label .. " not found")
    finish = finish or "\nend\n"
    local stop = assert(source:find(finish, start + 1, true), label .. " has no end")
    return start, stop + #finish - 1
end
local function loadVerbatim(source, names, env, chunkname, finish)
    for _, name in ipairs(names) do
        local start, stop = extract(source, "\n%s*function " .. name:gsub("[%.:]", "%%%0") .. "%(", name, finish)
        setfenv(assert(loadstring(source:sub(start + 1, stop), "=" .. chunkname .. " " .. name)), env)()
    end
end

-- Kobo's turnOnWifi, verbatim from the built device.lua (Libra Colour: the Monza path).
loadVerbatim(built(kobo_dir .. "/device.lua"), { "NetworkMgr:turnOnWifi" }, setmetatable({
    NetworkMgr = Network, koboEnableWifi = koboEnableWifi, monza_manual = true,
}, { __index = _G }), "device.lua", "\n    end\n")

-- The Wi-Fi entry points and reconnectOrShowNetworkMenu, verbatim from the built manager.lua.
loadVerbatim(built(network_dir .. "/manager.lua"), {
    "NetworkMgr:_abortWifiConnection", "NetworkMgr:requestToTurnOnWifi", "NetworkMgr:setWifiTurnedOffByUser",
    "NetworkMgr:enableWifi", "NetworkMgr:toggleWifiOn", "NetworkMgr:promptWifiOn", "NetworkMgr:promptWifi",
    "NetworkMgr:turnOnWifiAndWaitForConnection", "NetworkMgr:setBeforeActionFlag", "NetworkMgr:beforeWifiAction",
    "NetworkMgr:queryNetworkState", "NetworkMgr:getWifiToggleMenuTable", "NetworkMgr:reconnectOrShowNetworkMenu",
}, setmetatable({
    NetworkMgr = Network, InfoMessage = loaded["ui/widget/infomessage"], UIManager = UIManager,
    ConfirmBox = dialogClass(), MultiConfirmBox = dialogClass(), G_reader_settings = G_reader_settings,
    Event = { new = function(_, name) return { name = name } end }, EBUSY = 16,
    logger = loaded["logger"], _ = loaded["gettext"], util = loaded["util"],
    Device = { hasWifiManager = function() return true end, isKindle = function() return false end,
        hasWifiRestore = function() return false end, hasSeamlessWifiToggle = function() return true end,
        hasWifiToggle = function() return true end },
    ffiutil = { usleep = function() end }, T = function(text) return text end, BD = { wrap = function(text) return text end },
}, { __index = _G }), "manager.lua")

-- The popup's Wi-Fi functions, verbatim from patches/KoboStatusPopups.lua.
local popups = assert(io.open(repo .. "/patches/KoboStatusPopups.lua", "rb")):read("*a")
local start = assert(popups:find("\nlocal function clearWifiAttempt%(%)"), "clearWifiAttempt not found")
local _, last = extract(popups, "\nlocal function wifiDisconnect%(%)", "wifiDisconnect")
local source = "local wifi_failure, wifi_attempt\nlocal function update() end\n" .. popups:sub(start + 1, last)
    .. "return wifiConnect, wifiDisconnect, function() return wifi_failure, wifi_attempt end\n"
local env = setmetatable({
    Network = Network, UIManager = UIManager,
    Event = { new = function(_, name) return { name = name } end }, _ = loaded["gettext"],
}, { __index = _G })
local wifiConnect, wifiDisconnect, state = setfenv(assert(loadstring(source, "=KoboStatusPopups.lua Wi-Fi")), env)()

-- QuietWifi:connect (and the helper it had before, if any), verbatim from the built koboquietwifi.lua.
-- Each 250 ms wait lets a join in progress complete.
local quiet = built(network_dir .. "/koboquietwifi.lua")
start = quiet:find("\nlocal function reloadNetworks%(")
    or assert(quiet:find("\nfunction QuietWifi:connect%("), "QuietWifi:connect not found")
_, last = extract(quiet, "\nfunction QuietWifi:connect%(", "QuietWifi:connect")
local QuietWifi = {}
setfenv(assert(loadstring(quiet:sub(start + 1, last), "=koboquietwifi.lua connect")), setmetatable({
    QuietWifi = QuietWifi, ffiutil = { usleep = function() joining = nil end },
    time = { monotonic = os.clock, s = function(seconds) return seconds end },
    JOIN_WAIT = tonumber(quiet:match("\nlocal JOIN_WAIT = (%d+)\n")) or 15,
}, { __index = _G }))()

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end
local function sent(prefix)
    for _, cmd in ipairs(commands) do if cmd:find("^" .. prefix) then return true end end
    return false
end
local function connectedTo()
    local current = Network:getCurrentNetwork(true)
    return current and current.ssid
end
local function reset() -- Wi-Fi on and connected to TEST_NET
    commands, shown, dialog, settings = {}, {}, nil, {}
    reconfigure()
    radio, address, leases = true, true, 0
    Network.pending_connection, Network.wifi_toggle_long_press = nil, nil
end
local function disconnect() -- the popup's Disconnect, then a clean command log
    reset()
    wifiDisconnect()
    commands, shown = {}, {}
    return connectedTo() == nil
end
local function connectedState()
    return string.format("radio=%s, address=%s, associated=%s, leases=%d, commands=%s", tostring(radio),
        tostring(address), tostring(connectedTo() ~= nil), leases, table.concat(commands, ","))
end

-- 1. Control: the stock picker's path removes the network.
reset()
do
    local entry = { ssid = TEST_NET, wpa_supplicant_id = Network:getCurrentNetwork().id }
    Network:disconnectNetwork(entry)
    check(sent("REMOVE_NETWORK 0"), "control: a getNetworkList entry (wpa_supplicant_id) sends REMOVE_NETWORK 0")
end

-- 1. The popup: Wi-Fi connected, the user taps "Disconnect".
reset()
local current = Network:getCurrentNetwork()
print(string.format("getCurrentNetwork(): id=%s wpa_supplicant_id=%s", tostring(current.id),
    tostring(current.wpa_supplicant_id)))
wifiDisconnect()
print(string.format("after Disconnect: failure=%s, releaseIP calls=%d, events=%s, commands=%s",
    tostring(state() and state().text), released, table.concat(broadcasts, ","), table.concat(commands, ",")))
check(sent("REMOVE_NETWORK"), "Disconnect tells wpa_supplicant to drop the network (REMOVE_NETWORK)")
check(connectedTo() == nil, "after Disconnect the Kobo is no longer associated")

-- 2. Then the popup's Connect, with TEST_NET saved only in wpa_supplicant's config file.
commands = {}
wifiConnect()
local failure, attempt = state()
print(string.format("after Connect: failure=%s, pending=%s, %s", tostring(failure and failure.text),
    tostring(attempt ~= nil), connectedState()))
check(sent("RECONFIGURE"), "Connect rereads wpa_supplicant's config (RECONFIGURE)")
check(connectedTo() == TEST_NET, "Connect rejoins the network saved only in wpa_supplicant's config")
check(radio and Network:isConnected() and not failure and not attempt,
    "Connect completes: Wi-Fi stays on with an address, no \"Couldn't connect\"")

-- 3. Control: associated without an address, Connect leaves the association alone.
reset()
address = false
wifiConnect()
failure, attempt = state()
check(not sent("RECONFIGURE"), "control: Connect while associated sends no RECONFIGURE")
check(connectedTo() == TEST_NET and leases == 1 and not failure and not attempt,
    "control: Connect while associated takes an address on that network")

-- 4. Disconnect, then a quiet network action (QuietWifi:connect with the radio on).
check(disconnect(), "quiet: Disconnect left the network")
local quiet_wifi = setmetatable({ manager = Network, enable_radio = function() error("the radio is already on") end },
    { __index = QuietWifi })
local ok = quiet_wifi:connect()
print(string.format("quiet connect: result=%s, commands=%s", tostring(ok), table.concat(commands, ",")))
check(sent("RECONFIGURE"), "quiet: the connection rereads wpa_supplicant's config (RECONFIGURE)")
check(ok and connectedTo() == TEST_NET, "quiet: the action's connection rejoins the network saved only in the config")
-- Control: wpa_supplicant is still joining (CURRENT, not yet COMPLETED): don't restart the join.
reset()
address, joining, commands = false, true, {}
ok = quiet_wifi:connect()
print(string.format("quiet connect while joining: result=%s, commands=%s", tostring(ok), table.concat(commands, ",")))
check(not sent("RECONFIGURE") and ok, "quiet control: no RECONFIGURE while wpa_supplicant is still joining; that join completes")

-- 5. Disconnect, then the menu's Wi-Fi toggle (on, not connected) → "Connect".
check(disconnect(), "menu: Disconnect left the network")
local updated = 0
local toggle = Network:getWifiToggleMenuTable()
toggle.callback({ updateItems = function() updated = updated + 1 end })
check(dialog and dialog.choice2_callback, "menu: the toggle asks how to proceed (Turn Wi-Fi off / Connect)")
if dialog and dialog.choice2_callback then dialog.choice2_callback() end
print("menu Connect: " .. connectedState())
check(sent("RECONFIGURE"), "menu: Connect rereads wpa_supplicant's config (RECONFIGURE)")
check(radio and Network:isConnected() and connectedTo() == TEST_NET and updated == 1,
    "menu: Connect rejoins, Wi-Fi stays on with an address, the menu updates")
check(not Network.pending_connection, "menu: no connection attempt left pending")

-- 6. Disconnect, then a network action with "Action when Wi-Fi is off" = prompt → "Turn on".
check(disconnect(), "prompt: Disconnect left the network")
enable_action = "prompt"
local ran = 0
Network:beforeWifiAction(function() ran = ran + 1 end)
check(dialog and dialog.ok_callback and dialog.ok_text == "Turn on", "prompt: asks \"Do you want to turn on Wi-Fi?\"")
if dialog and dialog.ok_callback then dialog.ok_callback() end
print("prompt Turn on: " .. connectedState())
check(sent("RECONFIGURE"), "prompt: Turn on rereads wpa_supplicant's config (RECONFIGURE)")
check(radio and Network:isConnected() and connectedTo() == TEST_NET and ran == 1,
    "prompt: Turn on rejoins, Wi-Fi stays on with an address, the action runs")

-- 7. Disconnect, then turnOnWifiAndWaitForConnection (turn_on without the quiet path).
check(disconnect(), "wait: Disconnect left the network")
ran = 0
local info = Network:turnOnWifiAndWaitForConnection(function() ran = ran + 1 end)
print("turnOnWifiAndWaitForConnection: " .. connectedState())
check(sent("RECONFIGURE"), "wait: turnOnWifiAndWaitForConnection rereads wpa_supplicant's config (RECONFIGURE)")
check(info and radio and Network:isConnected() and connectedTo() == TEST_NET and ran == 1,
    "wait: it rejoins, Wi-Fi stays on with an address, the action runs")

-- 8. Controls: a long press shows the network list without a reread; radio off needs none.
check(disconnect(), "long press: Disconnect left the network")
toggle.hold_callback({ updateItems = function() end })
if dialog and dialog.choice2_callback then dialog.choice2_callback() end
local list_shown = false
for _, widget in ipairs(shown) do list_shown = list_shown or widget.network_list_shown == true end
print("long-press Connect: " .. connectedState())
check(not sent("RECONFIGURE") and connectedTo() == nil and list_shown,
    "long press control: Connect shows the network list, no RECONFIGURE, no rejoin by itself")
reset()
Network:turnOffWifi()
commands, enables = {}, 0
toggle.callback({ updateItems = function() end })
print("Wi-Fi on from off: enables=" .. enables .. ", " .. connectedState())
check(enables == 1 and not sent("RECONFIGURE") and Network:isConnected() and connectedTo() == TEST_NET,
    "radio off control: turning Wi-Fi on starts wpa_supplicant with its config, no RECONFIGURE")
os.exit(failures == 0 and 0 or 1)
