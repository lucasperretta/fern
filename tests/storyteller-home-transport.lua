local candidate, stock = assert(arg[1]), assert(arg[2])
package.path = stock .. "/?.lua;" .. package.path
local sha256 = require("ffi/sha2").sha256

local request, scenario, queued
local requests = {}
local host = "storyteller.example"
local any_clock = 100
local web = { TIMEOUT = 60, USERAGENT = "Test" }

package.loaded["socket"] = { gettime = function()
    any_clock = any_clock + 0.01
    return any_clock
end }
package.loaded["socket.url"] = { parse = function(address)
    local scheme, authority, path = address:match("^(%a+)://([^/]+)(.*)$")
    local name, port = authority:match("^([^:]+):(%d+)$")
    return { scheme = scheme, host = name or authority, port = port, path = path }
end }
package.loaded["libs/libkoreader-lfs"] = { attributes = function(path, field)
    assert(field == "size")
    local input = io.open(path, "rb")
    if input then local size = input:seek("end"); input:close(); return size end
end }
package.loaded["ffi/archiver"] = { Reader = { new = function()
    return {
        open = function(self, path)
            local input = assert(io.open(path, "rb"))
            local bytes = input:read("*a")
            input:close()
            self.epub = bytes:find("META-INF/container.xml", 1, true) ~= nil
                and bytes:find("PK\5\6", 1, true) ~= nil
            return true
        end,
        next = function(self)
            if self.epub then
                self.epub = false
                return { path = "META-INF/container.xml", mode = "file" }
            end
        end,
        close = function() end,
    }
end } }
package.loaded["json"] = { decode = function(data)
    assert(data == "[{}]")
    return { {} }
end }
package.loaded["ssl.https"] = { TIMEOUT = 60, tcp = function(params)
    assert(params.verify == "peer" and params.cafile == "data/ca-bundle.crt")
    return function()
        return {
            connect = function() return true end,
            close = function() return true end,
            getpeercertificate = function()
                return { extensions = function()
                    return { ["2.5.29.17"] = { dNSName = { scenario.cert or "*.example" } } }
                end }
            end,
        }
    end
end }
local logged = {}
package.loaded["logger"] = {
    warn = function(...)
        local parts = {}
        for index = 1, select("#", ...) do parts[index] = tostring((select(index, ...))) end
        logged[#logged + 1] = table.concat(parts, " ")
    end,
}
function web.open(name, port, create)
    if queued then scenario = table.remove(queued, 1); if #queued == 0 then queued = nil end end
    -- LuaSocket's try() raises its error wrapped in a table.
    if scenario.raise then error(scenario.raise, 0) end
    local socket = create()
    assert(socket:connect(name, port))
    function socket:receive(size)
        if not size then return "1000" end
        return nil, "wantread", scenario.partial_read
    end
    return {
        c = socket,
        close = function() return true end,
        sendrequestline = function(_, method, path) request = { method = method, path = path } end,
        sendheaders = function(_, headers) request.headers = headers; requests[#requests+1] = request end,
        receivestatusline = function() return scenario.code or 200 end,
        receiveheaders = function()
            if scenario.headers_raise then error(scenario.headers_raise, 0) end
            return scenario.headers or {}
        end,
        receivebody = function(self, headers, sink)
            if scenario.partial_read then
                -- Stock LuaSocket discards the third return value on an error,
                -- before any bytes reach the sink.
                if headers["transfer-encoding"] then self.c:receive() end
                local _, err = self.c:receive(4096)
                error({ err }, 0)
            end
            if scenario.stall then any_clock = any_clock + scenario.stall end
            for _, chunk in ipairs(scenario.chunks or {}) do assert(sink(chunk)) end
            if scenario.body_raise then error(scenario.body_raise, 0) end
            if scenario.read_error then return assert(sink(nil, "interrupted")) end
            assert(sink(nil))
        end,
    }
end
package.loaded["socket.http"] = web

local transport = dofile(candidate)
local settings = { server_url = "https://" .. host .. "/base/", auth_token = "mock-auth" }
scenario = { chunks = { "[", "{}]" } }
assert(#assert(transport.catalog(settings)) == 1)
assert(request.method == "GET" and request.path == "/base/api/v2/books")
assert(request.headers.authorization == "Bearer mock-auth")
assert(request.headers.host == host and web.TIMEOUT == 60)
local last_request = request
scenario.cert = "invalid.example"
assert(not transport.catalog(settings) and request == last_request)
local function expectFailure(case)
    scenario = case
    local r, err = transport.catalog(settings)
    assert(not r and type(err) == "string")
end
expectFailure({ code = 307, headers = { location = "https://unexpected.test/" } })
expectFailure({ code = 401 })
expectFailure({ read_error = true })
expectFailure({ chunks = { "{html}" } })
-- Missing or unusable credentials read as signed out, so the Sync popup
-- offers the sign-in help, not a retry.
do
    local before = #requests
    for _, account in ipairs({ { server_url = settings.server_url },
            { server_url = settings.server_url, auth_token = "" },
            { server_url = settings.server_url, auth_token = "two words" } }) do
        local r, err, failure = transport.catalog(account)
        assert(not r and failure == "signed_out" and not err:find("login"), tostring(failure))
    end
    local r, _, failure = transport.catalog({ server_url = "https://a b/", auth_token = "mock-auth" })
    assert(not r and failure == "setup")
    assert(#requests == before, "no request without a usable endpoint")
end

local file = os.tmpname()
os.remove(file)
local cover = { cover_hash = string.rep("a", 64) }
scenario = {
    chunks = { "RIFF12abWEBP" },
    headers = { etag = "image-v1", ["last-modified"] = "Wed, 18 Apr 2019 00:00:00 GMT" },
}
local changed, validators = transport.cover(settings, cover, nil, file)
assert(changed and validators.extension == "webp")
assert(validators.etag == "image-v1" and io.open(file, "rb"):close())
assert(request.path == "/base/api/v2/images/" .. cover.cover_hash .. "?s=352")
os.remove(file)
scenario = { code = 304 }
local unchanged, second = transport.cover(settings, cover, validators, file)
assert(unchanged == false and second == validators and not io.open(file, "rb"))
assert(request.headers["if-none-match"] == validators.etag)
scenario = { chunks = { "not a cover" } }
local refused, refusal, class = transport.cover(settings, cover, nil, file)
assert(not refused and refusal == "Storyteller returned an unsupported cover." and class == "error")
assert(not io.open(file, "rb"))
-- The full-size copy asks for the original: the same route without a size.
scenario = { chunks = { "\255\216\255" .. string.rep("j", 40) } }
local fetched, full = transport.cover(settings, cover, nil, file, true)
assert(fetched and full.extension == "jpg" and io.open(file, "rb"):close())
assert(request.path == "/base/api/v2/images/" .. cover.cover_hash .. "?s=1680", request.path)
os.remove(file)
-- Its limit is the larger original's: over 4 MiB passes, over 8 MiB is refused.
scenario = { chunks = { "RIFF12abWEBP" .. string.rep("w", 5 * 1024 * 1024) } }
assert(not transport.cover(settings, cover, nil, file) and not io.open(file, "rb"),
    "a small cover over 4 MiB is refused")
assert(transport.cover(settings, cover, nil, file, true), "a full-size cover up to 8 MiB is kept")
os.remove(file)
scenario = { headers = { ["content-length"] = tostring(9 * 1024 * 1024) }, chunks = { "RIFF12abWEBP" } }
refused, refusal, class = transport.cover(settings, cover, nil, file, true)
assert(not refused and class == "error" and not io.open(file, "rb"), "over 8 MiB is a server answer, not offline")

local book = { uuid = "aa-55", format = "readaloud", file_size = 24000 }
local epub = "PK\3\4" .. "META-INF/container.xml" .. string.rep("x", 120) .. "PK\5\6" .. string.rep("\0", 18)
scenario = { chunks = { epub:sub(1, 80), epub:sub(81) },
    headers = { ["content-length"] = tostring(#epub), ["x-storyteller-hash"] = sha256(epub) } }
local progress_total
local downloaded, extension = transport.download(settings, book, file, function(bytes, total)
    assert(bytes > 0)
    progress_total = total
end)
assert(downloaded and extension == "epub" and progress_total == #epub)
assert(request.path == "/base/api/v2/books/aa-55/files?format=readaloud")
assert(io.open(file, "rb"):close())
os.remove(file)
scenario.headers["x-storyteller-hash"] = string.rep("f", 64)
local bad, bad_error = transport.download(settings, book, file)
assert(not bad and bad_error:find("checksum") and not io.open(file, "rb"))
scenario.headers["content-length"] = tostring(#epub + 20)
assert(not transport.download(settings, book, file) and not io.open(file, "rb"))
scenario.headers["content-length"] = nil
scenario.headers["x-storyteller-hash"] = nil
scenario.chunks = { "PK\3\4" .. string.rep("x", 120) }
assert(not transport.download(settings, book, file) and not io.open(file, "rb"))
local function present(path)
    local item = io.open(path, "rb")
    if item then item:close(); return true end
end

local function content(path)
    local item = assert(io.open(path, "rb"))
    local data = item:read("*a")
    item:close()
    return data
end

local function interrupted(etag)
    return {
        headers = { ["content-length"] = #epub, ["x-storyteller-hash"] = sha256(epub), etag = etag },
        chunks = { epub:sub(1, 80) },
        body_raise = { "wantread" },
    }
end

local function fresh(bytes, etag)
    return {
        headers = { ["content-length"] = #bytes, ["x-storyteller-hash"] = sha256(bytes), etag = etag },
        chunks = { bytes },
    }
end

local function partial(start, etag)
    return {
        code = 206,
        headers = { ["content-length"] = #epub - start, ["x-storyteller-hash"] = sha256(epub),
            etag = etag, ["content-range"] = "bytes " .. start .. "-" .. (#epub - 1) .. "/" .. #epub },
        chunks = { epub:sub(start + 1) },
    }
end

-- A slow first response gets one quiet retry in the same download.
local stalled = { headers_raise = { "wantread" } }
local before = #requests
queued = { stalled, fresh(epub) }
assert(transport.download(settings, book, file))
assert(#requests == before + 2 and content(file) == epub)
os.remove(file)

before = #requests
queued = { stalled, { body_raise = "timeout" } }
local ok, message = transport.download(settings, book, file)
assert(not ok and message == "Couldn’t download the book." and #requests == before + 2)
assert(not present(file) and not present(file .. ".resume"))

queued = { { raise = { "wantread" } }, { code = 403 } }
ok, message = transport.download(settings, book, file)
assert(not ok and message:find("lacks access"), "preserve the retry’s permission error")

for _, case in ipairs({ { code = 401, headers_raise = "timeout" }, { code = 403 },
        { code = 503 }, { headers = { ["content-length"] = 0 } }, { chunks = {} } }) do
    before = #requests
    scenario = case
    assert(not transport.download(settings, book, file) and #requests == before + 1)
end

for _, headers in ipairs({ {}, { ["content-length"] = 4096 }, { ["transfer-encoding"] = "chunked" } }) do
    before = #requests
    scenario = { headers = headers, partial_read = string.rep("x", 512) }
    assert(not transport.download(settings, book, file) and #requests == before + 1,
        "partial socket data must prevent a retry even when the sink got nothing")
    before = #requests
    queued = { { headers = headers, partial_read = "" }, fresh(epub) }
    assert(transport.download(settings, book, file) and #requests == before + 2)
    os.remove(file)
end

before = #requests
scenario = interrupted('"edition-1"')
assert(not transport.download(settings, book, file))
assert(#requests == before + 1, "never retry after receiving body bytes")
assert(content(file) == epub:sub(1, 80) and present(file .. ".resume"))
queued = { stalled, partial(80, '"edition-1"') }
local first_progress
assert(transport.download(settings, book, file, function(bytes) first_progress = first_progress or bytes end))
assert(request.headers.range == "bytes=80-" and request.headers["if-range"] == '"edition-1"')
assert(requests[#requests - 1].headers.range == "bytes=80-")
assert(first_progress == 80 and content(file) == epub and present(file .. ".resume"))
local request_count = #requests
assert(transport.download(settings, book, file))
assert(#requests == request_count, "verified but unpublished file must retry from disk")
os.remove(file)

scenario = interrupted('"edition-1"')
assert(not transport.download(settings, book, file))
local newer = epub .. "different edition"
scenario = fresh(newer, '"edition-2"')
assert(transport.download(settings, book, file))
assert(request.headers.range == "bytes=80-" and content(file) == newer)
os.remove(file)

for _, invalid in ipairs({ partial(79, '"edition-1"'), partial(80, '"edition-2"'), { code = 416 } }) do
    scenario = interrupted('"edition-1"')
    assert(not transport.download(settings, book, file))
    queued = { invalid, fresh(epub, '"edition-1"') }
    assert(transport.download(settings, book, file))
    assert(requests[#requests-1].headers.range == "bytes=80-" and not request.headers.range)
    assert(content(file) == epub)
    os.remove(file)
end

scenario = interrupted('W/"weak"')
assert(not transport.download(settings, book, file) and not present(file) and not present(file .. ".resume"))

scenario = interrupted('"edition-1"')
assert(not transport.download(settings, book, file))
local input = assert(io.open(file, "r+b"))
assert(input:write("corrupt"))
input:close()
scenario = partial(80, '"edition-1"')
local good, integrity_error = transport.download(settings, book, file)
assert(not good and integrity_error:find("checksum") and not present(file) and not present(file .. ".resume"))

scenario = fresh("PK\3\4" .. string.rep("x", 120) .. "PK\5\6" .. string.rep("\0", 18), '"bad-epub"')
local is_epub, epub_error = transport.download(settings, book, file)
assert(not is_epub and epub_error:find("readable EPUB") and not present(file))

book.format = "audiobook"
scenario = fresh(epub, '"zip"')
local audio, audio_error = transport.download(settings, book, file)
assert(not audio and audio_error:find("multi-track", 1, true) and not present(file))
scenario = fresh("\0\0\0\32ftypM4B ", '"m4b"')
downloaded, extension = transport.download(settings, book, file)
assert(downloaded and extension == "m4b")
os.remove(file)
os.remove(file .. ".resume")
-- Every failure is logged with its real cause, while the user still sees the same
-- message. No line carries the server address, its base path or the token.
do
    -- The kind decides Home's badge (R80): "offline" is a request with no server
    -- reply (a quiet retry, no badge); a server reply or bad data is never "offline".
    local function failure(case, expected_message, cause, kind)
        scenario = case
        local before = #logged
        local r, err, got = transport.catalog(settings)
        assert(not r and err == expected_message, tostring(err))
        assert(got == kind, "failure kind " .. tostring(got) .. ", expected " .. tostring(kind))
        assert(#logged == before + 1, "one warning per failed request")
        local line = logged[#logged]
        assert(line:find(cause, 1, true), line)
        assert(line:find("GET /api/v2/books", 1, true), line)
        return line
    end
    local offline = "Storyteller network request failed."
    failure({ raise = { "host or service not provided, or not known: " .. host } }, offline,
        "network request failed: host or service not provided, or not known: <server>", "offline")
    failure({ raise = { "closed (https://" .. host .. "/base/api/v2/books Bearer mock-auth)" } }, offline,
        "closed (<url> Bearer <redacted>", "offline")
    failure({ raise = "timeout" }, offline, "network request failed: timeout after", "offline")
    failure({ raise = "wantread" }, offline, "network request failed: wantread after", "offline")
    failure({ raise = "No route to host" }, offline, "network request failed: No route to host", "offline")
    failure({ read_error = true }, offline, "interrupted", "offline")
    failure({ cert = "invalid.example" }, offline, "hostname verification failed", "offline")
    failure({ code = 503 }, "Storyteller returned HTTP 503.", "server answered HTTP 503", "error")
    failure({ code = 404 }, "Storyteller returned HTTP 404.", "server answered HTTP 404", "error")
    failure({ code = 401 }, "Storyteller rejected the saved sign-in.", "server answered HTTP 401", "login")
    failure({ code = 403 }, "This account lacks permission to access this resource.",
        "server answered HTTP 403", "error")
    failure({ headers = { ["content-encoding"] = "gzip" } }, "Storyteller returned an invalid response body.",
        "invalid response: HTTP 200 content-encoding gzip", "error")
    failure({ chunks = { "{html}" } }, "Unexpected Storyteller catalog.", "catalog is not a JSON array", nil)
    -- A reply that breaks off keeps what the server already said (review of c06e3e2):
    -- an error status line, a body over the limit or an empty body is not "offline".
    failure({ code = 503, headers_raise = "timeout" }, "Storyteller returned HTTP 503.",
        "server answered HTTP 503", "error")
    failure({ code = 401, headers_raise = "closed" }, "Storyteller rejected the saved sign-in.",
        "server answered HTTP 401", "login")
    failure({ code = 200, headers_raise = "timeout" }, offline, "network request failed: timeout", "offline")
    failure({ chunks = {} }, "Storyteller returned an invalid response body.",
        "invalid response: HTTP 200 empty body", "error")
    failure({ chunks = { string.rep(" ", 24 * 1024 * 1024 + 1) } }, "Storyteller returned an invalid response body.",
        "invalid response: HTTP 200 body over 25165824 bytes", "error")
    failure({ headers = { ["content-length"] = "2" }, chunks = { "[]x" } },
        "Storyteller returned an invalid response body.", "body over", "error")
    -- A deadline or a body cut short is still a network failure.
    failure({ stall = 60, chunks = { "[{}]" } }, offline, "body exceeded its time limit", "offline")
    failure({ headers = { ["content-length"] = "10" }, chunks = { "[{}]" } }, offline,
        "incomplete response body", "offline")
    -- An expected 304 for a cover is not a failure.
    local before = #logged
    scenario = { code = 304 }
    assert(transport.cover(settings, cover, validators, file) == false and #logged == before)
    -- Cover failures name the image route, not the cover's hash.
    scenario = { code = 500 }
    assert(not transport.cover(settings, cover, nil, file))
    assert(logged[#logged]:find("GET /api/v2/images/<id> server answered HTTP 500", 1, true), logged[#logged])
    for _, line in ipairs(logged) do
        assert(not line:find(host, 1, true) and not line:find("mock-auth", 1, true)
            and not line:find("/base", 1, true) and not line:find(cover.cover_hash, 1, true), line)
    end
    assert(transport.pathLabel("/api/v2/books/0b1c2d3e-0000-4000-8000-123456789abc/files?format=ebook")
        == "/api/v2/books/<id>/files")
    assert(transport.redact("bad 192.0.2.7:443", settings) == "bad <address>:443")
end
print("Storyteller Home transport tests passed (resume, fallback, checksum, EPUB validation, failure logs without host or token)")
