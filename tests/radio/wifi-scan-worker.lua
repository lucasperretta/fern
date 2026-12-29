-- run-host:
-- covers: patches/FernWifiScan.lua patches/koreader-v2026.07.1-wifi-fixes.patch
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- "Scanning for networks…" with Wi-Fi on: the scan runs in a child process, a real one here, and only its public
-- fields come back. Whatever ends the scan, the notice closes, nothing stays behind, the child is collected, and what
-- waited for Wi-Fi runs once or not at all. The radio is a stand-in.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local check, eq = T.check, T.eq
local ffi = require("ffi")
local C = ffi.C
local ECHILD, LIMIT = 10, 65
local NAME, CHILD = "Fixture ", "child"

local parent, stalled, list_pid = C.getpid(), false, "/radio/list_pid"
local W
local function start()
    W = session{ settings = { wifi_enable_action = "turn_on" }, before = function(world)
        world.radio.on, world.radio.connected = true, true
        world.enable = function() T.failed("a scan with Wi-Fi on must not touch its power"); return false end
        function world.backend.getNetworkList()
            world.put(list_pid, tostring(C.getpid()))
            if stalled then world.sleep(200) end
            local list = {}
            for i = 1, 512 do -- one text for all secrets, as the driver's own buffer has it
                list[i] = { ssid = NAME .. i, signal_quality = i, password = CHILD, psk = CHILD }
            end
            return list
        end
        function world.backend.getAllSavedNetworks()
            return { data = {}, readSetting = function(_, name)
                return name == NAME .. 1 and { password = "parent" } or nil
            end }
        end
    end }
    W.pass(1) -- what the start itself schedules
    return T.patch("FernWifiScan")
end

local function tasks()
    local far = {}
    for _, task in ipairs(W.manager._task_queue) do far[#far + 1] = task.action end
    return far
end

-- how: what ends the scan; nil: it completes. offline: the network is gone when the list arrives.
local function run(scan, name, how, expected, offline)
    local quiet, network, k = W.quiet, W.network, W.k
    local reason, answers, calls, result = nil, 0, 0, nil
    W.radio.connected, stalled = not offline, how ~= nil
    W.remove(list_pid)
    local idle = #tasks()
    scan(true, true, function(status, found) answers, reason, result = answers + 1, status, found end)
    local windows = k.ui.windows()
    local notice = windows[#windows]
    eq(notice and notice.text, "Scanning for networks…", name .. ": the notice shows")
    check(quiet.connection, name .. ": the worker runs")
    local function action() calls = calls + 1 end
    check(network:willRerunWhenConnected(action), name .. ": what needs Wi-Fi waits for the scan")
    local child = quiet.connection.pid
    local function worker_works() return W.exists(list_pid) end
    if how then W.wait(worker_works, 30) end -- it is in the middle of its scan
    if how == "cancel" then
        notice.fern_cancel()
    elseif how == "exit" then
        quiet:cancel()
    elseif how == "timeout" then
        local limit
        for _, task in ipairs(W.manager._task_queue) do
            if task.time > k.clock + (LIMIT - 20) * 1000000 then limit = task.action end
        end
        if check(limit, name .. ": the scan has a limit") then limit() end
    else
        W.wait(function() return answers > 0 end, 30)
    end
    if how == "cancel" or how == "timeout" then
        check(not W.manager:isWidgetShown(notice) and not quiet.connection, name .. ": the notice closes at once")
        check(quiet.cleanup, name .. ": the worker is stopped in the background")
        W.wait(function() return not quiet.cleanup end, 30)
    end
    eq(reason, expected, name .. ": the answer")
    eq(answers, expected and 1 or 0, name .. ": answers once, or not at all after an exit")
    check(tonumber(W.read(list_pid)) ~= parent, name .. ": the reader itself never scans")
    if result then
        eq(#result.list, 512, name .. ": every network arrives")
        eq(result.list[1].ssid, NAME .. 512, name .. ": the strongest first")
        eq(result.list[512].password, "parent", name .. ": a saved password comes from the settings")
        local leaked = 0
        for i, entry in ipairs(result.list) do
            if entry.password == CHILD or entry.psk ~= nil or i < 512 and entry.password then leaked = leaked + 1 end
        end
        eq(leaked, 0, name .. ": no password crosses from the child")
    else
        check(how, name .. ": a finished scan has a list")
    end
    if offline and not how then
        check(network.pending_connection and quiet.manual_callbacks, name .. ": the request stays with the list")
        eq(calls, 0, name .. ": and waits for the connection")
        check(network:willRerunWhenConnected(action), name .. ": the same request again")
        W.radio.connected, network.pending_connection = true, false
        quiet:finishManualConnection()
    end
    eq(calls, how and 0 or 1, name .. ": what waited runs once, or not after a scan that ended early")
    check(not W.manager:isWidgetShown(notice), name .. ": no notice stays")
    check(not quiet.connection and not quiet.cleanup and not network.pending_connection and not quiet.manual_callbacks
        and not quiet.fern_scan, name .. ": no request stays")
    eq(rawget(quiet, "cancel"), nil, name .. ": the quiet Wi-Fi has its own cancel back")
    eq(#tasks(), idle, name .. ": no task stays")
    check(C.waitpid(child, nil, C.WNOHANG) == -1 and ffi.errno() == ECHILD, name .. ": the child is collected")
    eq(W.count("turn off"), 0, name .. ": Wi-Fi stays on")
end

local scan = start()
W.fork()
run(scan, "complete", nil, "complete")
run(scan, "complete offline", nil, "complete", true)
run(scan, "cancel", "cancel", "cancelled")
run(scan, "timeout", "timeout", "failed")
run(scan, "exit", "exit", nil)
run(scan, "complete again", nil, "complete")

-- The limit itself, on the scene's clock: a scan that never ends is given up after 65 s, and its worker stopped.
scan = start()
stalled = true
local reason
local began = W.k.clock
scan(true, true, function(status) reason = status end)
local hung = W.workers[#W.workers]
eq(hung.pid, W.quiet.connection.pid, "track the scan separately from the launch status read")
W.pass(LIMIT - 1)
eq(reason, nil, "the scan has 65 s")
W.wait(function() return reason end, 10)
eq(reason, "failed", "and no more")
eq((W.k.clock - began) / 1000000, LIMIT, "it ends at its limit")
W.wait(function() return not W.quiet.cleanup end, 10)
check(hung.stopped and hung.collected, "the worker that hung is stopped and collected")

-- Wi-Fi was off and the reader waits for the list: KOReader's own scan and client over a wpa_supplicant that is a
-- stand-in. A scan takes 1.5 s and is followed by "network not found" when no saved network was in it, and nothing
-- scans again by itself, as on the Libra Colour (2026-12-24). KOReader's scan alone then takes 20 s.
local HOME, STRANGER = "home", "stranger"
local radio, events, busy
T.module("ffi/crypto", {})
T.module("ffi/sha2", { bin_to_hex = function() end })
local function clock() return W.k.clock / 1000000 end
local function due() return events[1] and events[1].at <= clock() end
T.module("lj-wpaclient/wpa_ctrl", {
    open = function() return {} end,
    close = function() end,
    waitForResponse = function(_, timeout)
        local stop = clock() + timeout / 1000
        while clock() < stop do
            if due() then return true end
            W.sleep(0.05)
        end
        return due() or false
    end,
    readResponse = function() end,
    readAllEvents = function(_, list)
        while due() do
            local event = table.remove(events, 1)
            if event.scan then radio.finished = event.scan end
            list[#list + 1] = { msg = event.msg }
        end
        return list
    end,
    attach = function() return "OK\n" end,
    detach = function() return "OK\n" end,
    control_command = function(_, command)
        if command ~= "SCAN" then return "OK\n" end
        if radio.refuses and radio.scans > 0 then return "FAIL\n" end
        if clock() < busy then return "FAIL-BUSY\n" end
        radio.scans, busy = radio.scans + 1, clock() + 1.5
        events[#events + 1] = { at = clock(), msg = "CTRL-EVENT-SCAN-STARTED" }
        events[#events + 1] = { at = busy, msg = "CTRL-EVENT-SCAN-RESULTS", scan = radio.scans }
        if (radio.disabled or not (radio.home_in and radio.scans >= radio.home_in)) and not radio.none_saved then
            events[#events + 1] = { at = busy + (radio.late or 0), msg = "CTRL-EVENT-NETWORK-NOT-FOUND" }
        end
        return "OK\n"
    end,
    command = function(_, command)
        if command == "STATUS" then return "wpa_state=SCANNING\n" end
        if command ~= "SCAN_RESULTS" then return "OK\n" end
        local lines = { "bssid / frequency / signal level / flags / ssid" }
        local function seen(name) lines[#lines + 1] = "AA:00:00:00:00:01\t2412\t-50\t[ESS]\t" .. name end
        if radio.finished and not radio.empty then seen(STRANGER) end
        if radio.finished and radio.home_in and radio.finished >= radio.home_in then seen(HOME) end
        return table.concat(lines, "\n") .. "\n"
    end,
})
local WpaClient = assert(loadfile(T.stock() .. "/common/lj-wpaclient/wpaclient.lua"))("lj-wpaclient/wpaclient")
local original = WpaClient.__index.readAllEvents
for _, one in ipairs({
    { "the saved network isn't here", scans = 2, to = 6, list = 1 },
    { "the message comes a little after the results", late = 0.1, scans = 2, to = 6, list = 1 },
    { "wpa_supplicant is scanning already", starts_busy = true, scans = 2, to = 6, list = 1 },
    { "it is here, but switched off for now after a failed join", home_in = 1, disabled = true, joins_at = 12, scans = 2, joined = HOME },
    { "its escaped name", home_in = 1, disabled = true, saved = "h\\x6fme", joins_at = 12, scans = 2, joined = HOME },
    { "only the second scan sees it", home_in = 2, joins_at = 9, scans = 2, joined = HOME },
    { "the first scan sees it", home_in = 1, joins_at = 9, scans = 1, joined = HOME },
    { "it is here but never joins", home_in = 1, scans = 1, from = 15, list = 2 },
    { "something joins after two scans without it", joining_at = 3, joins_at = 9, scans = 2, joined = HOME },
    { "the second scan is refused", refuses = true, scans = 1, from = 30, to = 40, list = 1 },
    { "no saved network at all", none_saved = true, scans = 1, to = 4, list = 1 },
    { "nothing in the air: scanned again, as before", empty = true, scans = 3, from = 30, to = 45, reason = "failed" },
    { "no list to show (Start SSH): KOReader's scan as before", silent = true, scans = 1, from = 30, to = 40, reason = "failed" },
}) do
    local name, from = one[1], 0
    local function now() return clock() - from end
    radio, events, busy = one, {}, 0
    local expected = one.scans
    radio.scans = 0
    W = session{ settings = { wifi_enable_action = "turn_on" }, before = function(world)
        world.radio.on, world.radio.connected = false, false
        world.enable = function() world.radio.on = true; return true end
        function world.backend.getNetworkList()
            local client = WpaClient.new("")
            local list = client:scanThenGetResults()
            client:close()
            for _, entry in ipairs(list or {}) do entry.signal_quality = 50 end
            return list
        end
        function world.backend.getConfiguredNetworks() return one.none_saved and {} or { { ssid = one.saved or HOME } } end
        function world.backend.getCurrentNetwork(_, only_joined)
            if one.joins_at and now() >= one.joins_at then return { ssid = HOME } end
            if not only_joined and one.joining_at and now() >= one.joining_at then return { ssid = HOME } end
        end
        function world.backend.obtainIP() world.radio.connected = true; return 0 end
        function world.backend.reloadNetworks() end
        function world.backend.getAllSavedNetworks() return { data = {}, readSetting = function() end } end
    end }
    T.module("lj-wpaclient/wpaclient", WpaClient) -- a new session has forgotten it
    W.pass(1)
    from, busy = clock(), 0
    if one.starts_busy then WpaClient.new(""):doScan() end
    local answer, found, took
    T.patch("FernWifiScan")(false, not one.silent, function(status, result)
        if not answer then answer, found, took = status, result, now() end
    end)
    W.wait(function() return answer end, 70)
    eq(answer, one.reason or "complete", name .. ": the answer")
    eq(radio.scans, expected, name .. ": scans")
    eq(found and found.joined, one.joined, name .. ": what joined")
    eq(found and found.list and #found.list, one.list, name .. ": the list")
    check(took >= (one.from or 0), name .. ": it waits for the network, not only " .. took .. " s")
    check(took <= (one.to or 25), name .. ": the answer comes in time, not after " .. took .. " s")
    eq(WpaClient.__index.readAllEvents, original, name .. ": KOReader's client is as it was")
end
T.finish()
