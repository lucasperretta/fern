-- run-host:
-- covers: forks/audiobook.koplugin/airpodsstate.lua forks/audiobook.koplugin/btmanager.lua
-- covers: tests/installed-btmanager.sh
-- tier: read-along
-- rounds: checkout installed
-- One request for the saved headphones on a Kobo Libra Colour, from the first question to its end: a link that is
-- there is waited for, the sound profile is asked for at most once, BlueZ being busy is not a failure, and after 14
-- seconds it is over.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
T.use("dialogs").plain()
local function noop() end
local warnings = {}
require("logger").warn = function(message) warnings[#warnings + 1] = message end

local function read(path)
    local file = assert(io.open(path, "rb"))
    local text = file:read("*a")
    file:close()
    return text
end
-- The btmanager.lua installed on the Kobo asks PulseAudio for a snapshot when a request made by hand fails, and
-- logs it; the checkout's does not. Which of the two this is comes from the installed file's recorded SHA-256, not
-- from what it does, so a snapshot lost in one or new in the other fails here.
local installed = require("ffi/sha2").sha256(read(T.plugin() .. "/btmanager.lua"))
    == assert(read(T.repo .. "/tests/installed-btmanager.sh"):match("\nINSTALLED_SHA256=(%x+)\n"))
local bt = dofile(T.plugin() .. "/btmanager.lua")
T.upvalue(bt.powerOn, "bt_stack", "bluez")

local SAVED, OTHER = "AA:BB:CC:DD:EE:FF", "11:22:33:44:55:66"
local started, config, sends, profile_requests, profile_probes, disconnects, snapshots
local function now() return (k.clock - started) / 1000000 end
function bt:hasNativePulse() return true end
function bt:isPowered() return true end
function bt:readAlongPulseSink(address, exact, capture)
    check(address == (config.other and OTHER or SAVED) and exact, "the sound of the requested pair alone counts")
    local ready = now() >= (config.audio_at or math.huge)
    if capture then capture.short_query, capture.short_stereo = "ok", ready or nil end
    return ready
end

-- Full `pactl list` output for a headset that linked in the call profile only.
local PULSE_DETAILS = table.concat({
    "Card #3",
    "\tName: bluez_card.AA_BB_CC_DD_EE_FF",
    "\tActive Profile: headset_head_unit",
    "Sink #7",
    "\tName: bluez_sink.AA_BB_CC_DD_EE_FF.headset_head_unit",
    "\tCard: 3",
    "\tSample Specification: s16le 1ch 8000Hz",
    "__EXIT:0",
}, "\n")

local plugin = {}
function plugin:getSetting(key, default)
    if key == "bt_device_addr" then return SAVED end
    if key == "bt_auto_enable_readalong" and config.disabled then return false end
    return default
end
function plugin:allowReadAlongBluetooth(action) return action == nil or action == 5 end

os.execute = function(cmd)
    eq(cmd, "test -c /dev/wmtBluetooth", "the only command")
    return 0
end
io.popen = function(cmd)
    local reply
    if cmd:find(".Connect ", 1, true) then
        check(cmd:find("--print-reply --reply-timeout=700", 1, true), "Connect has a time limit")
        sends[#sends + 1] = now()
        reply = config.connect_reply or "__EXIT:0"
    elseif cmd:find(".ConnectProfile ", 1, true) then
        check(cmd:find("0000110b", 1, true), "the profile asked for is stereo sound")
        profile_requests[#profile_requests + 1] = now()
        reply = config.profile_reply or "__EXIT:0"
    elseif cmd:find(".Disconnect", 1, true) then
        check(cmd:find("--reply-timeout=700", 1, true), "Disconnect has a time limit")
        disconnects = disconnects + 1
        reply = config.disconnect_error or "__EXIT:0"
    elseif cmd:find('string:"UUIDs"', 1, true) then
        profile_probes = profile_probes + 1
        reply = config.supports_a2dp and 'string "0000110b-0000-1000-8000-00805f9b34fb"\n__EXIT:0'
            or "UnknownProperty\n__EXIT:1"
    elseif cmd:find("/usr/bin/pactl --server=unix:/run/pulse/native list", 1, true) then
        -- Only the snapshot reaches PulseAudio here: readAlongPulseSink is scripted above.
        check(not cmd:find("short", 1, true) and cmd:find("LC_ALL=C ", 1, true), "the full list, in English: " .. cmd)
        check(cmd:find("timeout 1 ", 1, true) or cmd:find("signal.alarm(1)", 1, true), "unbounded: " .. cmd)
        snapshots = snapshots + 1
        reply = PULSE_DETAILS
    elseif cmd:find('string:"Connected"', 1, true) then
        if now() < (config.found_at or 0) then
            reply = "UnknownObject\n__EXIT:1"
        else
            reply = "variant boolean " .. tostring(now() >= (config.link_at or math.huge)) .. "\n__EXIT:0"
        end
    elseif cmd:find('string:"Modalias"', 1, true) then -- not AirPods, so nothing listens for them
        reply = 'variant string "bluetooth:v0075p0001d0100"\n__EXIT:0'
    else
        T.gap("unexpected command: " .. cmd)
    end
    return { read = function() return reply end, close = noop }
end

-- One request to its end. by_hand: the user asked for it. wanted.ok is what the caller hears (nil: nothing, it was
-- canceled), connects how many ordinary Connects are sent. Returns the reason given.
local queue = k.ui.manager._task_queue
local function request(what, options, by_hand, wanted)
    k.ui.reset()
    config, started = options, k.clock
    sends, profile_requests, profile_probes, disconnects, snapshots, warnings = {}, {}, 0, 0, 0, {}
    local result, reason, joined
    if options.join then
        check(bt:restoreReadAlongBluetooth(plugin, function(ok) joined = ok end), what .. ": the automatic request starts")
    end
    local address = options.other and OTHER or SAVED
    check(bt:restoreReadAlongBluetooth(plugin, function(ok, details) result, reason = ok, details end,
        by_hand and { address = address, action = 5 }, options.reconnect_saved), what .. ": the request starts")
    if options.other then
        check(not bt:restoreReadAlongBluetooth(plugin), what .. ": an automatic request does not take its place")
        eq(bt._restore_request.addr, address, what .. ": the chosen pair stays the target")
    end
    if options.disable_after_join then config.disabled = true end
    local looks = 0
    while #queue > 0 do
        looks = looks + 1
        assert(looks <= 16, "connection request exceeded its deadline")
        check(queue[1].time - k.clock == 100000 or queue[1].time - k.clock == 1000000, what .. ": the next look is 0.1 or 1 s away")
        k.clock = queue[1].time
        k.ui.tick()
        if options.cancel and #sends + #profile_requests > 0 then bt:cancelReadAlongBluetooth() end
    end
    if options.join then eq(joined, wanted.ok, what .. ": the request it joined ends the same way") end
    eq(result, wanted.ok, what .. ": the result")
    eq(#sends, wanted.connects, what .. ": ordinary Connects")
    eq(bt._restore_request, nil, what .. ": nothing is left")
    check(now() <= 14.1, what .. ": it is over after 14 s")
    eq(#profile_requests, options.profile and 1 or 0, what .. ": requests for the sound profile")
    if options.profile_after_link then
        check(profile_requests[1] and profile_requests[1] >= 3, what .. ": the link gets 3 s before the profile request")
    end
    if options.probes ~= nil then eq(profile_probes, options.probes, what .. ": questions about profiles") end
    eq(disconnects, options.cleanup and 1 or 0, what .. ": its own link is dropped again")
    -- One snapshot per failed request made by hand, taken before cleanup; none otherwise.
    local wanted_snapshots = (installed and by_hand and wanted.ok == false) and 1 or 0
    eq(snapshots, wanted_snapshots, what .. ": PulseAudio snapshots")
    local logged = 0
    for _, message in ipairs(warnings) do
        if message:find("manual route failure", 1, true) then
            logged = logged + 1
            check(message:find(" details_query=ok target_profile=headset target_channels=mono streams=none", 1, true),
                message)
            check(not message:find("AA:BB", 1, true) and not message:find("AA_BB", 1, true), message)
        end
    end
    eq(logged, wanted_snapshots, what .. ": lines in the log")
    return reason or ""
end
local rejected = "Error org.bluez.Error.NotSupported: profile unavailable\n__EXIT:1"
local busy = "Error org.bluez.Error.Failed: br-connection-busy\n__EXIT:1"
local BY_HAND, AUTOMATIC = true, false

request("by hand, joining an automatic request, automatic then off", { link_at = 9, audio_at = 11, join = true,
    disable_after_join = true }, BY_HAND, { ok = true, connects = 1 })
request("another pair", { link_at = 1, audio_at = 2, other = true }, BY_HAND, { ok = true, connects = 1 })
request("BlueZ finds the pair late, automatic off", { found_at = 4, link_at = 5, audio_at = 7, disabled = true },
    BY_HAND, { ok = true, connects = 1 })
check(request("BlueZ never finds the pair", { found_at = 99 }, BY_HAND, { ok = false, connects = 0 }):find("unavailable", 1, true),
    "a pair that is not there is unavailable")
check(request("a link without sound", { link_at = 2, cleanup = true }, BY_HAND, { ok = false, connects = 1 }):find("unavailable", 1, true),
    "so is one without sound")
request("a link that is there", { link_at = 0, audio_at = 5, profile = true, profile_after_link = true, probes = 0 },
    BY_HAND, { ok = true, connects = 0 })
request("a pair that offers stereo", { link_at = 4, audio_at = 6, supports_a2dp = true, profile = true, probes = 1 },
    BY_HAND, { ok = true, connects = 0 })
request("automatic, a pair that offers stereo", { link_at = 4, audio_at = 6, join = true, supports_a2dp = true, probes = 0 },
    AUTOMATIC, { ok = true, connects = 0 })
request("a pair that does not say", { link_at = 4, audio_at = 6, probes = 1 }, BY_HAND, { ok = true, connects = 1 })
request("automatic, a link without sound", { link_at = 0, join = true }, AUTOMATIC, { ok = false, connects = 0 })
request("canceled after Connect", { cancel = true, cleanup = true }, BY_HAND, { ok = nil, connects = 1 })
request("canceled after the profile request", { cancel = true, cleanup = true, supports_a2dp = true, profile = true },
    BY_HAND, { ok = nil, connects = 0 })
request("canceled on a link that was there", { link_at = 0, profile = true, cancel = true }, BY_HAND, { ok = nil, connects = 0 })
request("a link that was there and stays silent", { link_at = 0, profile = true }, BY_HAND, { ok = false, connects = 0 })
request("the profile refused, then an ordinary Connect", { supports_a2dp = true, profile = true, profile_reply = rejected,
    link_at = 4, audio_at = 6 }, BY_HAND, { ok = true, connects = 1 })
request("canceled after a refused profile on a link that was there", { link_at = 0, profile = true, profile_reply = rejected,
    cancel = true }, BY_HAND, { ok = nil, connects = 0 })
request("both refused", { supports_a2dp = true, profile = true, profile_reply = rejected, connect_reply = rejected },
    BY_HAND, { ok = false, connects = 1 })
request("no answer to the profile request", { supports_a2dp = true, profile = true, link_at = 3, audio_at = 5,
    profile_reply = "Error org.freedesktop.DBus.Error.NoReply: timed out\n__EXIT:1" }, BY_HAND, { ok = true, connects = 0 })
request("canceled while BlueZ works", { supports_a2dp = true, profile = true, cancel = true,
    profile_reply = "Error org.bluez.Error.InProgress: busy\n__EXIT:1" }, BY_HAND, { ok = nil, connects = 0 })
request("BlueZ busy, then the sound", { supports_a2dp = true, profile = true, profile_reply = busy, link_at = 4, audio_at = 6 },
    BY_HAND, { ok = true, connects = 0 })
request("BlueZ busy to the end", { supports_a2dp = true, profile = true, profile_reply = busy },
    BY_HAND, { ok = false, connects = 0 })
request("reconnect saved, BlueZ busy", { reconnect_saved = true, connect_reply = busy, link_at = 4, audio_at = 6, probes = 0 },
    AUTOMATIC, { ok = true, connects = 1 })
request("reconnect saved, a pair that offers stereo", { reconnect_saved = true, supports_a2dp = true, link_at = 4,
    audio_at = 6, probes = 0 }, AUTOMATIC, { ok = true, connects = 1 })

-- What asks whether saved AirPods are in use elsewhere fails: the reconnect goes on as before.
local asked = 0
T.upvalue(bt.cancelReadAlongBluetooth, "airpods_state", { gate = function() asked = asked + 1; error("boom") end, cancel = noop })
request("automatic, the AirPods question fails", { link_at = 4, audio_at = 6, reconnect_saved = true }, AUTOMATIC, { ok = true, connects = 1 })
check(asked > 0, "the AirPods question was asked")

-- A Disconnect for a pair that is gone already worked; one without an answer did not.
for _, case in ipairs({
    { "org.bluez.Error.NotConnected", true },
    { "org.freedesktop.DBus.Error.UnknownObject", true },
    { "org.freedesktop.DBus.Error.NoReply", false },
    { "org.freedesktop.DBus.Error.ServiceUnknown", false },
}) do
    config.disconnect_error = case[1] .. "\n__EXIT:1"
    eq(bt:disconnect(SAVED), case[2], case[1])
end
T.finish()
