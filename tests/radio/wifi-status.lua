-- run-host:
-- covers: patches/KoboStatusPopups.lua patches/FernWifiPopup.lua patches/koreader-v2026.07.1-radio-recovery.patch
-- scans: patches/koreader-v2026.07.1-*.patch patches/*.lua
-- limit: 90
-- A full send queue and a missing response have the same total deadline.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local CURRENT_NETWORK = "status-fixture-current"
local OLD_NETWORK = "status-fixture-old"
local LATE_NETWORK = "status-fixture-late"
for _, scene in ipairs({
    { "blocked send", 100, 0 }, { "lost replies", 0, 20 }, { "late reply", 6, 4.001 },
    { "reply just inside", 6, 3.999, good=true }, { "immediate reply", 0, 0, good=true },
    { "sleep during read", 0, 3, sleep=true },
}) do
    local W = session{}
    W.radio.on, W.radio.connected = true, true
    local load = dofile
    function dofile(path)
        if path:match("KoboPopup%.lua$") then return {} end
        return load(path)
    end
    local popup = load(T.repo.."/patches/KoboStatusPopups.lua")
    dofile=load
    local before = W.k.clock
    local reads = 0
    function W.network:getCurrentNetwork()
        reads=reads+1
        W.sleep(scene[2])
        W.sleep(scene[3])
        return {ssid=CURRENT_NETWORK, id="7"}
    end
    local input
    W.manager:scheduleIn(0.1, function() input=W.k.clock end)
    local state = popup.status()
    popup.wifiRowValue()
    T.eq(W.k.clock, before, scene[1].." returns without waiting")
    T.check(state.wifi ~= "off",scene[1].." unknown is not Off")
    W.pass(0.2)
    T.eq(input, before+100000,scene[1].." input is responsive")
    if scene.sleep then W.quiet.suspended=true; W.quiet:cancel() end
    W.pass(10.1)
    T.eq(reads,1,scene[1].." one shared read")
    local worker=W.workers[1]
    T.check(worker and worker.collected,scene[1].." worker reaped")
    if scene.good then
        T.check(popup.wifiRowValue():find(CURRENT_NETWORK,1,true),scene[1].." answer available")
    else
        T.check(worker and worker.stopped and worker.stopped <= before+10000000,scene[1].." bounded send and receive")
        T.check(not popup.wifiRowValue():find(CURRENT_NETWORK,1,true),scene[1].." no late answer")
    end
end
-- A successful Disconnect invalidates both the displayed name and any read already in flight.
for _, busy in ipairs{false, true} do
    local w = session{}
    w.radio.on, w.radio.connected = true, true
    function w.network:getCurrentNetwork()
        if w.radio.connected then return {ssid=CURRENT_NETWORK, id="7"} end
    end
    function w.network:disconnectNetwork() w.radio.connected=false; return true end
    function w.network:releaseIP() w.quiet:dropAddress() end
    T.use("widgets")
    local popup = T.patch("KoboStatusPopups")
    local status = T.upvalue(popup.wifiRowValue, "statusNetwork")
    local disconnect = T.upvalue(T.upvalue(popup.openWifi, "wifiBody"), "wifiDisconnect")
    function w.network:getAllSavedNetworks() return {data={}, readSetting=function() end} end
    local model = T.patch("FernWifiPopup").new{network=status, failure=function() end}
    model:view()
    w.pass(1)
    T.eq(w.quiet.status_answer.ssid, CURRENT_NETWORK, "the popup has a network")
    if busy then status(); w.pass(0.05) end
    disconnect()
    local view = model:view()
    T.check(not view.active and not view.problem, "Disconnect clears the network without a router warning")
    w.pass(11)
    view = model:view()
    T.check(not view.active and not view.problem, "the older read cannot bring the disconnected network back")
end
-- An old address can survive the association. A confirmed negative
-- answer must supersede it even during the next refresh.
local W = session{}
W.radio.on, W.radio.connected, W.network.lease_ssid = true, true, OLD_NETWORK
function W.network:getCurrentNetwork() return nil end
local load = dofile
function dofile(path) if path:match("KoboPopup%.lua$") then return {} end; return load(path) end
local popup = load(T.repo.."/patches/KoboStatusPopups.lua")
dofile = load
popup.status()
W.pass(0.5)
T.eq(popup.status().wifi, "idle", "a lost association supersedes an old address")
T.check(not popup.wifiRowValue():find(OLD_NETWORK, 1, true), "the panel drops the old name")
T.check(W.count("event FernWifiStatusChanged") > 0, "a correction reaches the status bar without a popup")
for _, mode in ipairs({"Off","sleep","Exit"}) do
    local w = session{}
    w.radio.on, w.radio.connected = true, true
    function w.network:getCurrentNetwork() w.sleep(13); return {ssid=LATE_NETWORK} end
    w.unkillable = true
    w.quiet:statusNetwork(function() T.failed("obsolete status was published") end)
    w.pass(0.1)
    local t = w.k.clock
    w.quiet.suspended, w.quiet.exiting, w.quiet.disabling = mode=="sleep",mode=="Exit",mode=="Off"
    w.quiet:cancel()
    T.eq(w.k.clock,t,mode.." never waits for the read")
    w.pass(14)
    T.check(w.workers[1].collected,mode.." collects a late exit")
end
-- On entry the launcher already has an address. Neither the first
-- paint nor a subsequent action can wait for a stalled control socket.
local start
local opened = session{before=function(w)
    start = w.k.clock
    w.radio.on, w.radio.connected = true,true
    function w.backend:getCurrentNetwork() w.sleep(20); return {ssid=LATE_NETWORK} end
end}
T.eq(opened.k.clock, start, "launch never blocks on a status read")
opened.pass(10.5)
T.check(not opened.network.lease_ssid, "late startup reply cannot adopt the address")
-- A usable connection at launch counts for wake even if its name arrives too late.
for _, scene in ipairs{
    { "sleep during launch", 3, 1 },
    { "timeout then fresh status", 11, 11.5, refresh=true },
    { "enable restore later", 3, 1, later=true },
    { "restore disabled", 3, 1, disabled=true },
    { "saved Off", 3, 1, off=true },
    { "Off during read", 3, 1, turn_off=true },
    { "no address", 3, 1, offline=true },
} do
    local w = session{ settings = { auto_restore_wifi=not (scene.disabled or scene.later),
        fern_wifi_user_off=scene.off }, before=function(world)
        world.radio.on, world.radio.connected = true, not scene.offline
        function world.backend:getCurrentNetwork()
            world.sleep(scene[2])
            return {ssid=LATE_NETWORK}
        end
    end }
    local listener = require("ui/network/networklistener")
    local restores = 0
    function w.quiet:restore() restores = restores + 1 end
    w.unkillable = true
    w.pass(scene[3])
    if scene.refresh then
        function w.network:getCurrentNetwork() return {ssid=CURRENT_NETWORK} end
        w.quiet:statusNetwork(function() end)
        w.pass(1)
        T.eq(w.quiet.status_answer.ssid, CURRENT_NETWORK, "fresh status succeeded")
    end
    if scene.later then G_reader_settings:makeTrue("auto_restore_wifi") end
    if scene.turn_off then w.network:disableWifi(nil, true) end
    listener:onSuspend()
    w.pass(5)
    w.wake_after(90)
    listener:onResume()
    w.pass(1)
    local skip = scene.disabled or scene.off or scene.turn_off or scene.offline
    T.eq(restores, skip and 0 or 1, scene[1] .. " restore count")
    T.check(not w.network.lease_ssid and not w.k.settings.wifi_was_on, scene[1] .. " no late adoption or saved On")
end
-- Reproduce the launch race with the review's simulated driver delays.
-- A network worker can run while the foreground Bluetooth write blocks.
for _, scene in ipairs{
    {name="one quick reopening", quick=1},
    {name="two quick reopenings", quick=2},
    {name="kernel sleep after two quick reopenings", quick=2, sleep=true},
    {name="Wi-Fi Off", quick=1, sleep=true, wifi_off=true},
    {name="Bluetooth Off", sleep=true, bt_off=true},
    {name="Wi-Fi already saved On", wifi_on=true},
    {name="launch name confirmed", named=true},
} do
    local w = session{ settings = { auto_restore_wifi=true, wifi_was_on=scene.wifi_on,
        fern_wifi_user_off=scene.wifi_off, wifi_enable_action="turn_on" }, before=function(world)
        world.radio.on, world.radio.connected = true, true
        function world.backend:getCurrentNetwork()
            world.sleep(scene.named and 0 or 3)
            return {ssid=CURRENT_NETWORK}
        end
    end }
    local listener = require("ui/network/networklistener")
    local hci = "/sys/class/bluetooth/hci0"
    local registered, wifi_write
    local function register()
        w.sleep(2.143)
        w.put(hci)
        registered = w.k.clock
    end
    function w.enable()
        w.sleep(2.3)
        wifi_write = w.k.clock
        return false
    end
    local function reopen(slept)
        w.manager:unschedule(register)
        if not scene.bt_off then w.put(hci) end
        listener:onSuspend()
        w.remove(hci)
        if slept then w.wake_after(90) end
        listener:onResume()
        if not scene.bt_off then w.manager:scheduleIn(0.5, register) end
        return w.k.clock
    end
    w.pass(1)
    T.eq(w.network.lease_ssid, scene.named and CURRENT_NETWORK or nil, scene.name .. " launch name")
    for i = 1, scene.quick or 0 do
        reopen(false)
        T.check(not w.quiet.connection, scene.name .. " reopening " .. i .. " starts no Wi-Fi worker")
        if i < scene.quick or scene.sleep then w.pass(0.31) end
    end
    local resumed = scene.sleep and reopen(true)
    if scene.wifi_on or scene.named then resumed = reopen(false) end
    w.pass(9)
    if scene.sleep and not scene.wifi_off then
        local expected = scene.bt_off and 2300000 or 8300000
        T.eq(wifi_write and wifi_write - resumed, expected, scene.name .. " Wi-Fi driver timing")
        if scene.bt_off then
            T.check(not registered, "Bluetooth stays Off")
        else
            T.check(registered and wifi_write and registered < wifi_write, "Bluetooth registers before the Wi-Fi write")
        end
    elseif scene.wifi_on or scene.named then
        T.eq(wifi_write and wifi_write - resumed, 2300000, scene.name .. " keeps the ordinary quick restore")
    else
        if wifi_write and registered and wifi_write < registered then
            print(("Quick reopening wrote Wi-Fi %.3fs before Bluetooth registered"):format((registered - wifi_write) / 1e6))
        end
        T.check(not wifi_write, scene.name .. " writes no Wi-Fi power")
    end
end
-- A timely name still identifies the lease, even if the reader chose Off in Fern.
for _, off in ipairs{ false, true } do
    local w = session{ settings = { fern_wifi_user_off=off }, before=function(world)
        world.radio.on, world.radio.connected, world.radio.name = true, true, CURRENT_NETWORK
    end }
    T.use("widgets")
    local popup = T.patch("KoboStatusPopups")
    local refreshes = 0
    local window = {kind="wifi", context={}, refreshSoon=function() refreshes=refreshes+1 end}
    T.upvalue(popup.openWifi, "wifi_list", {window=window})
    local status = T.upvalue(popup.wifiRowValue, "statusNetwork")
    status(window)
    status(window)
    w.pass(1)
    T.eq(#w.workers, 1, "the popup shares the launch read")
    T.eq(refreshes, 1, "the launch answer refreshes the open popup once")
    T.eq(w.network.lease_ssid, CURRENT_NETWORK, "timely launch reply identifies the lease")
    T.eq(G_reader_settings:isTrue("wifi_was_on"), not off, "timely launch reply respects Off")
end
T.finish()
