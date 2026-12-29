-- run-host:
-- covers: patches/koreader-v2026.07.1-quiet-wake.patch patches/koreader-v2026.07.1-wifi-launch-trace.patch
-- covers: patches/koreader-v2026.07.1-wifi-radio-fault.patch patches/koreader-v2026.07.1-wifi-auto-restart.patch
-- covers: patches/koreader-v2026.07.1-radio-log-autosave.patch patches/koreader-v2026.07.1-wifi-fixes.patch
-- scans: patches/koreader-v2026.07.1-*.patch
-- tier: everyday
-- What a quiet connection learns from a scan. A radio that registers but never finishes a scan (Kobo, after a real
-- sleep, 2026-12-11) is a fault that only a restart clears; a slow one, or no known network in range, is not.
--   1. WpaSupplicant:scanHears on KOReader's own scan (stock's wpaclient over a stand-in control socket). True once
--      a scan finishes, however late, while KOReader's scan still runs, or when the results list a network. False
--      only when that scan ran to its own end with nothing finished and nothing listed. nil when unknown.
--   2. QuietWifi:connect with a stand-in radio: when it records the fault, how long it waits and what it tries.
--   3. The one line in the log when none of the saved networks is in range: a count, never a name or address.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local session = T.use("wifi-world")
local check, eq = T.check, T.eq
local HOME, STRONG, WEAK, UNKNOWN = "home", "strong", "weak", "unknown" -- made-up network names

-- ── 1. scanHears ────────────────────────────────────────────────────────────────────────────────────────────
local W = session{}
local k, start = W.k, 0
local function now() return (k.clock - start) / 1000000 end
local function move(seconds) k.clock = k.clock + math.floor(seconds * 1000000 + 0.5) end
local wpa -- the wpa_supplicant of one case
local function due() return wpa.events[1] and wpa.events[1].at end
local function event() return { msg = table.remove(wpa.events, 1).msg } end
T.module("ffi/crypto", {})
T.module("ffi/sha2", { bin_to_hex = function() end })
T.module("lj-wpaclient/wpa_ctrl", {
    open = function()
        if wpa.no_socket then return nil, "no socket" end
        wpa.opened = (wpa.opened or 0) + 1
        return {}
    end,
    close = function() wpa.closed = (wpa.closed or 0) + 1 end,
    waitForResponse = function(_, timeout)
        wpa.waits = (wpa.waits or 0) + 1
        if due() and due() <= now() + timeout / 1000 then
            move(math.max(0, due() - now()))
            return true
        end
        move(timeout / 1000)
        return false
    end,
    readResponse = function() end,
    readAllEvents = function(_, list)
        while due() and due() <= now() do list[#list + 1] = event() end
        return list
    end,
    readEvent = function() if due() and due() <= now() then return event() end end,
    attach = function() return wpa.attach_fails and "FAIL\n" or "OK\n" end,
    detach = function()
        if wpa.late then wpa.events[1] = { at = now(), msg = wpa.late } end
        return "OK\n"
    end,
    control_command = function(_, command)
        if command ~= "SCAN" then return "OK\n" end
        wpa.scans = (wpa.scans or 0) + 1
        if wpa.reply == false then return nil, "no reply" end
        return (wpa.reply or "OK") .. "\n"
    end,
    command = function(_, command)
        if command == "STATUS" then
            if wpa.status_error then return nil, "timeout" end
            move(wpa.status_cost or 0)
            return "wpa_state=" .. (wpa.state or "SCANNING") .. "\n"
        elseif command == "LIST_NETWORKS" then
            if wpa.list_error then return nil, "timeout" end
            if wpa.list_fail then return "FAIL\n" end
            return "network id / ssid / bssid / flags\n" .. (wpa.rows or "")
        elseif command == "SCAN_RESULTS" then -- those of the last finished scan; none after a fresh power-on
            if wpa.raw then return wpa.raw end
            if wpa.results_fail then return nil, "no reply" end
            local lines = { "bssid / frequency / signal level / flags / ssid" }
            if not wpa.results_at or now() >= wpa.results_at then
                for i, name in ipairs(wpa.results or {}) do
                    lines[#lines + 1] = ("AA:00:00:00:00:%02d\t2412\t-50\t[ESS]\t%s"):format(i, name)
                end
            end
            return table.concat(lines, "\n") .. "\n"
        end
        return "OK\n"
    end,
})
local file = assert(io.open(T.stock() .. "/common/lj-wpaclient/wpaclient.lua"))
local scan = file:read("*a"):match("function WpaClient%.__index:scanThenGetResults%(%).-\nend\n")
file:close()
local WAITS = tonumber(scan:match("iter < (%d+)"))
local SCAN = WAITS * tonumber(scan:match("waitForEvent%((%d+)%)")) / 1000
eq(WAITS, 80, "KOReader's own scan waits 80 times")
eq(SCAN, 20, "KOReader's own scan waits 250 ms each time")
local backend = { getAllSavedNetworks = function() return { readSetting = function() end } end }
require("ui/network/wpa_supplicant").init(backend, { ctrl_interface = "/var/run/wpa_supplicant/wlan0" })
check(backend.scanHears, "init hands scanHears to the network manager")

local function done(at) return { at = at, msg = "CTRL-EVENT-SCAN-RESULTS" } end
local function started(at) return { at = at, msg = "CTRL-EVENT-SCAN-STARTED" } end
local function not_found(at) return { at = at, msg = "CTRL-EVENT-NETWORK-NOT-FOUND" } end
-- Out of range with Kobo Home's network saved: "network not found" after each scan.
local function out_of_range()
    local events = {}
    for _, at in ipairs({ 1, 6, 11, 16 }) do events[#events + 1] = done(at); events[#events + 1] = not_found(at) end
    return events
end
-- hears: what scanHears answers. list: a list is wanted, and this many networks are in it. from, to: how long it may
-- take, in seconds. open: false when the socket never opened.
for _, case in ipairs({
    { "a working radio, Kobo Home's network only: true after about a second, ends there", hears = true, to = 2, scans = 1,
        events = { started(1.1), done(1.2) } },
    { "a working radio, KOReader's network: true, with its networks", hears = true, list = 1, to = 2,
        results = { "testnet" }, results_at = 1.2, events = { started(1.1), done(1.2) } },
    { "FAIL-BUSY, then wpa_supplicant's own scan finishes", hears = true, reply = "FAIL-BUSY", events = { done(0.7) } },
    { "a connection", hears = true, events = { { at = 2, msg = "CTRL-EVENT-CONNECTED - Connection to AA:00:00:00:00:01 completed" } } },
    { "a network not found, Kobo Home's network only: true, ends there", hears = true, to = 2, events = { not_found(1.5) } },
    { "out of range, KOReader's network wanted: true with the scan's networks, at the end of KOReader's scan",
        hears = true, list = 1, from = SCAN - 1, results = { "neighbor" }, results_at = 1, events = out_of_range() },
    -- A slow radio that works is never deaf, however late its scan finishes, while KOReader's still waits for it.
    { "results at 12 s", hears = true, events = { done(12) } },
    { "results at 16 s", hears = true, events = { done(16) } },
    { "results at 19 s", hears = true, events = { done(19) } },
    { "results at 19.9 s", hears = true, events = { done(19.9) } },
    { "FAIL-BUSY and wpa_supplicant's own scan finishing at 13 s", hears = true, reply = "FAIL-BUSY", events = { done(13) } },
    -- Each idle round also asks for the status, so KOReader's scan can last past 20 s: these are still inside it.
    { "status requests stretch the scan, results at 20.75 s: true, with the network", hears = true, list = 1,
        status_cost = 0.0095, results = { "testnet" }, results_at = 20.75, events = { done(20.75) } },
    { "the same, Kobo Home's network only", hears = true, status_cost = 0.0095, events = { done(20.75) } },
    { "no event, a network in the scan results", hears = true, results = { "testnet" } },
    -- Nothing proves the radio deaf.
    { "a plain FAIL is unknown", reply = "FAIL" },
    { "no reply to SCAN is unknown", reply = false },
    { "a failed scan is unknown", events = { { at = 3, msg = "CTRL-EVENT-SCAN-FAILED ret=-16 retry=1" } } },
    { "no event, and the results can't be listed: unknown", results_fail = true },
    { "wpa_supplicant inactive ends KOReader's scan at once: unknown, not a fault", state = "INACTIVE", to = 1 },
    { "no control socket: unknown", no_socket = true },
    { "ATTACH refused: unknown, socket closed, no scan", attach_fails = true, scans = 0 },
    { "completion queued during detach", late = "CTRL-EVENT-SCAN-RESULTS", hears = true },
    { "failure queued during detach", late = "CTRL-EVENT-SCAN-FAILED" },
    { "malformed results after completion", events = {done(1)}, list = nil, raw = "FAIL\n", hears = true },
    { "a refused results query is unknown", raw = "FAIL\n" },
    { "an empty datagram is unknown", raw = "" },
    { "a truncated header is unknown", raw = "bssid / frequency / signal level / flags / ssid" },
    { "a truncated row is unknown", raw = "bssid / frequency / signal level / flags / ssid\npartial" },
    { "failed status while scanning is unknown", status_error = true },
    { "an unfamiliar status cannot prove a fault", state = "UNKNOWN" },
    -- The deaf radio: the end of KOReader's scan decides, not a timer.
    { "the scan never finishes: false once KOReader's scan has run all its waits and lists nothing", hears = false,
        from = SCAN, waits = WAITS, scans = 1, events = { started(0.5) } },
    { "the same with slow status requests: false only at the end of KOReader's scan, past 20.7 s", hears = false,
        from = SCAN + 0.7, waits = WAITS, status_cost = 0.0095 },
    { "FAIL-BUSY and nothing in all of KOReader's scan, list wanted: false, an empty list", hears = false, list = 0,
        waits = WAITS, reply = "FAIL-BUSY" },
    { "results only after KOReader's own scan ended empty (21 s): false", hears = false, events = { done(SCAN + 1) } },
}) do
    local name = case[1]
    wpa, start = case, k.clock
    wpa.events = wpa.events or {}
    local hears, list = backend:scanHears(case.list ~= nil)
    eq(hears, case.hears, name)
    check(now() >= (case.from or 0) and now() < (case.to or 1000), ("%s: %.2f s"):format(name, now()))
    eq(wpa.closed, wpa.opened, name .. ": the socket is closed")
    if case.scans then eq(wpa.scans or 0, case.scans, name .. ": scans") end
    if case.waits then eq(wpa.waits, case.waits, name .. ": waits") end
    if case.list then eq(list and #list, case.list, name .. ": networks") end
    if case.list == 1 then
        eq(list[1].ssid, case.results[1], name .. ": the name")
        check(list[1].signal_quality, name .. ": as getNetworkList gives them")
    end
end
wpa, start = { events = {done(1)}, raw = "FAIL\n" }, k.clock
local heard, invalid = backend:scanHears(true)
check(heard and invalid == nil, "a refused list after completion is never an empty scan")
for _, probe in ipairs({
    { "no status, refused list", status_error=true, list_fail=true },
    { "no status, valid list", status_error=true },
    { "disconnected, refused list", state="DISCONNECTED", list_fail=true },
    { "truncated list", rows="1\tname\tany\t[CUR" },
    { "disconnected", state="DISCONNECTED", proved=true },
}) do
    wpa = probe
    local current, err = backend:getCurrentNetwork()
    eq(not current and err == nil, probe.proved == true, probe[1] .. ": negative needs a valid reply")
end
wpa, start = { results = { "testnet" }, results_at = 1, events = { done(1) } }, k.clock
local list = backend:getNetworkList()
check(list and #list == 1 and list[1].ssid == "testnet" and wpa.closed == wpa.opened, "getNetworkList is KOReader's scan as before")

-- The ordinary retry decides whether idle Bluetooth can be cycled. Use the
-- real worker, supplicant wrapper and client down to the two socket replies.
W.network.isWifiOn = function() return true end
require("ui/network/wpa_supplicant").init(W.network, backend.wpa_supplicant)
W.network.reloadNetworks = nil
W.network.getConfiguredNetworks = function() return {} end
for _, probe in ipairs({
    { "disconnected", state = "DISCONNECTED", retry = true },
    { "scanning", retry = true },
    { "joining", rows = "0\ttest\tany\t[CURRENT]\n" },
    { "flag text in a name", rows = "0\t[CURRENT]\tany\t\n", retry = true },
    { "truncated list", rows = "0\ttest\tany\t[CUR" },
    { "associating", state = "ASSOCIATING" },
    { "inactive", state = "INACTIVE", retry = true },
    { "no socket", no_socket = true },
    { "lost status", status_error = true },
    { "lost list", list_error = true },
    { "both lost", status_error = true, list_error = true },
    { "no state", state = "" },
    { "list refused", list_fail = true },
}) do
    wpa = probe
    local joined, retry = W.quiet:connect(false, false, true)
    check(not joined and (retry == true) == (probe.retry == true), probe[1] .. ": only a proven miss allows deferred recovery")
    eq(wpa.closed, wpa.opened, probe[1] .. ": all sockets closed")
end

-- ── 2. What QuietWifi:connect does with the answer ──────────────────────────────────────────────────────────
W = session{}
k = W.k
local case
local function native(...) -- the running wpa_supplicant's own list, Kobo Home's networks
    local entries = {}
    for i, name in ipairs({ ... }) do entries[i] = { id = tostring(i - 1), ssid = name, flags = "" } end
    return entries
end
local network = {
    isWifiOn = function() return true end,
    getConfiguredNetworks = function() return case.configured or {} end,
    getAllSavedNetworks = function() return { data = case.saved or {} } end,
    getNetworkList = function()
        case.koreader_scans = case.koreader_scans + 1
        move(1)
        return case.list
    end,
    getCurrentNetwork = function(_, only_joined)
        if case.joined or case.joins_at and now() >= case.joins_at then return { ssid = case.joined or HOME } end
        if not only_joined and case.joining_at and now() >= case.joining_at then return { ssid = HOME } end
    end,
    authenticateNetwork = function(_, entry, quietly)
        check(quietly, "a quiet connection joins without a window")
        case.tried[#case.tried + 1] = entry.ssid
        if entry.ssid == case.accept then case.joined = entry.ssid end
        return case.joined ~= nil
    end,
    obtainIP = function() return 0 end,
    isConnected = function() return true end,
    -- 20.5 s on a deaf radio, or out of range with a list wanted (all its waits); about 1 s otherwise.
    noAssociation = function() return not case.uncertain end,
    scanHears = function(_, list_wanted)
        case.checks[#case.checks + 1] = list_wanted
        local found = list_wanted and case.list or nil
        if case.unavailable and #case.checks == 1 then return nil, nil end
        if case.check == "deaf" then move(20.5); return false, list_wanted and {} or nil end
        if case.check == "unknown" then return nil, found end
        move(case.check == "slow" and 16 or case.check == "out of range" and list_wanted and 20.5 or 1)
        return true, found
    end,
}
for name, fn in pairs(network) do W.network[name] = fn end
function W.command(line) return line == "./wmt-wifi-power.sh deaf" and 3 or T.failed("not expected: " .. line) end

-- ok: it connects. deaf: it records the fault. scans, more: how many scan checks and how many more scans of
-- KOReader's. from, to: seconds it takes. tries: networks it tries. empty: the scan heard no network at all.
local SAVED = { [HOME] = { password = "x" } }
local NEARBY = {
    { ssid = WEAK, password = "x", signal_quality = 10 }, { ssid = STRONG, password = "x", signal_quality = 90 },
    { ssid = STRONG, password = "x", signal_quality = 85 }, { ssid = UNKNOWN, signal_quality = 80 },
    { ssid = HOME, password = "x", signal_quality = 65 },
}
local ELSEWHERE = "other"
local OTHER = { { ssid = ELSEWHERE, signal_quality = 50 } }
for _, one in ipairs({
    { "a deaf radio, Kobo Home's network saved: the fault is recorded when KOReader's scan has ended, no wait after it",
        configured = native(HOME), check = "deaf", deaf = true, scans = 1, wanted = false, to = 21 },
    { "out of range, Kobo Home's network: one scan check, the 15 s wait, no fault",
        configured = native(HOME), check = "out of range", scans = 1, from = 15, to = 15.5 },
    { "KOReader's network, a deaf radio: recorded at the end of its one scan",
        saved = SAVED, list = {}, check = "deaf", deaf = true, scans = 1, wanted = true, to = 21 },
    { "KOReader's network, the radio hears: one scan for the check and the join, no fault",
        saved = SAVED, configured = native(HOME), list = OTHER, check = "works", scans = 1 },
    { "both networks out of range: one 20 s scan, not two",
        saved = SAVED, configured = native(HOME), list = OTHER, check = "out of range", scans = 1, to = 21 },
    { "joined already: no scan check", configured = native(HOME), joined = HOME, check = "deaf", ok = true, scans = 0 },
    { "joining already: no scan check", configured = native(HOME), joining_at = 0, check = "deaf", scans = 0 },
    { "nothing saved anywhere: no scan check", check = "deaf", scans = 0 },
    { "the check can't decide: no fault, the wait as before", configured = native(HOME), check = "unknown", from = 15 },
    { "the check can't decide, KOReader's network: no fault", saved = SAVED, list = {}, check = "unknown" },
    { "the network joins while the check runs", configured = native(HOME), check = "works", joins_at = 0.5, ok = true },
    { "background work: no scan check, no fault", background = true, configured = native(HOME), check = "deaf", scans = 0 },
    { "background work, KOReader's network: KOReader's scan as before, no fault",
        background = true, saved = SAVED, list = {}, check = "deaf", scans = 0, more = 1 },
    { "a scan finishing at 16 s: no fault", configured = native(HOME), check = "slow", scans = 1 },
    { "a scan finishing at 16 s, KOReader's network: no fault", saved = SAVED, list = {}, check = "slow" },
    { "Kobo Home's network joins just after the slow scan",
        configured = native(HOME), check = "slow", joins_at = 18, ok = true, scans = 1, from = 18, to = 18.01 },
    { "the slow scan lists Kobo Home's network and it joins shortly after",
        configured = native(HOME), saved = SAVED, list = { { ssid = HOME } }, check = "slow", joins_at = 18, ok = true, scans = 1 },
    { "inconclusive status after the last scan", configured = native(HOME), check = "deaf", uncertain = true, scans = 1 },
    { "joined at the end of an unfinished scan: no fault", configured = native(HOME), check = "deaf", joins_at = 20.5, ok = true },
    { "joining at the end of an unfinished scan: it gets time to finish",
        configured = native(HOME), check = "deaf", joining_at = 20, joins_at = 21, ok = true },
    -- Only an unavailable scan gets another chance. A normal empty result is final.
    { "a second scan can recover an unavailable list",
        saved = SAVED, unavailable = true, list = NEARBY, accept = STRONG, ok = true, scans = 2, tries = STRONG },
    { "one retry only, and no fault, for unavailable scans", saved = SAVED, check = "unknown", scans = 2 },
    { "no retry and no fault for a completed empty scan", saved = SAVED, list = {}, scans = 1 },
    { "a wake with no reception: the empty scan asks for a recovery, no fault",
        wake = true, configured = native(HOME), list = {}, scans = 1, wanted = true, empty = true },
    { "other networks nearby rule out a shared radio retry", wake = true, configured = native(HOME), list = NEARBY },
    { "joining at the end rules out a shared radio retry", wake = true, configured = native(HOME), list = {}, joining_at = 14 },
    -- One fallback from the same scan, skipping other access points of the same network.
    { "the strongest saved network refuses: the next one", saved = SAVED, list = NEARBY, accept = HOME, ok = true,
        scans = 1, tries = STRONG .. "," .. HOME },
    { "two refusals end it, without a fault", saved = SAVED, list = NEARBY, accept = WEAK, tries = STRONG .. "," .. HOME },
    { "a sync at sleep keeps its single attempt",
        background = true, saved = SAVED, list = NEARBY, accept = HOME, scans = 0, tries = STRONG },
}) do
    local name = one[1]
    case, start, W.rows = one, k.clock, {}
    case.checks, case.tried, case.koreader_scans = {}, {}, 0
    local ok, empty = W.quiet:connect(not case.background, case.wake)
    eq(not not ok, case.ok == true, name .. ": it connects")
    eq(not not empty, case.empty == true, name .. ": it asks for a recovery")
    eq(W.count("run ./wmt-wifi-power.sh deaf"), case.deaf and 1 or 0, name .. ": faults recorded")
    if case.scans then eq(#case.checks, case.scans, name .. ": scan checks") end
    if case.wanted ~= nil then eq(case.checks[1], case.wanted, name .. ": a list is wanted") end
    if not case.background or case.more then eq(case.koreader_scans, case.more or 0, name .. ": other scans") end
    if case.tries then eq(table.concat(case.tried, ","), case.tries, name .. ": networks tried") end
    check(now() >= (case.from or 0) and now() <= (case.to or 1000), ("%s: %.2f s"):format(name, now()))
end

-- ── 3. The line in the log ──────────────────────────────────────────────────────────────────────────────────
local KOBO, CAFE, SLASH = "kobo-net", "café", "back\\slash"
local ADDRESS = "aa:bb:cc:dd:ee:ff"
local STRANGERS = { "cafe-wifi", "neighbour-5g", "printer-direct" }
local SECRETS = { "home-net", KOBO, CAFE, "caf\\xc3\\xa9", SLASH, ADDRESS, unpack(STRANGERS) }
W.network.scanHears = nil
W.network.getNetworkList = function()
    if case.scan_fails then return nil, "scan failed" end
    local found = {}
    for i, name in ipairs(case.near) do
        found[i] = { ssid = name, bssid = ADDRESS, signal_quality = 60, password = name == "home-net" and "secret" or nil }
    end
    return found
end
for _, one in ipairs({
    { "none of the saved networks in range: one line with the count", near = STRANGERS, line = true },
    { "the saved network seen", near = { STRANGERS[1], "home-net" } },
    { "wpa_supplicant's own network seen", near = { STRANGERS[1], KOBO }, configured = native(KOBO) },
    { "wpa_supplicant's own network, its name escaped", near = { STRANGERS[1], CAFE }, configured = native("caf\\xc3\\xa9") },
    { "wpa_supplicant's own network, a backslash in its name", near = { STRANGERS[1], SLASH }, configured = native("back\\\\slash") },
    { "connected", near = { "home-net" }, accept = "home-net" },
    { "the scan fails", scan_fails = true },
    { "no saved network in KOReader, so no scan", near = STRANGERS, configured = native(KOBO), saved = {} },
}) do
    case, W.rows = one, {}
    case.tried, case.saved = {}, case.saved or { ["home-net"] = { password = "secret" } }
    eq(not not W.quiet:connect(), case.accept ~= nil, one[1] .. ": it connects")
    local log = {}
    for _, row in ipairs(W.rows) do log[#log + 1] = row:match("^log (.*)") end
    log = table.concat(log, "\n")
    eq(log, case.line and "Kobo Wi-Fi: none of the saved networks was among the 3 networks seen" or "", one[1] .. ": the log")
    for _, secret in ipairs(SECRETS) do check(not log:find(secret, 1, true), one[1] .. ": the log carries no name or address") end
end
T.finish()
