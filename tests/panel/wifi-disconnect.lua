-- run-host:
-- covers: patches/KoboStatusPopups.lua patches/koreader-v2026.07.1-daytime-narration.patch
-- covers: patches/koreader-v2026.07.1-fern-brand.patch patches/koreader-v2026.07.1-home-rotation.patch
-- covers: patches/koreader-v2026.07.1-monza-bt-handoff.patch
-- covers: patches/koreader-v2026.07.1-monza-entry.patch patches/koreader-v2026.07.1-monza-exit.patch
-- covers: patches/koreader-v2026.07.1-monza-manual-wifi.patch
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch
-- covers: patches/koreader-v2026.07.1-radio-log-autosave.patch
-- covers: patches/koreader-v2026.07.1-wifi-address-renewal.patch
-- covers: patches/koreader-v2026.07.1-wifi-auto-restart.patch
-- covers: patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- covers: patches/koreader-v2026.07.1-wifi-radio-fault.patch
-- covers: patches/koreader-v2026.07.1-reading-timer.patch
-- covers: patches/koreader-v2026.07.1-radio-recovery.patch
-- covers: patches/koreader-v2026.07.1-extend-highlight.patch
-- tier: everyday
-- Disconnect in the status bar's Wi-Fi popup, then every way to connect again.
-- Disconnect tells wpa_supplicant to drop the network, which also drops it from the running wpa_supplicant. A
-- network saved only in its config file (Kobo's own, not in KOReader's list) comes back once that file is read
-- again (RECONFIGURE). So Kobo's turnOnWifi, which every Connect reaches, and a quiet connection read it when the
-- radio was on already and nothing is associated or joining; not for a long press, whose list must not rejoin by
-- itself.
--
-- Fern's Wi-Fi modules are built as they ship. wpa_supplicant.lua runs whole over stock's client, with a stand-in
-- for its control socket: a config file with one network that is in range, joined by itself whenever it is
-- configured and nothing is associated. The popup's Wi-Fi functions, Kobo's turnOnWifi, the manager's entry
-- points and QuietWifi:connect are taken from their files word for word. The scan, the connectivity check and
-- enable-wifi.sh are reduced to what they answer.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local settings, UI, loaded = k.settings, k.ui.manager, package.loaded
local network_dir, kobo_dir = "frontend/ui/network", "frontend/device/kobo"
local build_dir = T.use("build")("koreader", { network_dir .. "/wpa_supplicant.lua", network_dir .. "/manager.lua",
    network_dir .. "/koboquietwifi.lua", kobo_dir .. "/device.lua" })
local TEST_NET = "home" -- a made-up network name for the stand-ins
local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end
local function built(name) return read(build_dir .. "/" .. name) end

-- ── A wpa_supplicant whose config file holds TEST_NET ───────────────────
local commands = {}
local networks, associated, joining
local function reconfigure() -- rereads the config file and joins TEST_NET by itself
    networks = { ["0"] = { ssid = TEST_NET, bssid = "any" } }
    associated, joining = "0", nil
end
local function status()
    if joining then return "wpa_state=ASSOCIATING\n" end
    if not associated then return "wpa_state=DISCONNECTED\n" end
    return "bssid=aa:bb:cc:dd:ee:ff\nfreq=2412\nssid=" .. networks[associated].ssid .. "\nid=" .. associated
        .. "\nmode=station\nwpa_state=COMPLETED\n"
end
T.module("lj-wpaclient/wpa_ctrl", {
    open = function() return {} end,
    close = function() end,
    command = function(_, cmd)
        commands[#commands + 1] = cmd
        if cmd == "STATUS" then return status() end
        if cmd == "LIST_NETWORKS" then
            local out = "network id / ssid / bssid / flags\n"
            for id, network in pairs(networks) do
                out = out .. ("%s\t%s\t%s\t%s\n"):format(id, network.ssid, network.bssid, associated == id and "[CURRENT]" or "")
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
            if associated == id then associated, joining = nil, nil end -- it leaves a network that is removed
        elseif cmd == "RECONFIGURE" then
            reconfigure()
        end
        return "OK\n"
    end,
})
T.module("lj-wpaclient/wpaclient", assert(loadfile(T.stock() .. "/common/lj-wpaclient/wpaclient.lua"))("lj-wpaclient/wpaclient"))
T.module("ffi/crypto", {})
T.module("ffi/sha2", { bin_to_hex = function() end })

-- ── The windows ─────────────────────────────────────────────────────────
local dialog -- the last choice asked
local function dialogClass() return { new = function(_, options) dialog = options; return options end } end
local Message = { new = function(_, options) return options end }
T.module("ui/widget/infomessage", Message)
T.module("ui/widget/networksetting", { new = function(_, options) options.network_list_shown = true; return options end })
local Event = { new = function(_, name) return { name = name, handler = "on" .. name, args = { n = 0 } } end }

-- ── KOReader's network manager over that wpa_supplicant ─────────────────
local leases, releases, radio, address, enables = 0, 0, true, false, 0
local forgotten = {} -- networks deleted from KOReader's saved ones
local Network = {}
local WpaSupplicant = assert(loadstring(built(network_dir .. "/wpa_supplicant.lua"), "=wpa_supplicant.lua"))()
WpaSupplicant.init(Network, { ctrl_interface = "/var/run/wpa_supplicant/eth0" })
function Network:isWifiOn() return radio end
function Network:isConnected() return radio and address and associated ~= nil and not joining end
function Network:hasLeaseForCurrentNetwork() return true end
function Network:releaseIP() releases, address = releases + 1, false end
function Network:deleteNetwork(network) forgotten[#forgotten + 1] = network.ssid end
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
-- enable-wifi.sh: powers the radio on and starts wpa_supplicant, which reads its config file, only if it is not
-- running; a running one is kept.
local function koboEnableWifi(toggle)
    assert(toggle == true, "koboEnableWifi(false) is turnOffWifi")
    enables = enables + 1
    if not radio then
        radio = true
        reconfigure()
    end
    return 0
end

-- From the start of what the pattern finds to the end of that function.
local function extract(source, from, label, finish)
    local start = assert(source:find(from), label .. " is in its file")
    finish = finish or "\nend\n"
    local stop = assert(source:find(finish, start + 1, true), label .. " has an end")
    return start, stop + #finish - 1
end
local function run(source, name, env) return setfenv(assert(loadstring(source, "=" .. name)), setmetatable(env, { __index = _G }))() end
local function loadVerbatim(source, names, env, file, finish)
    for _, name in ipairs(names) do
        local start, stop = extract(source, "\n%s*function " .. name:gsub("[%.:]", "%%%0") .. "%(", name, finish)
        run(source:sub(start + 1, stop), file .. " " .. name, env)
    end
end
loadVerbatim(built(kobo_dir .. "/device.lua"), { "NetworkMgr:turnOnWifi" },
    { NetworkMgr = Network, koboEnableWifi = koboEnableWifi, monza_manual = true }, "device.lua", "\n    end\n")
local function yes() return true end
local function no() return false end
loadVerbatim(built(network_dir .. "/manager.lua"), {
    "NetworkMgr:_abortWifiConnection", "NetworkMgr:requestToTurnOnWifi", "NetworkMgr:setWifiTurnedOffByUser",
    "NetworkMgr:enableWifi", "NetworkMgr:toggleWifiOn", "NetworkMgr:promptWifiOn", "NetworkMgr:promptWifi",
    "NetworkMgr:turnOnWifiAndWaitForConnection", "NetworkMgr:setBeforeActionFlag", "NetworkMgr:beforeWifiAction",
    "NetworkMgr:queryNetworkState", "NetworkMgr:getWifiToggleMenuTable", "NetworkMgr:reconnectOrShowNetworkMenu",
}, {
    NetworkMgr = Network, InfoMessage = Message, UIManager = UI, ConfirmBox = dialogClass(), MultiConfirmBox = dialogClass(),
    Event = Event, EBUSY = 16, logger = loaded.logger, _ = require("gettext"), util = require("util"),
    Device = { hasWifiManager = yes, isKindle = no, hasWifiRestore = no, hasSeamlessWifiToggle = yes, hasWifiToggle = yes },
    ffiutil = { usleep = function() end }, T = function(text) return text end, BD = { wrap = function(text) return text end },
}, "manager.lua")

-- The popup's Wi-Fi functions.
local popups = read(T.repo .. "/patches/KoboStatusPopups.lua")
local start = extract(popups, "\nlocal function clearWifiAttempt%(%)", "clearWifiAttempt")
local _, last = extract(popups, "\nlocal function wifiDisconnect%(%)", "wifiDisconnect")
local wifiConnect, wifiDisconnect, state = run("local wifi_failure, wifi_attempt\nlocal function update() end\n"
    .. popups:sub(start + 1, last)
    .. "return wifiConnect, wifiDisconnect, function() return wifi_failure, wifi_attempt end\n",
    "KoboStatusPopups.lua Wi-Fi", { Network = Network, UIManager = UI, Event = Event, _ = require("gettext") })

-- QuietWifi:connect, on the test's clock. Each 250 ms wait lets a join in progress complete, unless it is stuck.
local stuck = false
local quiet = built(network_dir .. "/koboquietwifi.lua")
start = quiet:find("\nlocal function reloadNetworks%(") or extract(quiet, "\nfunction QuietWifi:connect%(", "QuietWifi:connect")
_, last = extract(quiet, "\nfunction QuietWifi:connect%(", "QuietWifi:connect")
local QuietWifi = {}
run(quiet:sub(start + 1, last), "koboquietwifi.lua connect", {
    QuietWifi = QuietWifi, time = require("ui/time"),
    ffiutil = { usleep = function(us)
        k.clock = k.clock + us
        joining = stuck and joining or nil
    end },
    JOIN_WAIT = tonumber(quiet:match("\nlocal JOIN_WAIT = (%d+)\n")) or 15,
})

-- ── What the tests ask ──────────────────────────────────────────────────
local function sent(prefix)
    for _, cmd in ipairs(commands) do if cmd:find("^" .. prefix) then return true end end
    return false
end
local function connectedTo()
    local current = Network:getCurrentNetwork(true)
    return current and current.ssid
end
local function rejoined() return radio and Network:isConnected() and connectedTo() == TEST_NET end
-- Everything a failed check needs to be understood.
local function now()
    return (" (radio %s, address %s, network %s, %d leases, sent %s)"):format(tostring(radio), tostring(address),
        tostring(connectedTo()), leases, table.concat(commands, ", "))
end
local function reset() -- Wi-Fi on and connected to TEST_NET
    commands, dialog = {}, nil
    for key in pairs(settings) do settings[key] = nil end
    settings.wifi_enable_action = "prompt"
    k.ui.reset()
    reconfigure()
    radio, address, leases, releases = true, true, 0, 0
    Network.lease_ssid, forgotten = TEST_NET, {}
    Network.pending_connection, Network.wifi_toggle_long_press = nil, nil
end
local function disconnect(where) -- the popup's Disconnect, then a clean list of commands
    reset()
    wifiDisconnect()
    commands = {}
    k.ui.reset()
    check(connectedTo() == nil, where .. ": Disconnect left the network")
end

-- ── Disconnect ──────────────────────────────────────────────────────────
reset()
Network:disconnectNetwork({ ssid = TEST_NET, wpa_supplicant_id = Network:getCurrentNetwork().id })
check(sent("REMOVE_NETWORK 0"), "stock's own network list drops a network with REMOVE_NETWORK 0")
reset()
wifiDisconnect()
check(sent("REMOVE_NETWORK"), "Disconnect tells wpa_supplicant to drop the network (REMOVE_NETWORK)")
eq(connectedTo(), nil, "after Disconnect the Kobo is no longer associated")
check(releases == 1 and not address and Network.lease_ssid == nil, "Disconnect gives the address back, once")
-- Only the running wpa_supplicant drops it: the saved network stays, in KOReader's list and in the config file.
check(#forgotten == 0 and not sent("SAVE_CONFIG"), "Disconnect does not forget the saved network" .. now())

-- ── The popup's Connect ─────────────────────────────────────────────────
commands = {}
wifiConnect()
local failure, attempt = state()
check(sent("RECONFIGURE"), "Connect rereads wpa_supplicant's config (RECONFIGURE)")
eq(connectedTo(), TEST_NET, "Connect rejoins the network saved only in wpa_supplicant's config")
check(rejoined() and not failure and not attempt, "Connect completes: Wi-Fi stays on with an address, no failure" .. now())
-- Associated without an address, Connect leaves the association alone.
reset()
address = false
wifiConnect()
failure, attempt = state()
check(not sent("RECONFIGURE"), "Connect while associated sends no RECONFIGURE")
check(connectedTo() == TEST_NET and leases == 1 and not failure and not attempt,
    "Connect while associated takes an address on that network" .. now())

-- ── A quiet network action ──────────────────────────────────────────────
disconnect("quiet")
local quiet_wifi = setmetatable({ manager = Network, enable_radio = function() error("the radio is already on") end },
    { __index = QuietWifi })
local ok = quiet_wifi:connect()
check(sent("RECONFIGURE"), "quiet: the connection rereads wpa_supplicant's config (RECONFIGURE)")
check(ok and connectedTo() == TEST_NET, "quiet: the action's connection rejoins the network saved only in the config" .. now())
reset()
address, joining, commands = false, true, {}
ok = quiet_wifi:connect()
check(not sent("RECONFIGURE") and ok, "quiet: no RECONFIGURE while wpa_supplicant is still joining; that join completes" .. now())
reset()
address, joining, stuck, commands = false, true, true, {}
local started = k.clock
quiet_wifi:connect()
eq((k.clock - started) / 1e6, 15, "quiet: a join that never completes is given 15 s")
stuck = false

-- ── The menu's Wi-Fi toggle ─────────────────────────────────────────────
disconnect("menu")
local updated = 0
local toggle = Network:getWifiToggleMenuTable()
toggle.callback({ updateItems = function() updated = updated + 1 end })
check(dialog and dialog.choice2_callback, "menu: the toggle asks how to proceed (Turn Wi-Fi off / Connect)")
dialog.choice2_callback()
check(sent("RECONFIGURE"), "menu: Connect rereads wpa_supplicant's config (RECONFIGURE)")
check(rejoined() and updated == 1, "menu: Connect rejoins, Wi-Fi stays on with an address, the menu updates" .. now())
check(not Network.pending_connection, "menu: no connection attempt left pending")

-- ── An action that asks to turn Wi-Fi on, and one that waits for it ─────
disconnect("prompt")
local ran = 0
Network:beforeWifiAction(function() ran = ran + 1 end)
check(dialog and dialog.ok_callback and dialog.ok_text == "Turn on", "prompt: asks \"Do you want to turn on Wi-Fi?\"")
dialog.ok_callback()
check(sent("RECONFIGURE"), "prompt: Turn on rereads wpa_supplicant's config (RECONFIGURE)")
check(rejoined() and ran == 1, "prompt: Turn on rejoins, Wi-Fi stays on with an address, the action runs" .. now())

disconnect("wait")
ran = 0
local info = Network:turnOnWifiAndWaitForConnection(function() ran = ran + 1 end)
check(sent("RECONFIGURE"), "wait: turnOnWifiAndWaitForConnection rereads wpa_supplicant's config (RECONFIGURE)")
check(info and rejoined() and ran == 1, "wait: it rejoins, Wi-Fi stays on with an address, the action runs" .. now())

-- ── What does not read the config again ─────────────────────────────────
disconnect("long press")
toggle.hold_callback({ updateItems = function() end })
dialog.choice2_callback()
local list_shown = false
for _, window in ipairs(k.ui.windows()) do list_shown = list_shown or window.network_list_shown == true end
check(not sent("RECONFIGURE") and connectedTo() == nil and list_shown,
    "long press: Connect shows the network list, no RECONFIGURE, no rejoin by itself" .. now())
reset()
Network:turnOffWifi()
commands, enables = {}, 0
toggle.callback({ updateItems = function() end })
check(enables == 1 and not sent("RECONFIGURE") and rejoined(),
    "radio off: turning Wi-Fi on starts wpa_supplicant with its config, no RECONFIGURE" .. now())
T.finish()
