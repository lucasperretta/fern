-- Storyteller Sync's API client logs why a request failed: the HTTP status, the
-- server's error code or the network error. No line carries the server address,
-- its base path, a book id or the token, and callers get the same results as before.
-- Usage: luajit storyteller-api-logging.lua <StorytellerApi.lua with the Fern patches>
local candidate = assert(arg[1])
local loaded = package.loaded

local logged = {}
loaded["logger"] = { warn = function(...)
    local parts = {}
    for index = 1, select("#", ...) do parts[index] = tostring((select(index, ...))) end
    logged[#logged + 1] = table.concat(parts, " ")
end }
loaded["json"] = {
    encode = function() return "{}" end,
    decode = function(text)
        local code = text:match('^{"error":"([^"]*)"')
        if not code then error("not JSON") end
        return { error = code, error_description = text:match('"error_description":"([^"]*)"') }
    end,
}
loaded["ltn12"] = {
    sink = { table = function(t) return function(chunk) if chunk then t[#t + 1] = chunk end return 1 end end },
    source = { string = function(text) return function() return text end end },
}
loaded["socket"] = { skip = function(count, ...) return select(count + 1, ...) end }
loaded["socketutil"] = {
    set_timeout = function() end, reset_timeout = function() end,
    TIMEOUT_CODE = "timeout", SSL_HANDSHAKE_CODE = "wantread", SINK_TIMEOUT_CODE = "sink timeout",
}
local answer
loaded["socket.http"] = { request = function(request)
    if answer.network then return nil, answer.network end
    if answer.body then request.sink(answer.body) end
    return 1, answer.code, {}, "HTTP/1.1 " .. answer.code
end }

local Api = dofile(candidate)
local server = "https://private-host.example:8443/st-base/"
local token = "fixture-token-value"
local book = "0b1c2d3e-0000-4000-8000-123456789abc"

local function call(case, method, ...)
    answer = case
    local before = #logged
    local results = { Api[method](Api, ...) }
    return results, #logged > before and logged[#logged] or nil
end

-- Non-2xx answers keep their return values and now log status and error code.
local results, line = call({ code = 503, body = '{"error":"server_error","error_description":"private-host.example down"}' },
    "getBooks", server, token)
assert(results[1] == false and results[2] == "server_error: private-host.example down" and results[3] == 503)
assert(line == "StorytellerApi: request failed: GET /api/v2/books HTTP 503 server_error", tostring(line))
results, line = call({ code = 401, body = "Unauthorized" }, "getPosition", server, token, book)
assert(results[1] == false and results[2] == "HTTP error 401" and results[3] == 401)
assert(line == "StorytellerApi: request failed: GET /api/v2/books/<id>/positions HTTP 401 ", tostring(line))
results, line = call({ code = 409, body = '{"error":"conflict"}' }, "updatePosition", server, token, book, {}, 1)
assert(results[3] == 409 and line:find("POST /api/v2/books/<id>/positions HTTP 409 conflict", 1, true), tostring(line))
-- An error code that is not a plain token is left out.
results, line = call({ code = 500, body = '{"error":"see https://private-host.example/x"}' }, "getBooks", server, token)
assert(line == "StorytellerApi: request failed: GET /api/v2/books HTTP 500 ", tostring(line))

-- Network failures name the cause.
results, line = call({ network = "connection refused by 192.0.2.4 at https://private-host.example:8443" },
    "getBooks", server, token)
assert(results[1] == false and results[2] == "Network or server unavailable")
assert(line == "StorytellerApi: no HTTP headers: GET /api/v2/books connection refused by <address> at <url>", tostring(line))
results, line = call({ network = "timeout" }, "getBooks", server, token)
assert(results[2] == "Network timeout" and line == "StorytellerApi: request interrupted: GET /api/v2/books timeout", tostring(line))

-- Success and the device sign-in poll's "not yet" answers log nothing.
results, line = call({ code = 200, body = '{"error":""}' }, "getBooks", server, token)
assert(results[1] == true and not line)
results, line = call({ code = 400, body = '{"error":"authorization_pending"}' }, "pollDeviceToken", server, "code")
assert(results[1] == false and results[2] == "authorization_pending" and not line)
results, line = call({ code = 400, body = '{"error":"slow_down"}' }, "pollDeviceToken", server, "code")
assert(not line)
results, line = call({ code = 400, body = '{"error":"expired_token"}' }, "pollDeviceToken", server, "code")
assert(line == "StorytellerApi: request failed: POST /api/v2/device/token HTTP 400 expired_token", tostring(line))

for _, text in ipairs(logged) do
    assert(not text:find("private-host", 1, true) and not text:find("st-base", 1, true)
        and not text:find(token, 1, true) and not text:find(book, 1, true), text)
end
print("Storyteller API logging tested: HTTP status and error code, network cause, no host, path, id or token")
