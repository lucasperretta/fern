-- run-host:
-- covers: forks/audiobook.koplugin/airpodsstate.lua forks/audiobook.koplugin/btmanager.lua
-- tier: read-along
-- rounds: checkout installed
-- Automatic reconnect leaves saved AirPods alone while another device uses them: what their advertisements say
-- (airpodsstate.lua), when btmanager.lua listens for them, and the real shell job with stand-ins for btmon and
-- bluetoothctl. This proves the decisions and the cleanup, not the radio.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
T.use("dialogs").plain()
local Children = T.use("children")
local ffi = require("ffi")
local C = ffi.C
local root = T.plugin() .. "/"
local warnings = {}
require("logger").warn = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
    warnings[#warnings + 1] = table.concat(parts, " ")
end

local queue, started = k.ui.manager._task_queue, k.clock
local function now() return (k.clock - started) / 1000000 end
-- The next task, taken off the queue, with the clock at its time.
local function nextTask()
    local task = table.remove(queue)
    k.clock = math.max(k.clock, task.time)
    return task
end

local AirPods = dofile(root .. "airpodsstate.lua")
local real_execute = os.execute
local scratch = T.folder()
AirPods.TMP_PREFIX = scratch .. "/fern-airpods-"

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

eq(AirPods.appleModel('   variant       string "bluetooth:v004Cp202Dd242F"\n'), MAX,
    "the model is the product of Apple's Modalias")
eq(AirPods.appleModel("bluetooth:v004cp2027d0001"), 0x2027, "in small letters too")
eq(AirPods.appleModel('variant string "bluetooth:v0A12p0001d0001"'), nil, "not Apple")
eq(AirPods.appleModel('variant string "usb:v004Cp202Dd242F"'), nil, "USB vendor source")
check(AirPods.appleModel("UnknownProperty") == nil and AirPods.appleModel(nil) == nil, "no answer names no model")
eq(AirPods.connectionState(max(0x09), MAX), 0x09, "the state is the ninth byte")
eq(AirPods.connectionState(max(0x09), 0x2027), nil, "another model")
eq(AirPods.connectionState("012d20", MAX), nil, "too short")
eq(AirPods.connectionState("022d200b9988000009", MAX), nil, "not the 0x01 prefix")

local function parse(...) return (AirPods.parse(table.concat({ ... }, "\n"), MAX)) end
eq(parse(advert(max(0x00))), "free", "0x00 is free")
eq(parse(advert(max(0x04))), "free", "idle elsewhere is takeable")
for _, busy in ipairs({ 0x05, 0x06, 0x07, 0x09 }) do eq(parse(advert(max(busy))), "busy",
    ("state 0x%02x is in use"):format(busy)) end
eq(parse(advert(pro(0x00))), nil, "AirPods Pro free says nothing about the Max")
eq(parse(advert(max(0x00), "Microsoft (6)")), nil, "only Apple's company data")
eq(parse(advert(max(0x09)), advert(max(0x00))), "free", "any takeable same-model ad wins")
eq(parse(advert(max(0x09)), advert(max(0x05)), advert(pro(0x00))), "busy", "all heard in use")
check(parse("") == nil and parse("garbage\n  Data: 012d20") == nil, "nothing heard says nothing")
-- Type 7 must be the TLV right above the Data line, inside the Apple block.
eq(parse(table.concat({
    "        Company: Apple, Inc. (76)",
    "          Type: Unknown (16)",
    "          Data: " .. max(0x00),
    "        RSSI: -61 dBm (0xc3)",
    "          Data: " .. max(0x00),
}, "\n")), nil, "other TLV types and lines outside the block are ignored")

-- ---- Gate in btmanager (simulated job) ---------------------------------------
local bt = dofile(root .. "btmanager.lua")
T.upvalue(bt.powerOn, "bt_stack", "bluez")
-- The same module instance btmanager loads.
T.upvalue(bt.cancelReadAlongBluetooth, "airpods_state", AirPods)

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
function bt:readAlongPulseSink() return now() >= (config.audio_at or math.huge) end

os.execute = function(cmd)
    if cmd == "test -c /dev/wmtBluetooth" then return 0 end
    if cmd:find("^sh %-c '") then
        jobs[#jobs + 1] = { cmd = cmd, at = now() }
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
        sends[#sends + 1] = now()
        config.audio_at = config.audio_at or now() + 2
        response = "__EXIT:0"
    elseif cmd:find(".ConnectProfile ", 1, true) then
        profiles[#profiles + 1] = now()
        config.audio_at = config.audio_at or now() + 2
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

local write, exists = Children.write, Children.exists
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
    if config.log and now() >= job.at + (config.log_at or 1) then write(files.log, config.log) end
    local stopped = false
    for _, k in ipairs(kills) do if k == "kill -TERM 102 2>/dev/null" then stopped = true end end
    if config.done_at and now() >= job.at + config.done_at or stopped then write(files.done, "") end
end

local function run(name, options)
    config, sends, profiles, jobs, kills, modalias_queries = options, {}, {}, {}, {}, 0
    k.ui.reset()
    started, warnings = k.clock, {}
    local result, reason, in_use
    local function done(ok, why, busy) result, reason, in_use = ok, why, busy end
    local manual = options.manual and { address = saved, action = 5 } or nil
    check(bt:restoreReadAlongBluetooth(plugin, done, manual, not manual, options.explicit), name .. ": the request starts")
    local steps = 0
    while #queue > 0 do
        steps = steps + 1
        assert(steps < 200, "runaway schedule")
        local task = nextTask()
        simulate(bt._restore_request)
        if options.during and now() >= options.during.at and not options.during.done then
            options.during.done = true
            options.during.run()
        end
        task.action()
    end
    eq(#leftovers(), 0, name .. ": files left: " .. table.concat(leftovers(), " "))
    return { ok = result, reason = reason, in_use = in_use, sends = sends, profiles = profiles,
        jobs = #jobs, kills = kills, modalias = modalias_queries }
end

local APPLE = 'variant string "bluetooth:v004Cp202Dd242F"\n__EXIT:0'
local OTHER = 'variant string "bluetooth:v0A12p0001d0001"\n__EXIT:0'

-- Free: one listen, stops early on the free ad, then the ordinary Connect.
for _, state in ipairs({ 0x00, 0x04 }) do
    local r = run("free", { modalias = APPLE, log = advert(max(state)), done_at = 3.2 })
    check(r.ok == true and not r.in_use and r.jobs == 1 and #r.sends == 1 and #r.profiles == 0,
        ("state 0x%02x: one listen, one Connect"):format(state))
    eq(r.kills[1], "kill -TERM 102 2>/dev/null", "the scan stops early on a takeable ad")
    check(r.sends[1] < 3, "Connect follows the early stop")
end

-- In use: no Connect, quiet failure flagged in use, one log line.
for _, state in ipairs({ 0x05, 0x06, 0x09 }) do
    local r = run("busy", { modalias = APPLE, log = advert(max(state)), done_at = 3.2 })
    check(r.ok == false and r.in_use == true and r.reason == nil,
        ("state 0x%02x: in use, with no reason to show"):format(state))
    check(r.jobs == 1 and #r.sends == 0 and #r.profiles == 0 and #r.kills == 0,
        ("state 0x%02x: one listen, nothing sent"):format(state))
    local lines = 0
    for _, w in ipairs(warnings) do
        if w:find("in use on another device", 1, true) then lines = lines + 1 end
        check(not w:find("BTManager: reconnect:", 1, true), "no failure message")
        check(not w:find("AA:BB", 1, true), "no address in the log")
    end
    eq(lines, 1, "one line in the log")
    check(bt._restore_request == nil and bt._airpods_busy_addr == saved,
        "the request is over, and the pair is remembered as in use")
end

-- Mixed same-model ads: any takeable one connects.
local r = run("mixed", { modalias = APPLE, log = advert(max(0x09)) .. "\n" .. advert(max(0x00)), done_at = 3.2 })
check(r.ok == true and #r.sends == 1, "one takeable advertisement is enough")
eq(bt._airpods_busy_addr, nil, "successful reconnect clears the earlier decision")

-- Nothing heard, no job, a job that never finishes: today's behavior.
r = run("unknown", { modalias = APPLE, log = advert(pro(0x09)), done_at = 3.2 })
check(r.ok == true and #r.sends == 1 and r.sends[1] >= 3, "Connect after the full listen")
r = run("no job", { modalias = APPLE, job_fails = true })
check(r.ok == true and r.jobs == 1 and #r.sends == 1 and r.sends[1] < 0.5,
    "a job that does not start: Connect at once")
r = run("stuck", { modalias = APPLE })
check(r.ok == true and #r.sends == 1, "hard timeout reconnects")
eq(r.kills[#r.kills], "kill -KILL 100 101 102 2>/dev/null", "a stuck job is killed")
check(r.sends[1] <= AirPods.MAX_POLLS * AirPods.POLL_SECONDS + AirPods.SETTLE_SECONDS + 0.2,
    "the hard limit is the plugin's number of looks")

-- The listen does not shorten the 14 s connection deadline.
r = run("deadline", { modalias = APPLE, log = "", done_at = 3.2, audio_at = math.huge })
check(r.ok == false and not r.in_use and #r.sends == 1 and now() >= 14 + 3,
    "the 14 s for the connection start after the listen")

-- Non-Apple, explicit Play and explicit Connect: no listen at all.
r = run("other", { modalias = OTHER })
check(r.ok == true and r.jobs == 0 and r.modalias == 1 and #r.sends == 1 and r.sends[1] < 0.5,
    "another maker: one question, no listen, Connect at once")
r = run("no modalias", {})
check(r.ok == true and r.jobs == 0 and #r.sends == 1 and r.sends[1] < 0.5, "no Modalias: no listen, Connect at once")
r = run("play", { modalias = APPLE, explicit = true, log = advert(max(0x09)), done_at = 3.2 })
check(r.ok == true and r.jobs == 0 and r.modalias == 0 and #r.sends == 1, "Play: no question, no listen, one Connect")
r = run("connect", { modalias = APPLE, manual = true, log = advert(max(0x09)), done_at = 3.2 })
check(r.ok == true and r.jobs == 0 and r.modalias == 0 and #r.sends + #r.profiles == 1,
    "Connect: no question, no listen, one request")

-- Play or Connect joining a listen: stop it, take the headphones.
for _, how in ipairs({ "play", "connect" }) do
    r = run("join " .. how, { modalias = APPLE, log = advert(max(0x09)), done_at = 3.2, during = { at = 1, run = function()
        if how == "play" then
            check(bt:restoreReadAlongBluetooth(plugin, nil, nil, true, true), "Play joins the request")
        else
            check(bt:restoreReadAlongBluetooth(plugin, nil, { address = saved, action = 5 }), "Connect joins the request")
        end
    end } })
    check(r.ok == true and not r.in_use and #r.sends + #r.profiles == 1, how .. " takes the headphones: one request")
    eq(r.kills[1], "kill -TERM 100 101 102 2>/dev/null", how .. ": the job is stopped")
end

-- Play right after a busy result (before the request resumes) still takes them.
r = run("play after busy", { modalias = APPLE, log = advert(max(0x09)), done_at = 3.2, during = { at = 3.6, run = function()
    check(bt:restoreReadAlongBluetooth(plugin, nil, nil, true, true), "Play joins the request")
end } })
check(r.ok == true and not r.in_use and #r.sends == 1, "Play after a busy result connects")

-- Cancel during the listen (sleep, Bluetooth off, a newer request).
r = run("cancel", { modalias = APPLE, log = advert(max(0x00)), done_at = 3.2, during = { at = 0.5, run = function()
    bt:cancelReadAlongBluetooth()
end } })
check(r.ok == nil and #r.sends == 0 and r.kills[1] == "kill -TERM 100 101 102 2>/dev/null",
    "canceled: the job is stopped, nothing is sent, nobody is called")

os.execute = real_execute

-- ---- The real shell job ------------------------------------------------------
-- Stand-ins: btmon prints the fixture and waits; bluetoothctl waits thirty times
-- its --timeout. Only a signal from the job ends them within this test: the
-- clock here is virtual, and goes on while the job listens.
local bin = scratch .. "/bin"
real_execute("mkdir -p '" .. bin .. "'")
write(scratch .. "/fixture.txt", advert(max(0x00)) .. "\n")
write(bin .. "/btmon", "#!/bin/sh\ncat '" .. scratch .. "/fixture.txt'\nexec sleep 90\n")
write(bin .. "/bluetoothctl", "#!/bin/sh\nexec sleep $(($2 * 30))\n")
real_execute("chmod +x '" .. bin .. "/btmon' '" .. bin .. "/bluetoothctl'")
local alive = Children.alive
-- The job is done, or it listens: its PIDs and the advertisement are written
-- and its scan runs. While it starts or stops, the clock stands still, so the
-- number of polls it gets does not depend on how busy the computer is.
local stopping -- the plugin ended the scan, so only the job's own end counts
local function atRest(files)
    if exists(files.done) then return true end
    if stopping then return false end
    local scan = (Children.read(files.pid) or ""):match("^%d+ %d+ (%d+)\n")
    return scan ~= nil and (Children.read(files.log) or ""):find("RSSI", 1, true) ~= nil and alive(scan)
end
local waitFor = Children.wait

local job_pids -- of a job that may still run when a check fails
local job_group -- the job's process group, until nothing runs in it: the number may be another's after that
T.atexit(function() if job_pids then real_execute("kill -9 " .. job_pids .. " 2>/dev/null") end end)
local function realListen(path_dir, cancel_after)
    os.execute = function(cmd)
        if cmd:find("^sh %-c '") then
            cmd = "PATH='" .. path_dir .. "' " .. cmd
            -- In a group of its own: the runner takes no result while others of this test's group run.
            job_group = Children.start(function()
                C.setpgid(0, 0)
                C.execl("/bin/sh", "sh", "-c", cmd, ffi.cast("char *", nil))
            end)
            C.waitpid(job_group, nil, 0)
            return 0
        elseif cmd:find("^kill ") then
            stopping = true
        end
        return real_execute(cmd)
    end
    k.ui.reset()
    started, stopping = k.clock, false
    local result, called = nil, false
    local handle = assert(AirPods.listen(MAX, function(state) result, called = state, true end))
    local pids, listened
    while #queue > 0 and not called do
        -- Once the job has listened, only its stop can take it out of rest.
        local rests = waitFor(listened and 2 or 15, function() return atRest(handle.files) end)
        pids = Children.read(handle.files.pid) or pids
        job_pids = pids and pids:gsub("[^%d ]", "")
        check(rests, listened and "real job: stopped early, but its end took over 2 s" or "real listen ran too long")
        listened = true
        local task = nextTask()
        if cancel_after and now() >= cancel_after then handle.stop(false); break end
        task.action()
    end
    os.execute = real_execute
    return result, called, pids, handle.files
end

local function settled(pids)
    local all = waitFor(2, function()
        for pid in (pids or ""):gmatch("%d+") do if alive(pid) then return false end end
        return Children.groupGone(job_group) -- and the end of the test signals it no more
    end)
    if all then job_pids, job_group = nil, nil end
    return all
end
local function gone(files)
    return waitFor(2, function()
        for _, path in pairs(files) do if exists(path) then return false end end
        return true
    end)
end

local sys_path = bin .. ":/usr/bin:/bin"
local state, called, pids, files = realListen(sys_path)
check(called and state == "free", "real job: free heard")
check(now() < AirPods.LISTEN_SECONDS, "real job: stopped early")
check(pids and pids:match("^%d+ %d+ %d+"), "real job wrote its PIDs")
check(settled(pids), "real job: every process gone")
check(gone(files), "real job: every file removed")

state, called, pids, files = realListen(sys_path, 0.5)
check(not called, "canceled: no callback")
check(settled(pids), "canceled: every process gone")
check(gone(files), "canceled: every file removed")

local nobin = scratch .. "/empty"
real_execute("mkdir -p '" .. nobin .. "'")
-- The clock here stands still while the job works, so the wait is taken from the computer's.
local took = Children.quickest(1, function()
    local start = Children.wall()
    state, called, pids, files = realListen(nobin .. ":/usr/bin:/bin")
    local seconds = Children.wall() - start
    check(called and state == nil and now() <= 1, "no btmon: unknown")
    check(settled(pids), "no btmon: every process gone")
    check(gone(files), "no btmon: every file removed")
    return seconds
end)
check(took < 1, ("no btmon: unknown at once, took %.2f s"):format(took))
T.finish()
