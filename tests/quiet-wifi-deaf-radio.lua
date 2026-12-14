-- run-host: {repo} {stock} {tmp}
-- A radio that registers but never finishes a scan (Kobo, after a real sleep, 2026-12-11):
-- wlan0 came up and wpa_supplicant started, but no scan ever finished, so nothing joined until
-- a restart. Fern took it for "no known network in range": no fault, no notice, no restart.
--
-- Usage: luajit tests/quiet-wifi-deaf-radio.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the shipped wpa_supplicant.lua and koboquietwifi.lua (every core patch that touches
-- them, in build-release.py order) into <tmp dir>. Checks:
--   A. WpaSupplicant:scanHears on KOReader's own scan: the stock lj-wpaclient/wpaclient.lua,
--      verbatim, over a stand-in wpa_supplicant control socket (wpa_ctrl) and a clock that
--      moves in the 250 ms event waits and, optionally, in each status request. Fern sets no
--      time limit of its own (11.5 Y13): true once a scan finishes (results, even none, a
--      network not found, a connection), however late, as long as KOReader's scan still runs,
--      also when status requests make that scan last 20.75 s; true when the results list a
--      network. False only when the request was taken (OK or FAIL-BUSY) and KOReader's scan ran
--      to its own end (all its waits) with nothing finished, wpa_supplicant never inactive,
--      and no network at all in the results (as on 2026-12-11). nil when wpa_supplicant can't
--      be asked, refuses the request (FAIL, no reply), reports a failed scan, goes inactive
--      or can't list the results. Without a list wanted it ends at the first finished scan;
--      with it, the networks come back as getNetworkList gives them. getNetworkList without
--      the watch is KOReader's as before. The socket is always closed.
--   B. QuietWifi:connect, taken verbatim, with a stub backend:
--      1. the 2026-12-11 case (a network saved in wpa_supplicant's list, none in KOReader's,
--         the scan never finishes): the fault is recorded once KOReader's scan has ended;
--      2. out of range (the scan finishes with nothing): no record, the 15 s wait as before;
--      3. KOReader's saved network and a deaf radio: recorded at the end of that one scan,
--         with no second scan;
--      4. KOReader's network and a radio that hears: one scan serves the check and KOReader's
--         join, also out of range with Kobo Home's network saved too (about 20 s, not 40);
--      5. already associated, already joining, or nothing saved anywhere: no extra scan;
--      6. wpa_supplicant can't be asked: no record, the wait as before;
--      7. the network joins while the scan check runs: connected, no record;
--      8. background work (connect(false)): no scan check, never a record;
--      9. a slow radio that works, its results at 16 s (11.5 Y8): no record.
local repo, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock tree"), assert(arg[3], "tmp dir")


-- Build the modules from the patches (hunk-aware filter, as in tests/run-host.sh).
local build_dir = tmp .. "/build"
local network_dir = ".adds/koreader/frontend/ui/network"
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
rm -rf "$2"; mkdir -p "$2/$4"
cp "$3/frontend/ui/network/wpa_supplicant.lua" "$2/$4/"
for patch in wifi-launch-trace quiet-wake wifi-radio-fault wifi-auto-restart radio-log-autosave wifi-fixes; do
    patch_files "$1/patches/koreader-v2026.07.1-$patch.patch" "$4/wpa_supplicant.lua" "$4/koboquietwifi.lua" |
        (cd "$2" && patch -s -F0 -p1)
done
]==])
file:close()
assert(os.execute(string.format("bash '%s' '%s' '%s' '%s' '%s'", script, repo, build_dir, stock, network_dir)) == 0,
    "could not build the network modules")
local function built(name)
    return assert(io.open(build_dir .. "/" .. network_dir .. "/" .. name, "rb")):read("*a")
end
local quiet = built("koboquietwifi.lua")
local wpa_source = built("wpa_supplicant.lua")

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end

-- A. WpaSupplicant:scanHears on the stock scan. The clock is in seconds.
local now = 0
local wpa -- the stand-in wpa_supplicant of one case
local wpa_ctrl = {}
function wpa_ctrl.open()
    if wpa.no_socket then return nil, "no socket" end
    wpa.opened = (wpa.opened or 0) + 1
    return {}
end
function wpa_ctrl.close() wpa.closed = (wpa.closed or 0) + 1 end
local function due()
    return wpa.events[1] and wpa.events[1].at
end
function wpa_ctrl.waitForResponse(_, timeout)
    wpa.waits = (wpa.waits or 0) + 1
    local at = due()
    if at and at <= now + timeout / 1000 then
        now = math.max(now, at)
        return true
    end
    now = now + timeout / 1000
    return false
end
function wpa_ctrl.readResponse() end
function wpa_ctrl.readAllEvents(_, dst)
    while due() and due() <= now do
        dst[#dst + 1] = { msg = table.remove(wpa.events, 1).msg }
    end
    return dst
end
function wpa_ctrl.readEvent()
    if due() and due() <= now then return { msg = table.remove(wpa.events, 1).msg } end
end
function wpa_ctrl.attach()
    if wpa.attach_fails then return "FAIL\n" end
    wpa.attached = true
    return "OK\n"
end
function wpa_ctrl.detach() return "OK\n" end
function wpa_ctrl.control_command(_, cmd)
    if cmd == "SCAN" then
        wpa.scans = (wpa.scans or 0) + 1
        if wpa.reply == false then return nil, "no reply" end
        return (wpa.reply or "OK") .. "\n"
    end
    return "OK\n"
end
function wpa_ctrl.command(_, cmd)
    if cmd == "STATUS" then
        now = now + (wpa.status_cost or 0)
        return "wpa_state=" .. (wpa.state or "SCANNING") .. "\n"
    elseif cmd == "LIST_NETWORKS" then
        return "network id / ssid / bssid / flags\n"
    elseif cmd == "SCAN_RESULTS" then
        -- The networks of the last finished scan; none after a fresh power-on.
        if wpa.results_fail then return nil, "no reply" end
        local lines = { "bssid / frequency / signal level / flags / ssid" }
        if not wpa.results_at or now >= wpa.results_at then
            for i, ssid in ipairs(wpa.results or {}) do
                lines[#lines + 1] = string.format("AA:00:00:00:00:%02d\t2412\t-50\t[ESS]\t%s", i, ssid)
            end
        end
        return table.concat(lines, "\n") .. "\n"
    end
    return "OK\n"
end
package.loaded["lj-wpaclient/wpa_ctrl"] = wpa_ctrl
local wpaclient_source = assert(io.open(stock .. "/common/lj-wpaclient/wpaclient.lua", "rb")):read("*a")
local WpaClient = assert(loadstring(wpaclient_source, "=wpaclient.lua"))("lj-wpaclient/wpaclient")
-- KOReader's own scan: scanThenGetResults waits up to 80 times 250 ms.
local scan_source = wpaclient_source:match("function WpaClient%.__index:scanThenGetResults%(%).-\nend\n")
local KOREADER_WAITS = tonumber(scan_source:match("iter < (%d+)"))
local KOREADER_SCAN = KOREADER_WAITS * tonumber(scan_source:match("waitForEvent%((%d+)%)")) / 1000

local loaded = package.loaded
local saved_loaded = {}
local stubs = {
    ["ffi/crypto"] = {}, ["ffi/sha2"] = { bin_to_hex = function() end },
    ["ffi/util"] = { template = function(s) return s end },
    ["ui/widget/infomessage"] = {}, ["lj-wpaclient/wpaclient"] = WpaClient, ["ui/uimanager"] = {},
    ["logger"] = { dbg = function() end, info = function() end, warn = function() end },
    ["ui/time"] = { monotonic = function() return now end, s = function(seconds) return seconds end },
    ["util"] = { fixUtf8 = function(s) return s end }, ["gettext"] = function(s) return s end,
}
for name, value in pairs(stubs) do
    saved_loaded[name] = loaded[name]
    loaded[name] = value
end
local WpaSupplicant = assert(loadstring(wpa_source, "=wpa_supplicant.lua"))()
for name in pairs(stubs) do loaded[name] = saved_loaded[name] end
check(type(WpaSupplicant.scanHears) == "function", "wpa_supplicant.lua has scanHears")
local backend = { getAllSavedNetworks = function() return { readSetting = function() end } end }
if WpaSupplicant.init then WpaSupplicant.init(backend, { ctrl_interface = "/var/run/wpa_supplicant/wlan0" }) end
check(backend.scanHears ~= nil, "init hands scanHears to NetworkMgr")
check(KOREADER_WAITS == 80 and KOREADER_SCAN == 20, "KOReader's own scan waits 80 times 250 ms")
check(not quiet:find("SCAN_LIMIT", 1, true) and not (wpa_source:match("function WpaSupplicant:scanHears.-\nend\n") or "")
    :find("monotonic", 1, true), "the scan check has no time limit of its own (11.5 Y13)")

-- One case: returns scanHears' two results and the time it took.
local function hears(case, list_wanted)
    wpa, now = case, 0
    wpa.events = wpa.events or {}
    local result, list = nil, nil
    if backend.scanHears then result, list = backend:scanHears(list_wanted) end
    return result, list, now
end
local function closed()
    return wpa.closed == wpa.opened
end
-- An event every `every` seconds from `from` to `to`.
local function every(msg, from, to, step)
    local events = {}
    for at = from, to, step do events[#events + 1] = { at = at, msg = msg } end
    return events
end

-- Heard: a working radio, about a second.
local result, list, took = hears({ events = { { at = 1.1, msg = "CTRL-EVENT-SCAN-STARTED" },
    { at = 1.2, msg = "CTRL-EVENT-SCAN-RESULTS" } } })
check(result == true and took < 2 and closed() and wpa.scans == 1,
    "a working radio, Kobo Home's network only: true after about a second, ends there")
result, list, took = hears({ results = { "testnet" }, results_at = 1.2,
    events = { { at = 1.1, msg = "CTRL-EVENT-SCAN-STARTED" }, { at = 1.2, msg = "CTRL-EVENT-SCAN-RESULTS" } } }, true)
check(result == true and took < 2 and list and #list == 1 and list[1].ssid == "testnet" and list[1].signal_quality
    and closed(), "a working radio, KOReader's network: true, its networks as getNetworkList gives them")
result = hears({ reply = "FAIL-BUSY", events = { { at = 0.7, msg = "CTRL-EVENT-SCAN-RESULTS" } } })
check(result == true, "FAIL-BUSY, then wpa_supplicant's own scan finishes: true")
result = hears({ events = { { at = 2, msg = "CTRL-EVENT-CONNECTED - Connection to AA:00:00:00:00:01 completed" } } })
check(result == true, "a connection: true")
result, list, took = hears({ events = { { at = 1.5, msg = "CTRL-EVENT-NETWORK-NOT-FOUND" } } })
check(result == true and took < 2 and closed(), "a network not found, Kobo Home's network only: true, ends there")
-- Out of range with Kobo Home's network saved: KOReader's scan keeps waiting after each
-- "network not found"; with a list wanted it runs to its end, as KOReader's own scan did.
local out_of_range = {}
for _, at in ipairs{ 1, 6, 11, 16 } do
    out_of_range[#out_of_range + 1] = { at = at, msg = "CTRL-EVENT-SCAN-RESULTS" }
    out_of_range[#out_of_range + 1] = { at = at, msg = "CTRL-EVENT-NETWORK-NOT-FOUND" }
end
result, list, took = hears({ results = { "neighbor" }, results_at = 1, events = out_of_range }, true)
check(result == true and list and #list == 1 and took >= KOREADER_SCAN - 1 and closed(),
    "out of range, KOReader's network wanted: true with the scan's networks, at the end of KOReader's scan")
-- 11.5 Y2, Y8, Y13: a working radio that is slow is never deaf, however late its scan
-- finishes, as long as KOReader's own scan is still waiting for it.
for _, at in ipairs{ 12, 16, 19, 19.9 } do
    result = hears({ events = { { at = at, msg = "CTRL-EVENT-SCAN-RESULTS" } } })
    check(result == true, string.format("results at %.1f s: true", at))
end
result = hears({ reply = "FAIL-BUSY", events = { { at = 13, msg = "CTRL-EVENT-SCAN-RESULTS" } } })
check(result == true, "FAIL-BUSY and wpa_supplicant's own scan finishing at 13 s: true")
-- 11.5 Y13 (pass 3): each idle round of KOReader's scan also asks for the status, so the scan
-- can last past 20 s; results at 20.75 s are still inside it.
result, list, took = hears({ status_cost = 0.0095, results = { "testnet" }, results_at = 20.75,
    events = { { at = 20.75, msg = "CTRL-EVENT-SCAN-RESULTS" } } }, true)
check(result == true and list and #list == 1,
    "status requests stretch KOReader's scan, results at 20.75 s: true, with the network (11.5 Y13)")
result = hears({ status_cost = 0.0095, events = { { at = 20.75, msg = "CTRL-EVENT-SCAN-RESULTS" } } })
check(result == true, "the same, Kobo Home's network only: true (11.5 Y13)")
result, list = hears({ results = { "testnet" } })
check(result == true and closed(), "no event, a network in the scan results: true")
-- Unknown: nothing proves the radio deaf.
result, list, took = hears({ reply = "FAIL" })
check(result == nil and closed(), "a plain FAIL: nil (unknown)")
result = hears({ reply = false })
check(result == nil and closed(), "no reply to SCAN: nil (unknown)")
result = hears({ events = { { at = 3, msg = "CTRL-EVENT-SCAN-FAILED ret=-16 retry=1" } } })
check(result == nil, "a failed scan reported: nil (unknown)")
result = hears({ results_fail = true })
check(result == nil and closed(), "no event, the scan results can't be listed: nil (unknown)")
result, list, took = hears({ state = "INACTIVE" })
check(result == nil and took < 1 and closed(),
    "wpa_supplicant inactive ends KOReader's scan at once: nil, not a fault")
result = hears({ no_socket = true })
check(result == nil, "no control socket: nil (unknown)")
result = hears({ attach_fails = true })
check(result == nil and closed() and not wpa.scans, "ATTACH refused: nil, socket closed, no scan")
-- The deaf radio (2026-12-11): the request taken, nothing in all of KOReader's scan, and no
-- network at all in the results: the end of that scan decides, not a timer.
result, list, took = hears({ events = { { at = 0.5, msg = "CTRL-EVENT-SCAN-STARTED" } } })
check(result == false and wpa.waits == KOREADER_WAITS and took >= KOREADER_SCAN and closed() and wpa.scans == 1,
    "the scan never finishes: false once KOReader's scan has run all its waits and lists nothing")
result, list, took = hears({ status_cost = 0.0095 })
check(result == false and wpa.waits == KOREADER_WAITS and took > KOREADER_SCAN + 0.7,
    "the same with slow status requests: false only at the end of KOReader's scan, past 20.7 s")
result, list = hears({ reply = "FAIL-BUSY" }, true)
check(result == false and list and #list == 0 and wpa.waits == KOREADER_WAITS,
    "FAIL-BUSY and nothing in all of KOReader's scan, list wanted: false, an empty list")
result = hears({ events = { { at = KOREADER_SCAN + 1, msg = "CTRL-EVENT-SCAN-RESULTS" } } })
check(result == false, "results only after KOReader's own scan ended empty (21 s): false")
-- getNetworkList without the watch: KOReader's, unchanged.
wpa, now = { results = { "testnet" }, results_at = 1, events = { { at = 1, msg = "CTRL-EVENT-SCAN-RESULTS" } } }, 0
list = backend:getNetworkList()
check(list and #list == 1 and list[1].ssid == "testnet" and closed(),
    "getNetworkList without the watch: KOReader's scan as before")

-- B. QuietWifi:connect with a stub backend.
local function extract(source, from, label)
    local start = assert(source:find(from), label .. " not found")
    local stop = assert(source:find("\nend\n", start + 1, true), label .. " has no end")
    return source:sub(start + 1, stop + 4)
end
local JOIN_WAIT = tonumber(quiet:match("\nlocal JOIN_WAIT = (%d+)\n"))
check(JOIN_WAIT == 15, "the join wait is still 15 s")
local case
local Network = {}
function Network:isWifiOn() return true end
function Network:reloadNetworks() end
function Network:getConfiguredNetworks() return case.configured end
function Network:getAllSavedNetworks() return { data = case.saved } end
function Network:getNetworkList()
    case.koreader_scans = case.koreader_scans + 1
    now = now + 1
    return case.list
end
function Network:getCurrentNetwork(require_associated)
    if case.joins_at and now >= case.joins_at then return { ["ssid"] = "home" } end
    if not require_associated and (case.joining or case.joining_at and now >= case.joining_at) then
        return { ["ssid"] = "home" }
    end
    return case.associated and { ["ssid"] = "home" } or nil
end
function Network:authenticateNetwork(entry, quiet)
    assert(quiet)
    case.tried[#case.tried + 1] = entry.ssid
    case.associated = entry.ssid == case.accept
    return case.associated
end
function Network:obtainIP() return 0 end
function Network:isConnected() return true end
-- KOReader's scan as the check: 20.5 s on a deaf radio or out of range with Kobo Home's
-- network saved (all its waits), about 1 s otherwise; it ends early when no list is wanted.
function Network:scanHears(list_wanted)
    case.checks[#case.checks + 1] = list_wanted
    local list = list_wanted and case.list or nil
    if case.unavailable and #case.checks == 1 then return nil, nil end
    if case.check == "deaf" then now = now + 20.5; return false, list_wanted and {} or nil end
    if case.check == "unknown" then return nil, list end
    if case.check == "slow" then now = now + 16; return true, list end
    if case.check == "out of range" then now = now + (list_wanted and 20.5 or 1); return true, list end
    now = now + 1
    return true, list
end
local QuietWifi = {}
setfenv(assert(loadstring(extract(quiet, "\nfunction QuietWifi:connect%(", "QuietWifi:connect"), "=koboquietwifi.lua connect")),
    setmetatable({
        QuietWifi = QuietWifi,
        JOIN_WAIT = JOIN_WAIT,
        ffiutil = { usleep = function(us) now = now + us / 1000000 end },
        time = { monotonic = function() return now end, s = function(seconds) return seconds end },
        logger = { info = function() end, warn = function() end, dbg = function() end },
    }, { __index = _G }))()
local records
local quiet_wifi = setmetatable({ manager = Network, enable_radio = function() return true end,
    recordDeafRadio = function() records = records + 1 end }, { __index = QuietWifi })

local NATIVE = { { id = "0", ["ssid"] = "home", flags = "" } }
local KOREADER = { home = { password = "x" } }
local function run(label, setup, background)
    case = { saved = {}, configured = {}, checks = {}, tried = {}, koreader_scans = 0 }
    for key, value in pairs(setup) do case[key] = value end
    now, records = 0, 0
    local ok, empty = quiet_wifi:connect(not background, setup.real_wake)
    print(string.format("%s: result=%s, records=%d, checks=%d, KOReader scans=%d, %.2f s", label, tostring(ok),
        records, #case.checks, case.koreader_scans, now))
    return ok, empty
end

-- 1. The 2026-12-11 case.
local ok = run("deaf after a wake", { configured = NATIVE, check = "deaf" })
check(not ok and records == 1 and case.checks[1] == false,
    "deaf radio, Kobo Home's network saved: the fault is recorded")
check(now <= 21, "recorded when KOReader's scan has ended, with no wait after it")

-- 2. Out of range: the radio hears, nothing joins.
ok = run("out of range", { configured = NATIVE, check = "out of range" })
check(not ok and records == 0 and #case.checks == 1, "out of range: one scan check, no record")
check(now >= 15 and now < 15.5, "out of range, Kobo Home's network: the 15 s wait as before")

-- 3. KOReader's saved network and a deaf radio (11.5 Y4): one scan, recorded at its end.
ok = run("deaf, KOReader's network", { saved = KOREADER, list = {}, check = "deaf" })
check(not ok and records == 1 and case.checks[1] == true and case.koreader_scans == 0 and now <= 21,
    "KOReader's network, deaf radio: recorded at the end of its one scan, no second scan")

-- 4. KOReader's network, the radio hears: that scan serves the join too.
ok = run("koreader heard", { saved = KOREADER, configured = NATIVE,
    list = { { ["ssid"] = "other", signal_quality = 50 } }, check = "works" })
check(not ok and records == 0 and #case.checks == 1 and case.koreader_scans == 0,
    "KOReader's network, the radio hears: one scan for the check and the join, no record")
ok = run("koreader out of range", { saved = KOREADER, configured = NATIVE,
    list = { { ["ssid"] = "other", signal_quality = 50 } }, check = "out of range" })
check(not ok and records == 0 and case.koreader_scans == 0 and now < 21,
    "KOReader's network, both out of range: one 20 s scan, not two (about 20 s, not 40)")

-- 5. Already associated or joining; nothing saved anywhere.
ok = run("associated", { configured = NATIVE, associated = true, check = "deaf" })
check(ok and records == 0 and #case.checks == 0, "already associated: no scan check")
ok = run("joining", { configured = NATIVE, joining = true, check = "deaf" })
check(not ok and records == 0 and #case.checks == 0, "joining a network already: no scan check")
ok = run("nothing saved", { check = "deaf" })
check(not ok and records == 0 and #case.checks == 0, "nothing saved anywhere: no scan check")

-- 6. wpa_supplicant can't be asked, or the radio answered without proof (Y2): no record.
ok = run("unknown", { configured = NATIVE, check = "unknown" })
check(not ok and records == 0 and now >= 15, "the check can't decide: no record, the wait as before")
ok = run("unknown, KOReader's network", { saved = KOREADER, list = {}, check = "unknown" })
check(not ok and records == 0 and case.koreader_scans == 0, "the check can't decide, KOReader's network: no record")

-- 7. The network joins during the check.
ok = run("joins", { configured = NATIVE, check = "works", joins_at = 0.5 })
check(ok and records == 0, "joins while the check runs: connected, no record")

-- 8. Background work, e.g. a sync at lock while the user's Wi-Fi is Off (11.5 Y3).
ok = run("background, deaf", { configured = NATIVE, check = "deaf" }, true)
check(not ok and records == 0 and #case.checks == 0, "background work: no scan check, no record")
ok = run("background, KOReader's network", { saved = KOREADER, list = {}, check = "deaf" }, true)
check(not ok and records == 0 and #case.checks == 0 and case.koreader_scans == 1,
    "background work, KOReader's network: no scan check, KOReader's scan as before")

local home_network, strong_network, weak_network, unknown_network = "home", "strong", "weak", "unknown"

-- 9. A slow radio that works (11.5 Y8): its scan finishes at 16 s, past the join wait.
ok = run("slow", { configured = NATIVE, check = "slow" })
check(records == 0 and #case.checks == 1, "a scan finishing at 16 s: no record")
ok = run("slow, KOReader's network", { saved = KOREADER, list = {}, check = "slow" })
check(records == 0 and case.koreader_scans == 0, "a scan finishing at 16 s, KOReader's network: no record")
ok = run("slow join", { configured = NATIVE, check = "slow", joins_at = 18 })
check(ok and records == 0 and #case.checks == 1 and now == 18, "Kobo Home joins just after the slow scan")
ok = run("slow join with list", { configured = NATIVE, saved = KOREADER, list = { { ssid = home_network } },
    check = "slow", joins_at = 18 })
check(ok and records == 0 and #case.checks == 1, "the scan lists Kobo Home's network and it joins shortly after")
ok = run("late association", { configured = NATIVE, check = "deaf", joins_at = 20.5 })
check(ok and records == 0, "an association at the end of an unfinished scan prevents a false fault")
ok = run("late join", { configured = NATIVE, check = "deaf", joining_at = 20, joins_at = 21 })
check(ok and records == 0, "a join already in progress at the end of an unfinished scan gets time to finish")

-- 10. Only an unavailable scan gets another chance. A normal empty result is final.
local networks = {
    { ssid = weak_network, password = "x", signal_quality = 10 },
    { ssid = strong_network, password = "x", signal_quality = 90 },
    { ssid = strong_network, password = "x", signal_quality = 85 },
    { ssid = unknown_network, signal_quality = 80 },
    { ssid = home_network, password = "x", signal_quality = 65 },
}
ok = run("unavailable once", { saved = KOREADER, unavailable = true, list = networks, accept = "strong" })
check(ok and records == 0 and #case.checks == 2 and #case.tried == 1, "a second scan can recover an unavailable list")
ok = run("still unavailable", { saved = KOREADER, check = "unknown" })
check(not ok and records == 0 and #case.checks == 2, "one retry only and no fault for unavailable scans")
ok = run("normal empty scan", { saved = KOREADER, list = {} })
check(not ok and records == 0 and #case.checks == 1, "no retry or fault for a completed empty scan")
local _, empty = run("wake with no reception", { configured = NATIVE, list = {}, real_wake = true })
check(empty and records == 0 and case.checks[1], "completed empty wake scan requests recovery without a fault")
_, empty = run("wake away from home", { configured = NATIVE, list = networks, real_wake = true })
check(not empty and records == 0, "other networks nearby rule out a shared radio retry")
_, empty = run("wake joining late", { configured = NATIVE, list = {}, real_wake = true, joining_at = 14 })
check(not empty and records == 0, "a pending association rules out a shared radio retry")

-- 11. A single fallback, with no new scan and no duplicate network.
ok = run("fallback", { saved = KOREADER, list = networks, accept = "home" })
check(ok and table.concat(case.tried, ",") == "strong,home" and #case.checks == 1,
    "after authentication fails, try the strongest other saved network")
ok = run("fallback fails", { saved = KOREADER, list = networks, accept = "weak" })
check(not ok and #case.tried == 2 and records == 0, "two failed authentications stop without a fault")
ok = run("background", { saved = KOREADER, list = networks, accept = "home" }, true)
check(not ok and #case.tried == 1 and #case.checks == 0, "sleep sync keeps its original single attempt")

os.exit(failures == 0 and 0 or 1)
