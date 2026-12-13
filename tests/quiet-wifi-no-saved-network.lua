-- run-host: {repo} {stock} {tmp}
-- Why a quiet connection found nothing to join (Wi-Fi logs, December 10): when Fern's scan
-- sees none of the saved networks and nothing associates, QuietWifi:connect logs one line
-- with the number of networks seen. The line carries counts only, never a network name or
-- address.
--
-- Usage: luajit tests/quiet-wifi-no-saved-network.lua <repo root> <stock KOReader tree> <tmp dir>
--
-- Builds the shipped koboquietwifi.lua (stock has none: every core patch that touches it, in
-- build-release.py order) into <tmp dir> and takes QuietWifi:connect from it verbatim. The
-- backend (scan, wpa_supplicant's network list, association, DHCP) is a stub, and the clock
-- moves only in the 250 ms waits. Expected:
--   1. KOReader has a saved network, the scan sees three others, nothing joins: one line,
--      "none of the saved networks was among the 3 networks seen", and no name or address;
--   2. the scan sees KOReader's saved network but it doesn't join: no line;
--   3. the scan sees a network saved only in wpa_supplicant's own list (also one whose name
--      that list escapes as \xNN, and one with a backslash, which it doubles) and it doesn't
--      join: no line;
--   4. the saved network joins and gets an address: no line;
--   5. the scan fails: no line (no count to give);
--   6. KOReader has no saved network, so Fern doesn't scan: no line.
local repo, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock tree"), assert(arg[3], "tmp dir")

-- Build koboquietwifi.lua from the core patches (hunk-aware filter, as in tests/run-host.sh).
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
rm -rf "$2"; mkdir -p "$2/$3"
for patch in wifi-launch-trace quiet-wake wifi-radio-fault wifi-auto-restart radio-log-autosave wifi-fixes; do
    patch_files "$1/patches/koreader-v2026.07.1-$patch.patch" "$3/koboquietwifi.lua" | (cd "$2" && patch -s -F0 -p1)
done
]==])
file:close()
assert(os.execute(string.format("bash '%s' '%s' '%s' '%s'", script, repo, build_dir, network_dir)) == 0,
    "could not build koboquietwifi.lua")
local quiet = assert(io.open(build_dir .. "/" .. network_dir .. "/koboquietwifi.lua", "rb")):read("*a")

-- Made-up names and addresses for the stand-ins; none may reach the log.
local SAVED, NATIVE, ESCAPED, BACKSLASH = "home-net", "kobo-net", "café", "back\\slash"
local OTHERS = { "cafe-wifi", "neighbour-5g", "printer-direct" }
local SECRETS = { SAVED, NATIVE, ESCAPED, "caf\\xc3\\xa9", BACKSLASH, "aa:bb:cc:dd:ee:ff" }
for _, name in ipairs(OTHERS) do SECRETS[#SECRETS + 1] = name end

-- The backend for one case.
local logs, case
local now = 0
local Network = {}
function Network:isWifiOn() return true end
function Network:getConfiguredNetworks() return case.configured end
function Network:getAllSavedNetworks() return { data = case.saved } end
function Network:getNetworkList()
    if case.scan_fails then return nil, "scan failed" end
    local list = {}
    for _, ssid in ipairs(case.in_range) do
        list[#list + 1] = { ssid = ssid, bssid = "aa:bb:cc:dd:ee:ff", signal_quality = 60,
            password = case.saved[ssid] and case.saved[ssid].password or nil }
    end
    return list
end
function Network:getCurrentNetwork() return case.associated and { ssid = case.associated } or nil end
function Network:authenticateNetwork(network)
    if case.joins then case.associated = network.ssid end
    return case.joins
end
function Network:obtainIP() return 0 end
function Network:isConnected() return case.associated ~= nil end

local function extract(source, from, label)
    local start = assert(source:find(from), label .. " not found")
    local stop = assert(source:find("\nend\n", start + 1, true), label .. " has no end")
    return source:sub(start + 1, stop + 4)
end
local QuietWifi = {}
setfenv(assert(loadstring(extract(quiet, "\nfunction QuietWifi:connect%(", "QuietWifi:connect"), "=koboquietwifi.lua connect")),
    setmetatable({
        QuietWifi = QuietWifi,
        ffiutil = { usleep = function(us) now = now + us / 1000000 end },
        time = { monotonic = function() return now end, s = function(seconds) return seconds end },
        JOIN_WAIT = tonumber(quiet:match("\nlocal JOIN_WAIT = (%d+)\n")) or 15,
        logger = { info = function(...) logs[#logs + 1] = table.concat({ ... }, " ") end,
            warn = function(...) logs[#logs + 1] = table.concat({ ... }, " ") end, dbg = function() end },
    }, { __index = _G }))()
local quiet_wifi = setmetatable({ manager = Network, enable_radio = function() return true end }, { __index = QuietWifi })

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end
local function run(label, setup)
    case = { saved = {}, configured = {}, in_range = {} }
    for key, value in pairs(setup) do case[key] = value end
    logs, now = {}, 0
    local ok = quiet_wifi:connect()
    print(string.format("%s: result=%s, log=[%s]", label, tostring(ok), table.concat(logs, " | ")))
    for _, line in ipairs(logs) do
        for _, secret in ipairs(SECRETS) do
            check(not line:find(secret, 1, true), label .. ": the log carries no name or address")
        end
    end
    return ok
end
local LINE = "Kobo Wi-Fi: none of the saved networks was among the 3 networks seen"
local saved = { [SAVED] = { password = "secret" } }

-- 1. Out of range: the scan sees three other networks.
local ok = run("out of range", { saved = saved, in_range = OTHERS })
check(not ok and #logs == 1 and logs[1] == LINE, "out of range: one line with the count")

-- 2. KOReader's saved network is in range but doesn't join.
ok = run("saved seen", { saved = saved, in_range = { OTHERS[1], SAVED } })
check(not ok and #logs == 0, "saved network seen: no line")

-- 3. A network saved only in wpa_supplicant's list is in range but doesn't join.
ok = run("native seen", { saved = saved, configured = { { id = "0", ssid = NATIVE, flags = "" } },
    in_range = { OTHERS[1], NATIVE } })
check(not ok and #logs == 0, "wpa_supplicant's saved network seen: no line")
ok = run("escaped native seen", { saved = saved, configured = { { id = "0", ["ssid"] = "caf\\xc3\\xa9", flags = "" } },
    in_range = { OTHERS[1], ESCAPED } })
check(not ok and #logs == 0, "wpa_supplicant's saved network with an escaped name seen: no line")
ok = run("backslash native seen", { saved = saved, configured = { { id = "0", ["ssid"] = "back\\\\slash", flags = "" } },
    in_range = { OTHERS[1], BACKSLASH } })
check(not ok and #logs == 0, "wpa_supplicant's saved network with a backslash in its name seen: no line")

-- 4. The saved network joins.
ok = run("joins", { saved = saved, in_range = { SAVED }, joins = true })
check(ok and #logs == 0, "connected: no line")

-- 5. The scan fails.
ok = run("scan fails", { saved = saved, scan_fails = true })
check(not ok and #logs == 0, "scan failed: no line")

-- 6. Nothing saved in KOReader: no scan, so no count.
ok = run("no scan", { configured = { { id = "0", ssid = NATIVE, flags = "" } }, in_range = OTHERS })
check(not ok and #logs == 0, "no KOReader saved network (no scan): no line")
os.exit(failures == 0 and 0 or 1)
