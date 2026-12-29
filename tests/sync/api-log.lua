-- run-host:
-- covers: patches/storyteller-auto-sync-default.patch patches/storyteller-book-sync.patch
-- covers: patches/storyteller-keep-kobo-responsive-v2.patch patches/storyteller-session-fixes.patch
-- covers: patches/storyteller-suspend-sync.patch patches/storyteller-sign-in-landscape.patch
-- covers: patches/storyteller-home-sync.patch
-- covers: patches/storyteller-continuous-sync.patch
-- tier: everyday
-- Storyteller Sync's API client logs why a request failed: the HTTP status, the server's error code or the network
-- error. One line for each failure, none for a success. No line carries the server address, its base path, a book
-- id or the token, and callers get the same results as before.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader()
local check, eq = T.check, T.eq

local logged = {}
require("logger").warn = function(...)
    local parts = {}
    for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
    logged[#logged + 1] = table.concat(parts, " ")
end
T.module("socket", { skip = function(count, ...) return select(count + 1, ...) end })
T.module("socketutil", {
    set_timeout = function() end, reset_timeout = function() end,
    TIMEOUT_CODE = "timeout", SSL_HANDSHAKE_CODE = "wantread", SINK_TIMEOUT_CODE = "sink timeout",
})
local answer
T.module("socket.http", { request = function(request)
    if answer.network then return nil, answer.network end
    if answer.body then request.sink(answer.body) end
    return 1, answer.code, {}, "HTTP/1.1 " .. answer.code
end })
local Api = dofile(T.use("storyteller")({ "StorytellerApi.lua" }) .. "/StorytellerApi.lua")

local server, token = "https://private-host.example:8443/st-base/", "fixture-token-value"
local book = "0b1c2d3e-0000-4000-8000-123456789abc"
-- Calls the client with this answer waiting. Returns what the caller got, and the lines logged meanwhile.
local function call(case, method, ...)
    answer = case
    local before = #logged
    return { Api[method](Api, ...) }, table.concat(logged, "\n", before + 1)
end

-- ── The server answers with an error ────────────────────────────────────
local results, line = call({ code = 503, body = '{"error":"server_error","error_description":"private-host.example down"}' },
    "getBooks", server, token)
check(results[1] == false and results[2] == "server_error: private-host.example down" and results[3] == 503, "503: the caller gets the server's words")
eq(line, "StorytellerApi: request failed: GET /api/v2/books HTTP 503 server_error", "503: status and error code")
results, line = call({ code = 401, body = "Unauthorized" }, "getPosition", server, token, book)
check(results[1] == false and results[2] == "HTTP error 401" and results[3] == 401, "401 without JSON: the caller gets the status")
eq(line, "StorytellerApi: request failed: GET /api/v2/books/<id>/positions HTTP 401 ", "401: the book id is left out")
results, line = call({ code = 409, body = '{"error":"conflict"}' }, "updatePosition", server, token, book, {}, 1)
eq(results[3], 409, "409: the caller gets the status")
eq(line, "StorytellerApi: request failed: POST /api/v2/books/<id>/positions HTTP 409 conflict", "409: a refused write is logged once")
results, line = call({ code = 500, body = '{"error":"see https://private-host.example/x"}' }, "getBooks", server, token)
eq(results[3], 500, "500: the caller gets the status")
eq(line, "StorytellerApi: request failed: GET /api/v2/books HTTP 500 ", "an error code that is not a plain token is left out")

-- ── No answer ───────────────────────────────────────────────────────────
results, line = call({ network = "connection refused by 192.0.2.4 at https://private-host.example:8443" }, "getBooks", server, token)
check(results[1] == false and results[2] == "Network or server unavailable", "refused: the caller gets a plain reason")
eq(line, "StorytellerApi: no HTTP headers: GET /api/v2/books connection refused by <address> at <url>", "refused: the cause without addresses")
results, line = call({ network = "timeout" }, "getBooks", server, token)
eq(results[2], "Network timeout", "timeout: the caller gets a plain reason")
eq(line, "StorytellerApi: request interrupted: GET /api/v2/books timeout", "timeout: the cause")

-- ── Success, and the sign-in poll's "not yet" ───────────────────────────
results, line = call({ code = 200, body = '{"error":""}' }, "getBooks", server, token)
check(results[1] == true and line == "", "success logs nothing")
results, line = call({ code = 400, body = '{"error":"authorization_pending"}' }, "pollDeviceToken", server, "code")
check(results[1] == false and results[2] == "authorization_pending" and line == "", "waiting for the approval logs nothing")
results, line = call({ code = 400, body = '{"error":"slow_down"}' }, "pollDeviceToken", server, "code")
check(results[2] == "slow_down" and line == "", "nor does the server's request to slow down")
results, line = call({ code = 400, body = '{"error":"expired_token"}' }, "pollDeviceToken", server, "code")
eq(results[2], "expired_token", "an expired code: the caller gets it")
eq(line, "StorytellerApi: request failed: POST /api/v2/device/token HTTP 400 expired_token", "an expired code is a failure")

eq(#logged, 7, "seven failures, seven lines")
for _, text in ipairs(logged) do
    for _, private in ipairs({ "private-host", "st-base", "192.0.2.4", token, book }) do
        check(not text:find(private, 1, true), "nothing private in: " .. text)
    end
end
T.finish()
