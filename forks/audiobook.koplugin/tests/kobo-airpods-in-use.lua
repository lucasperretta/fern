-- Automatic reconnect leaves saved AirPods alone while another device uses them.
-- Run: luajit tests/kobo-airpods-in-use.lua "$PWD"
--
-- Covers airpodsstate.lua and its gate in btmanager.lua:
--   * the btmon parser on the Proximity Pairing lines heard on the Kobo
--     (AirPods Max 0x202D, AirPods Pro 0x2027), the Modalias model match and
--     the rule for several same-model advertisements;
--   * free (0x00) and idle elsewhere (0x04): one listen, then the ordinary
--     Connect; in use (0x05, 0x09 ...): no Connect, a quiet failure flagged as
--     in use; nothing heard: Connect as before;
--   * non-Apple headsets, explicit Connect (manual) and Play (explicit) never
--     listen; an explicit request that joins a listen stops it and connects;
--   * cancel during the listen stops the job and removes its files;
--   * the real shell job with stand-in btmon and bluetoothctl: early stop on a
--     free advertisement, every process gone and every file removed, also on
--     cancel; no btmon: unknown at once.
-- Host stubs only: this proves the decisions and cleanup, not the radio.
local root = assert(arg[1]) .. "/"
package.loaded.device = { model = "Kobo_monza" }
local warnings = {}
package.loaded.logger = { warn = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    warnings[#warnings + 1] = table.concat(parts, " ")
end, dbg = function() end, info = function() end }
package.loaded.audiobook_gettext = function(s) return s end

local clock, queue = 0, {}
local UI = { scheduleIn = function(_, delay, fn)
    local event = { at = clock + delay, run = fn }
    for i, pending in ipairs(queue) do
        if pending.at > event.at then table.insert(queue, i, event); return end
    end
    queue[#queue + 1] = event
end }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/time"] = { now = function() return clock end, s = function(seconds) return seconds end }

local AirPods = dofile(root .. "airpodsstate.lua")
local real_execute = os.execute
local scratch = os.tmpname()
os.remove(scratch)
assert(real_execute("mkdir -p '" .. scratch .. "'") == 0 or true)
AirPods.TMP_PREFIX = scratch .. "/fern-airpods-"

local function pass(name) print("PASS " .. name) end

-- ---- Parser ------------------------------------------------------------------
-- btmon lines as captured on the Kobo (encrypted tail bytes are placeholders).
local function advert(hex, company)
    return table.concat({
        "> HCI Event: LE Meta Event (0x3e) plen 43                    #12 [hci0] 3.141592",
        "      LE Advertising Report (0x02)",
        "        Num reports: 1",
        "        Event type: Connectable undirected - ADV_IND (0x00)",
        "        Address type: Random (0x01)",
        "        Data length: 31",
        "        Company: " .. (company or "Apple, Inc. (76)"),
        "          Type: Unknown (7)",
        "          Data: " .. hex,
        "        RSSI: -61 dBm (0xc3)",
    }, "\n")
end
-- Data[0] 0x01, [1..2] model, [3] status, [4..5] battery, [6] lid, [7] color, [8] state.
local TAIL = "00112233445566778899aabbccddeeff"
local function max(state) return "012d200b99880000" .. ("%02x"):format(state) .. TAIL end
local function pro(state) return "0127200b99880000" .. ("%02x"):format(state) .. TAIL end
local MAX = 0x202D

assert(AirPods.appleModel('   variant       string "bluetooth:v004Cp202Dd242F"\n') == MAX)
assert(AirPods.appleModel("bluetooth:v004cp2027d0001") == 0x2027)
assert(AirPods.appleModel('variant string "bluetooth:v0A12p0001d0001"') == nil, "not Apple")
assert(AirPods.appleModel('variant string "usb:v004Cp202Dd242F"') == nil, "USB vendor source")
assert(AirPods.appleModel("UnknownProperty") == nil and AirPods.appleModel(nil) == nil)
assert(AirPods.connectionState(max(0x09), MAX) == 0x09)
assert(AirPods.connectionState(max(0x09), 0x2027) == nil, "another model")
assert(AirPods.connectionState("012d20", MAX) == nil, "too short")
assert(AirPods.connectionState("022d200b9988000009", MAX) == nil, "not the 0x01 prefix")
pass("airpodsstate: model from Modalias and the state byte")

local function parse(...) return (AirPods.parse(table.concat({ ... }, "\n"), MAX)) end
assert(parse(advert(max(0x00))) == "free")
assert(parse(advert(max(0x04))) == "free", "idle elsewhere is takeable")
for _, busy in ipairs({ 0x05, 0x06, 0x07, 0x09 }) do assert(parse(advert(max(busy))) == "busy", busy) end
assert(parse(advert(pro(0x00))) == nil, "AirPods Pro free says nothing about the Max")
assert(parse(advert(max(0x00), "Microsoft (6)")) == nil, "only Apple's company data")
assert(parse(advert(max(0x09)), advert(max(0x00))) == "free", "any takeable same-model ad wins")
assert(parse(advert(max(0x09)), advert(max(0x05)), advert(pro(0x00))) == "busy", "all heard in use")
assert(parse("") == nil and parse("garbage\n  Data: 012d20") == nil)
-- Type 7 must be the TLV right above the Data line, inside the Apple block.
assert(parse(table.concat({
    "        Company: Apple, Inc. (76)",
    "          Type: Unknown (16)",
    "          Data: " .. max(0x00),
    "        RSSI: -61 dBm (0xc3)",
    "          Data: " .. max(0x00),
}, "\n")) == nil, "other TLV types and lines outside the block are ignored")
pass("airpodsstate: btmon parser and the same-model rule")

-- ---- Gate in btmanager (simulated job) ---------------------------------------
local bt = dofile(root .. "btmanager.lua")
for i = 1, 40 do
    local key = debug.getupvalue(bt.powerOn, i)
    if key == "bt_stack" then debug.setupvalue(bt.powerOn, i, "bluez"); break end
end
-- The same module instance btmanager loads.
for i = 1, 40 do
    local key = debug.getupvalue(bt.cancelReadAlongBluetooth, i)
    if key == "airpods_state" then debug.setupvalue(bt.cancelReadAlongBluetooth, i, AirPods); break end
    assert(key, "btmanager has no AirPods gate")
end

local saved = "AA:BB:CC:DD:EE:FF"
local config, sends, profiles, jobs, kills, modalias_queries
local plugin = {}
function plugin:getSetting(key, default)
    if key == "bt_device_addr" then return saved end
    return default
end
function plugin:allowReadAlongBluetooth(action) return action == nil or action == 5 end
function bt:hasNativePulse() return true end
function bt:isPowered() return true end
function bt:readAlongPulseSink() return clock >= (config.audio_at or math.huge) end

os.execute = function(cmd)
    if cmd == "test -c /dev/wmtBluetooth" then return 0 end
    if cmd:find("^sh %-c '") then
        jobs[#jobs + 1] = { cmd = cmd, at = clock }
        return config.job_fails and 1 or 0
    end
    if cmd:find("^kill ") then
        kills[#kills + 1] = cmd
        return 0
    end
    error("unexpected command: " .. cmd)
end
io.popen = function(cmd)
    local response
    if cmd:find(".Connect ", 1, true) then
        sends[#sends + 1] = clock
        config.audio_at = config.audio_at or clock + 2
        response = "__EXIT:0"
    elseif cmd:find(".ConnectProfile ", 1, true) then
        profiles[#profiles + 1] = clock
        config.audio_at = config.audio_at or clock + 2
        response = "__EXIT:0"
    elseif cmd:find('string:"Modalias"', 1, true) then
        modalias_queries = modalias_queries + 1
        response = config.modalias or "UnknownProperty\n__EXIT:1"
    elseif cmd:find('string:"UUIDs"', 1, true) then
        response = 'string "0000110b-0000-1000-8000-00805f9b34fb"\n__EXIT:0'
    else
        assert(cmd:find('string:"Connected"', 1, true), "unexpected command: " .. cmd)
        response = "variant boolean " .. tostring(#sends + #profiles > 0) .. "\n__EXIT:0"
    end
    return { read = function() return response end, close = function() end }
end

local function write(path, text)
    local f = assert(io.open(path, "w"))
    f:write(text)
    f:close()
end
local function exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end
local function leftovers()
    local found = {}
    for _, suffix in ipairs({ "run", "log", "pid", "done" }) do
        for _, job in ipairs(jobs) do
            local base = job.cmd:match("(" .. scratch:gsub("%p", "%%%0") .. "/fern%-airpods%-[%d%-]+)%.run")
            if base and exists(base .. "." .. suffix) then found[#found + 1] = base .. "." .. suffix end
        end
    end
    return found
end

-- The simulated shell job: writes its PIDs at once, the log at log_at, and
-- reports done at done_at, or 0.2 s after its scan was stopped.
local function simulate(request)
    local listen = request and request.listen
    if not listen then return end
    local files, job = listen.files, jobs[#jobs]
    if not exists(files.run) then return end
    if not exists(files.pid) then write(files.pid, "100 101 102\n") end
    if config.log and clock >= job.at + (config.log_at or 1) then write(files.log, config.log) end
    local stopped = false
    for _, k in ipairs(kills) do if k == "kill -TERM 102 2>/dev/null" then stopped = true end end
    if config.done_at and clock >= job.at + config.done_at or stopped then write(files.done, "") end
end

local function run(name, options)
    config, sends, profiles, jobs, kills, modalias_queries = options, {}, {}, {}, {}, 0
    clock, queue, warnings = 0, {}, {}
    local result, reason, in_use
    local function done(ok, why, busy) result, reason, in_use = ok, why, busy end
    local manual = options.manual and { address = saved, action = 5 } or nil
    assert(bt:restoreReadAlongBluetooth(plugin, done, manual, not manual, options.explicit))
    local steps = 0
    while queue[1] do
        steps = steps + 1
        assert(steps < 200, "runaway schedule")
        local event = table.remove(queue, 1)
        clock = event.at
        simulate(bt._restore_request)
        if options.during and clock >= options.during.at and not options.during.done then
            options.during.done = true
            options.during.run()
        end
        event.run()
    end
    assert(#leftovers() == 0, name .. ": files left: " .. table.concat(leftovers(), " "))
    return { ok = result, reason = reason, in_use = in_use, sends = sends, profiles = profiles,
        jobs = #jobs, kills = kills, modalias = modalias_queries }
end

local APPLE = 'variant string "bluetooth:v004Cp202Dd242F"\n__EXIT:0'
local OTHER = 'variant string "bluetooth:v0A12p0001d0001"\n__EXIT:0'

-- Free: one listen, stops early on the free ad, then the ordinary Connect.
for _, state in ipairs({ 0x00, 0x04 }) do
    local r = run("free", { modalias = APPLE, log = advert(max(state)), done_at = 3.2 })
    assert(r.ok == true and not r.in_use and r.jobs == 1 and #r.sends == 1 and #r.profiles == 0, state)
    assert(r.kills[1] == "kill -TERM 102 2>/dev/null", "the scan stops early on a takeable ad")
    assert(r.sends[1] < 3, "Connect follows the early stop")
end
pass("gate: free (0x00) and idle elsewhere (0x04) connect after an early stop")

-- In use: no Connect, quiet failure flagged in use, one log line.
for _, state in ipairs({ 0x05, 0x06, 0x09 }) do
    local r = run("busy", { modalias = APPLE, log = advert(max(state)), done_at = 3.2 })
    assert(r.ok == false and r.in_use == true and r.reason == nil, state)
    assert(r.jobs == 1 and #r.sends == 0 and #r.profiles == 0 and #r.kills == 0, state)
    local lines = 0
    for _, w in ipairs(warnings) do
        if w:find("in use on another device", 1, true) then lines = lines + 1 end
        assert(not w:find("BTManager: reconnect:", 1, true), "no failure message")
        assert(not w:find("AA:BB", 1, true), "no address in the log")
    end
    assert(lines == 1)
    assert(bt._restore_request == nil and bt._airpods_busy_addr == saved)
end
pass("gate: in use elsewhere (0x05, 0x06, 0x09): no Connect, quiet, one log line")

-- Mixed same-model ads: any takeable one connects.
local r = run("mixed", { modalias = APPLE, log = advert(max(0x09)) .. "\n" .. advert(max(0x00)), done_at = 3.2 })
assert(r.ok == true and #r.sends == 1)
assert(bt._airpods_busy_addr == nil, "successful reconnect clears the earlier decision")
pass("gate: a takeable and an in-use ad of the same model connect")

-- Nothing heard, no job, a job that never finishes: today's behavior.
r = run("unknown", { modalias = APPLE, log = advert(pro(0x09)), done_at = 3.2 })
assert(r.ok == true and #r.sends == 1 and r.sends[1] >= 3, "Connect after the full listen")
r = run("no job", { modalias = APPLE, job_fails = true })
assert(r.ok == true and r.jobs == 1 and #r.sends == 1 and r.sends[1] < 0.5)
r = run("stuck", { modalias = APPLE })
assert(r.ok == true and #r.sends == 1, "hard timeout reconnects")
assert(r.kills[#r.kills] == "kill -KILL 100 101 102 2>/dev/null", "a stuck job is killed")
assert(r.sends[1] <= AirPods.MAX_POLLS * AirPods.POLL_SECONDS + AirPods.SETTLE_SECONDS + 0.2)
pass("gate: nothing heard, no job, stuck job: Connect as before")

-- The listen does not shorten the 14 s connection deadline.
r = run("deadline", { modalias = APPLE, log = "", done_at = 3.2, audio_at = math.huge })
assert(r.ok == false and not r.in_use and #r.sends == 1 and clock >= 14 + 3)
pass("gate: the connection deadline starts after the listen")

-- Non-Apple, explicit Play and explicit Connect: no listen at all.
r = run("other", { modalias = OTHER })
assert(r.ok == true and r.jobs == 0 and r.modalias == 1 and #r.sends == 1 and r.sends[1] < 0.5)
r = run("no modalias", {})
assert(r.ok == true and r.jobs == 0 and #r.sends == 1 and r.sends[1] < 0.5)
r = run("play", { modalias = APPLE, explicit = true, log = advert(max(0x09)), done_at = 3.2 })
assert(r.ok == true and r.jobs == 0 and r.modalias == 0 and #r.sends == 1)
r = run("connect", { modalias = APPLE, manual = true, log = advert(max(0x09)), done_at = 3.2 })
assert(r.ok == true and r.jobs == 0 and r.modalias == 0 and #r.sends + #r.profiles == 1)
pass("gate: non-Apple, Play and Connect never listen")

-- Play or Connect joining a listen: stop it, take the headphones.
for _, how in ipairs({ "play", "connect" }) do
    r = run("join " .. how, { modalias = APPLE, log = advert(max(0x09)), done_at = 3.2, during = { at = 1, run = function()
        if how == "play" then
            assert(bt:restoreReadAlongBluetooth(plugin, nil, nil, true, true))
        else
            assert(bt:restoreReadAlongBluetooth(plugin, nil, { address = saved, action = 5 }))
        end
    end } })
    assert(r.ok == true and not r.in_use and #r.sends + #r.profiles == 1, how)
    assert(r.kills[1] == "kill -TERM 100 101 102 2>/dev/null", how .. ": the job is stopped")
end
pass("gate: Play or Connect during the listen stops it and takes the headphones")

-- Play right after a busy result (before the request resumes) still takes them.
r = run("play after busy", { modalias = APPLE, log = advert(max(0x09)), done_at = 3.2, during = { at = 3.6, run = function()
    assert(bt:restoreReadAlongBluetooth(plugin, nil, nil, true, true))
end } })
assert(r.ok == true and not r.in_use and #r.sends == 1, "Play after a busy result connects")
pass("gate: Play just after a busy result takes the headphones")

-- Cancel during the listen (sleep, Bluetooth off, a newer request).
r = run("cancel", { modalias = APPLE, log = advert(max(0x00)), done_at = 3.2, during = { at = 0.5, run = function()
    bt:cancelReadAlongBluetooth()
end } })
assert(r.ok == nil and #r.sends == 0 and r.kills[1] == "kill -TERM 100 101 102 2>/dev/null")
pass("gate: cancel during the listen stops the job, no Connect, no callback")

os.execute = real_execute

-- ---- The real shell job ------------------------------------------------------
-- Stand-ins: btmon prints the fixture and waits; bluetoothctl waits for --timeout.
local bin = scratch .. "/bin"
real_execute("mkdir -p '" .. bin .. "'")
write(scratch .. "/fixture.txt", advert(max(0x00)) .. "\n")
write(bin .. "/btmon", "#!/bin/sh\ncat '" .. scratch .. "/fixture.txt'\nexec sleep 30\n")
write(bin .. "/bluetoothctl", "#!/bin/sh\nexec sleep \"$2\"\n")
real_execute("chmod +x '" .. bin .. "/btmon' '" .. bin .. "/bluetoothctl'")
local function sleep(seconds) real_execute("sleep " .. seconds) end
local function alive(pid) return real_execute("kill -0 " .. pid .. " 2>/dev/null") == 0 end

local function realListen(path_dir, cancel_after)
    local launches = {}
    os.execute = function(cmd)
        if cmd:find("^sh %-c '") then
            launches[#launches + 1] = cmd
            cmd = "PATH='" .. path_dir .. "' " .. cmd
        end
        return real_execute(cmd)
    end
    clock, queue = 0, {}
    local result, called = nil, false
    local handle = assert(AirPods.listen(MAX, function(state) result, called = state, true end))
    local pids
    local started = os.time()
    while queue[1] and not called do
        local event = table.remove(queue, 1)
        sleep(event.at - clock)
        clock = event.at
        local f = io.open(handle.files.pid)
        if f then pids = f:read("*a"); f:close() end
        if cancel_after and clock >= cancel_after then handle.stop(false); break end
        event.run()
        assert(os.time() - started < 15, "real listen ran too long")
    end
    os.execute = real_execute
    return result, called, pids, handle.files
end

local function settled(pids)
    for _ = 1, 20 do
        local any = false
        for pid in (pids or ""):gmatch("%d+") do if alive(pid) then any = true end end
        if not any then return true end
        sleep(0.1)
    end
    return false
end
local function gone(files)
    for _, path in pairs(files) do if exists(path) then return false end end
    return true
end

local sys_path = bin .. ":/usr/bin:/bin"
local state, called, pids, files = realListen(sys_path)
assert(called and state == "free", "real job: free heard")
assert(clock < AirPods.LISTEN_SECONDS, "real job: stopped early")
assert(pids and pids:match("^%d+ %d+ %d+"), "real job wrote its PIDs")
assert(settled(pids), "real job: every process gone")
sleep(0.3)
assert(gone(files), "real job: every file removed")
pass("real job: free ad stops the scan early, processes and files cleaned up")

state, called, pids, files = realListen(sys_path, 0.5)
assert(not called, "canceled: no callback")
assert(settled(pids), "canceled: every process gone")
sleep(0.3)
assert(gone(files), "canceled: every file removed")
pass("real job: cancel stops every process and removes every file")

local nobin = scratch .. "/empty"
real_execute("mkdir -p '" .. nobin .. "'")
state, called, pids, files = realListen(nobin .. ":/usr/bin:/bin")
assert(called and state == nil and clock <= 1, "no btmon: unknown at once")
sleep(0.3)
assert(gone(files))
pass("real job: without btmon, unknown at once")

real_execute("rm -rf '" .. scratch .. "'")
print("AirPods in use: all cases passed (host stubs only; no radio).")
