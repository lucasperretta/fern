--[[--
Whether the saved AirPods are in use on another device.

An automatic reconnect (Fern opening, the Kobo waking, Bluetooth turned on)
must not take AirPods that are playing or on a call with another device. AirPods
broadcast Apple's Proximity Pairing message (manufacturer 0x004C, type 0x07) in
LE advertisements. Its payload, as btmon prints it without the type and length
bytes, is: [0] 0x01, [1..2] model (little-endian), [3] status, [4..5] battery,
[6] lid, [7] color, [8] connection state.

Connection state 0x00 (free) and 0x04 (connected elsewhere but idle) are
takeable; every other value (0x05 music, 0x06 call, 0x07 ringing, 0x09 seen
while playing on AirPods Max) is in use. The advertisement uses a rotating
random address, so the saved headset is recognized by model: its classic BlueZ
Modalias vendor must be Apple (bluetooth:v004C) and the advertised model must
equal its product ID.

Several advertisements of that model (for example a neighbor's pair): takeable
if any of them is takeable; in use only if every one heard is in use. Nothing
heard, no scan, or any error: unknown, and the caller reconnects as before.

The listen runs btmon and an LE scan as one background shell job for at most
LISTEN_SECONDS, polled with UIManager:scheduleIn so the UI never blocks. It
stops early once a takeable advertisement is seen. Every process it starts and
every file it writes are removed when it ends or is canceled.

@module airpodsstate
--]]

local logger = require("logger")

local M = {
    LISTEN_SECONDS = 3,
    POLL_SECONDS = 0.5,
    SETTLE_SECONDS = 1, -- after the listen, before the Connect
    -- Hard bound on the whole listen, scan stop included.
    MAX_POLLS = 12,
    TMP_PREFIX = "/tmp/fern-airpods-",
}

local APPLE_COMPANY = 76
local PROXIMITY_PAIRING = 7
local TAKEABLE = { [0x00] = true, [0x04] = true }

--- Apple product ID from a BlueZ Modalias reply, or nil for any other headset.
-- Accepts the raw D-Bus reply (`variant string "bluetooth:v004Cp202Dd242F"`).
function M.appleModel(modalias)
    if type(modalias) ~= "string" then return nil end
    local product = modalias:lower():match("bluetooth:v004cp(%x%x%x%x)d")
    return product and tonumber(product, 16) or nil
end

--- Connection state byte of one type-0x07 payload for this model, or nil.
function M.connectionState(hex, model)
    if type(hex) ~= "string" or #hex < 18 or not hex:match("^%x+$") then return nil end
    local function byte(i) return tonumber(hex:sub(2 * i + 1, 2 * i + 2), 16) end
    if byte(0) ~= 0x01 or byte(1) + byte(2) * 256 ~= model then return nil end
    return byte(8)
end

--- Decide from btmon text: "free" (takeable), "busy" (in use) or nil (unknown).
-- @treturn string|nil state
-- @treturn int takeable advertisements heard
-- @treturn int in-use advertisements heard
function M.parse(text, model)
    local takeable, in_use = 0, 0
    local apple_indent, kind
    for line in (text or ""):gmatch("[^\r\n]+") do
        local indent = #line:match("^%s*")
        local company = line:match("^%s*Company:.-%((%d+)%)%s*$")
        if company then
            apple_indent = tonumber(company) == APPLE_COMPANY and indent or nil
            kind = nil
        elseif apple_indent and indent <= apple_indent then
            apple_indent, kind = nil, nil
        elseif apple_indent then
            local t = line:match("^%s*Type:.-%((%d+)%)%s*$")
            if t then
                kind = tonumber(t)
            else
                local hex = line:match("^%s*Data:%s*(%x+)%s*$")
                if hex and kind == PROXIMITY_PAIRING then
                    local state = M.connectionState(hex, model)
                    if state then
                        if TAKEABLE[state] then takeable = takeable + 1 else in_use = in_use + 1 end
                    end
                end
                kind = nil
            end
        end
    end
    if takeable > 0 then return "free", takeable, in_use end
    if in_use > 0 then return "busy", takeable, in_use end
    return nil, takeable, in_use
end

local function readFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local text = f:read("*a")
    f:close()
    return text
end

local function exists(path)
    local f = io.open(path, "r")
    if f then f:close() end
    return f ~= nil
end

local counter = 0

--- Listen for the model's advertisements in the background.
-- on_done(state) runs once with "free", "busy" or nil, unless stopped
-- with stop(false).
-- @treturn table|nil handle with stop(resume); nil if nothing could start
function M.listen(model, on_done)
    local UIManager = require("ui/uimanager")
    counter = counter + 1
    local base = M.TMP_PREFIX .. tostring(os.time()) .. "-" .. counter
    local files = { run = base .. ".run", log = base .. ".log", pid = base .. ".pid", done = base .. ".done" }
    local marker = io.open(files.run, "w")
    if not marker then return nil end
    marker:close()
    -- BusyBox shell: no timeout(1), no head -N. bluetoothctl ends the scan by itself
    -- after LISTEN_SECONDS; the job then stops btmon (SIGTERM flushes its output).
    -- With the run marker gone (canceled), the job removes its own files.
    local script = table.concat({
        "cd / || exit 0",
        "[ -f RUN ] || exit 0",
        "command -v btmon >/dev/null 2>&1 && command -v bluetoothctl >/dev/null 2>&1 || { [ -f RUN ] && : >DONE; exit 0; }",
        "btmon >LOG 2>/dev/null </dev/null & m=$!",
        "bluetoothctl --timeout SECS scan le >/dev/null 2>&1 </dev/null & s=$!",
        "echo \"$$ $m $s\" >PID",
        "wait $s",
        "kill -TERM $m 2>/dev/null",
        "wait $m",
        "if [ -f RUN ]; then : >DONE; else rm -f LOG PID DONE; fi",
    }, "\n")
    script = script:gsub("RUN", files.run):gsub("LOG", files.log):gsub("PID", files.pid)
        :gsub("DONE", files.done):gsub("SECS", tostring(M.LISTEN_SECONDS))
    local started = os.execute("sh -c '" .. script .. "' </dev/null >/dev/null 2>&1 &")
    if not (started == 0 or started == true) then
        os.remove(files.run)
        return nil
    end

    local handle, finished, polls, stopping = {}, false, 0, false
    local function pids()
        local line = readFile(files.pid) or ""
        local a, b, c = line:match("^(%d+) (%d+) (%d+)")
        return a and { a, b, c } or nil
    end
    -- Signal only a job that has not finished: its PIDs are still its own.
    -- Without all three PIDs, kill nothing; the job ends by itself within
    -- LISTEN_SECONDS and removes its files once the run marker is gone.
    local function cleanup(signal)
        os.remove(files.run)
        if signal and not exists(files.done) then
            local list = pids()
            if list then os.execute("kill -" .. signal .. " " .. table.concat(list, " ") .. " 2>/dev/null") end
        end
        os.remove(files.log)
        os.remove(files.pid)
        os.remove(files.done)
    end
    local function finish(state, signal, takeable, in_use)
        if finished then return end
        finished = true
        cleanup(signal)
        if state == "busy" then
            logger.warn("AirPodsState: saved AirPods in use on another device; automatic reconnect skipped")
        else
            logger.warn(string.format("AirPodsState: listen %s (%d takeable, %d in use)",
                state or "unknown", takeable or 0, in_use or 0))
        end
        on_done(state)
    end
    local function poll()
        if finished then return end
        polls = polls + 1
        local done = exists(files.done)
        local state, takeable, in_use = M.parse(readFile(files.log), model)
        if done then return finish(state, nil, takeable, in_use) end
        if polls >= M.MAX_POLLS then return finish(state, "KILL", takeable, in_use) end
        if state == "free" and not stopping then
            -- Stop the scan early; the job then stops btmon and reports done.
            local list = pids()
            if list then
                stopping = true
                os.execute("kill -TERM " .. list[3] .. " 2>/dev/null")
            end
        end
        UIManager:scheduleIn(M.POLL_SECONDS, poll)
    end
    --- Stop now. With resume, on_done(nil) still runs (an explicit request took over).
    function handle.stop(resume)
        if finished then return end
        finished = true
        cleanup("TERM")
        if resume then on_done(nil) end
    end
    handle.files = files
    UIManager:scheduleIn(M.POLL_SECONDS, poll)
    return handle
end

--- The reconnect gate, called before the first automatic Connect of a request.
-- @treturn string "go" (connect as before), "wait" (listening; resume() follows)
--   or "busy" (leave the headphones alone)
function M.gate(request, modalias, resume)
    local state = request.airpods
    if state == "listening" then return "wait" end
    -- An explicit Connect or Play always connects, even after a busy result.
    if request.manual or request.explicit then return "go" end
    if state == "busy" then return "busy" end
    if state then return "go" end
    local model = M.appleModel(modalias())
    if not model then
        request.airpods = "other"
        return "go"
    end
    request.airpods = "listening"
    request.listen = M.listen(model, function(result)
        request.listen = nil
        -- An explicit Connect or Play that joined meanwhile takes them anyway.
        if request.manual or request.explicit then result = nil end
        request.airpods = result or "unknown"
        -- Give BlueZ a moment to stop the LE scan before the Connect follows,
        -- so the controller isn't still busy with it.
        require("ui/uimanager"):scheduleIn(M.SETTLE_SECONDS, resume)
    end)
    if not request.listen then
        request.airpods = "unknown"
        return "go"
    end
    return "wait"
end

--- An explicit request joined: stop listening and connect at once.
function M.skip(request)
    if request and request.listen then request.listen.stop(true) end
end

--- The request was canceled: stop listening, no callback.
function M.cancel(request)
    local listen = request and request.listen
    if listen then
        request.listen = nil
        listen.stop(false)
    end
end

return M
