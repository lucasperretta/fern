local root = assert(arg[1]) .. "/"
package.loaded.device = {model = "Kobo_monza"}
local warnings = {}
package.loaded.logger = {warn = function(message) warnings[#warnings + 1] = message end, dbg = function() end}
package.loaded.audiobook_gettext = function(s) return s end

local source_file = assert(io.open(root .. "btmanager.lua"))
-- The installed Kobo build adds a read-only Pulse snapshot on manual route failures.
local route_diagnostic = source_file:read("*a"):find("manual route failure", 1, true) ~= nil
source_file:close()
local bt = dofile(root .. "btmanager.lua")
for i = 1, 32 do
    local key = debug.getupvalue(bt.powerOn, i)
    if key == "bt_stack" then
        debug.setupvalue(bt.powerOn, i, "bluez")
        break
    end
end

local clock, scheduled, sends, profile_requests, profile_probes, disconnects, snapshots, config
package.loaded["ui/time"] = {now = function() return clock end, s = function(seconds) return seconds end}
package.loaded["ui/uimanager"] = {scheduleIn = function(_, seconds, callback)
    assert(seconds == 0.1 or seconds == 1)
    scheduled[#scheduled + 1] = {clock + seconds, callback}
end}
function bt:hasNativePulse() return true end
function bt:isPowered() return true end
function bt:readAlongPulseSink(address, exact, capture)
    assert(address == (config.other and "11:22:33:44:55:66" or "AA:BB:CC:DD:EE:FF") and exact)
    local ready = clock >= (config.audio_at or math.huge)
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

local saved = "AA:BB:CC:DD:EE:FF"
local plugin = {}
function plugin:getSetting(key, default)
    if key == "bt_device_addr" then return saved end
    if key == "bt_auto_enable_readalong" then
        if config.disabled then return false end
        return default
    end
    return default
end
function plugin:allowReadAlongBluetooth(action)
    return not config.stopped and (action == nil or action == 5)
end

os.execute = function(cmd)
    assert(cmd == "test -c /dev/wmtBluetooth")
    return 0
end
io.popen = function(cmd)
    local response
    if cmd:find(".Connect ", 1, true) then
        assert(cmd:find("--print-reply --reply-timeout=700", 1, true))
        sends[#sends + 1] = clock
        response = config.connect_reply or "__EXIT:0"
    elseif cmd:find(".ConnectProfile ", 1, true) then
        assert(cmd:find("0000110b", 1, true))
        profile_requests[#profile_requests + 1] = clock
        response = config.profile_reply or "__EXIT:0"
    elseif cmd:find(".Disconnect", 1, true) then
        assert(cmd:find("--reply-timeout=700", 1, true))
        disconnects = disconnects + 1
        response = config.disconnect_error or "__EXIT:0"
    elseif cmd:find('string:"UUIDs"', 1, true) then
        profile_probes = profile_probes + 1
        response = config.supports_a2dp and 'string "0000110b-0000-1000-8000-00805f9b34fb"\n__EXIT:0'
            or "UnknownProperty\n__EXIT:1"
    elseif cmd:find("/usr/bin/pactl --server=unix:/run/pulse/native list", 1, true) then
        -- Only the diagnostic snapshot reaches Pulse here; readAlongPulseSink is faked above.
        assert(route_diagnostic, "unexpected Pulse query: " .. cmd)
        assert(not cmd:find("short", 1, true) and cmd:find("LC_ALL=C ", 1, true), cmd)
        assert(cmd:find("timeout 1 ", 1, true) or cmd:find("signal.alarm(1)", 1, true), "unbounded: " .. cmd)
        snapshots = snapshots + 1
        response = PULSE_DETAILS
    else
        assert(cmd:find('string:"Connected"', 1, true), "unexpected command: " .. cmd)
        if clock < (config.found_at or 0) then
            response = "UnknownObject\n__EXIT:1"
        else
            response = "variant boolean " .. tostring(clock >= (config.link_at or math.huge)) .. "\n__EXIT:0"
        end
    end
    return {read = function() return response end, close = function() end}
end

local function run(options, expected, wanted_attempts, manual)
    config = options
    clock, scheduled, sends, profile_requests, profile_probes, disconnects, snapshots = 0, {}, {}, {}, 0, 0, 0
    warnings = {}
    local result, reason
    local function done(ok, details) result, reason = ok, details end
    local joined_result
    if options.join then
        assert(bt:restoreReadAlongBluetooth(plugin, function(ok) joined_result = ok end))
    end
    local address = options.other and "11:22:33:44:55:66" or saved
    assert(bt:restoreReadAlongBluetooth(plugin, done, manual and {address = address, action = 5},
        options.reconnect_saved))
    if options.other then
        assert(not bt:restoreReadAlongBluetooth(plugin))
        assert(bt._restore_request.addr == address)
    end
    if options.disable_after_join then config.disabled = true end
    local checks = 0
    while #scheduled > 0 do
        checks = checks + 1
        assert(checks <= 16, "connection request exceeded its deadline")
        local event = table.remove(scheduled, 1)
        clock = event[1]
        event[2]()
        if options.cancel and #sends + #profile_requests > 0 then
            bt:cancelReadAlongBluetooth()
        end
    end
    if options.join then assert(joined_result == expected) end
    assert(result == expected and #sends == wanted_attempts and bt._restore_request == nil)
    assert(clock <= 14.1)
    assert(#profile_requests == (options.profile and 1 or 0))
    if options.profile_after_link then assert(profile_requests[1] >= 3) end
    if options.probes ~= nil then assert(profile_probes == options.probes) end
    assert(disconnects == (options.cleanup and 1 or 0))
    -- One snapshot per failed manual request, taken before cleanup; none otherwise.
    local wanted_snapshots = (route_diagnostic and manual and expected == false) and 1 or 0
    assert(snapshots == wanted_snapshots, ("snapshots %d, wanted %d"):format(snapshots, wanted_snapshots))
    local logged = 0
    for _, message in ipairs(warnings) do
        if message:find("manual route failure", 1, true) then
            logged = logged + 1
            assert(message:find(" details_query=ok target_profile=headset target_channels=mono streams=none", 1, true),
                message)
            assert(not message:find("AA:BB", 1, true) and not message:find("AA_BB", 1, true), message)
        end
    end
    assert(logged == wanted_snapshots)
    return reason
end

run({link_at = 9, audio_at = 11, join = true, disable_after_join = true}, true, 1, true)
run({link_at = 1, audio_at = 2, other = true}, true, 1, true)
run({found_at = 4, link_at = 5, audio_at = 7, disabled = true}, true, 1, true)
assert(run({found_at = 99}, false, 0, true):find("unavailable", 1, true))
assert(run({link_at = 2, cleanup = true}, false, 1, true):find("unavailable", 1, true))
run({link_at = 0, audio_at = 5, profile = true, profile_after_link = true, probes = 0}, true, 0, true)
run({link_at = 4, audio_at = 6, supports_a2dp = true, profile = true, probes = 1}, true, 0, true)
run({link_at = 4, audio_at = 6, join = true, supports_a2dp = true, probes = 0}, true, 0)
run({link_at = 4, audio_at = 6, probes = 1}, true, 1, true)
run({link_at = 0, join = true}, false, 0)
run({cancel = true, cleanup = true}, nil, 1, true)
run({cancel = true, cleanup = true, supports_a2dp = true, profile = true}, nil, 0, true)
run({link_at = 0, profile = true, cancel = true}, nil, 0, true)
run({link_at = 0, profile = true}, false, 0, true)
local rejected = "Error org.bluez.Error.NotSupported: profile unavailable\n__EXIT:1"
run({supports_a2dp = true, profile = true, profile_reply = rejected, link_at = 4, audio_at = 6}, true, 1, true)
run({link_at = 0, profile = true, profile_reply = rejected, cancel = true}, nil, 0, true)
run({supports_a2dp = true, profile = true, profile_reply = rejected, connect_reply = rejected}, false, 1, true)
run({supports_a2dp = true, profile = true, link_at = 3, audio_at = 5,
    profile_reply = "Error org.freedesktop.DBus.Error.NoReply: timed out\n__EXIT:1"}, true, 0, true)
run({supports_a2dp = true, profile = true, cancel = true,
    profile_reply = "Error org.bluez.Error.InProgress: busy\n__EXIT:1"}, nil, 0, true)
local busy = "Error org.bluez.Error.Failed: br-connection-busy\n__EXIT:1"
run({supports_a2dp = true, profile = true, profile_reply = busy, link_at = 4, audio_at = 6}, true, 0, true)
run({supports_a2dp = true, profile = true, profile_reply = busy}, false, 0, true)
run({reconnect_saved = true, connect_reply = busy, link_at = 4, audio_at = 6, probes = 0}, true, 1)
run({reconnect_saved = true, supports_a2dp = true, link_at = 4, audio_at = 6, probes = 0}, true, 1)
for _, case in ipairs({
    {"org.bluez.Error.NotConnected", true},
    {"org.freedesktop.DBus.Error.UnknownObject", true},
    {"org.freedesktop.DBus.Error.NoReply", false},
    {"org.freedesktop.DBus.Error.ServiceUnknown", false},
}) do
    config.disconnect_error = case[1] .. "\n__EXIT:1"
    assert(bt:disconnect(saved) == case[2], case[1])
end
print("Saved reconnect, passive wait, explicit profile, bounded busy handling, and idempotent disconnect passed.")
