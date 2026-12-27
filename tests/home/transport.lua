-- run-host:
-- covers: patches/storyteller-home/StorytellerHomeTransport.lua
-- tier: everyday
-- What the workers of Storyteller Home ask the server and accept from it: the account, whose it is and its certificate, the
-- catalog, covers, and book downloads with their quiet retry, resume, checksum and format. Also the kind of
-- every failure, which Home's download queue and badge go by, and what the log may say of it. Files are real.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
T.koreader()
local S = T.use("server")
S.use_archiver()
local function content(path)
    local file = io.open(path, "rb")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end
require("libs/libkoreader-lfs").attributes = function(path, field)
    T.eq(field, "size", "only a file's size is asked for")
    local data = content(path)
    return data and #data
end
local sha256 = require("ffi/sha2").sha256
local transport, settings, web = S.load(), S.settings, require("socket.http")
local file = T.folder() .. "/download"
local lost = "Couldn’t download the book."
local function clear() os.remove(file); os.remove(file .. ".resume") end

-- ── The request ─────────────────────────────────────────────────────────
S.answer = { chunks = { "[", "{}]" } }
T.eq(#assert(transport.catalog(settings)), 1, "the catalog is read from the answer's parts")
T.eq(S.request.method .. " " .. S.request.path, "GET /base/api/v2/books", "from the server's base path")
T.eq(S.request.headers.authorization, "Bearer mock-auth", "with the account's token")
T.eq(S.request.headers.host, "storyteller.example", "and the server's name")
T.eq(web.TIMEOUT, 60, "the time limit of other requests is put back")
-- The token goes to nobody else.
for name, account in pairs({
    ["over plain HTTP"] = { "http://storyteller.example/base/" }, ["with a login in the address"] = { "https://a:b@storyteller.example/" },
    ["to an address with a space"] = { "https://a b/" }, ["to an address with a query"] = { "https://storyteller.example/?a=b" },
    ["to an impossible port"] = { "https://storyteller.example:99999/" },
    ["without a token"] = { settings.server_url, false, "signed_out" }, ["with an empty token"] = { settings.server_url, "", "signed_out" },
    ["with a token of two words"] = { settings.server_url, "two words", "signed_out" },
}) do
    local tried = S.opened
    local token = account[2]
    if token == nil then token = "mock-auth" end
    local books, message, kind = transport.catalog({ server_url = account[1], auth_token = token or nil })
    T.check(not books and S.opened == tried, "no request is sent " .. name)
    -- Signed out: the window of Sync offers the sign-in help, not a retry.
    T.eq(kind, account[3] or "setup", "the reason a request is not sent " .. name)
    T.check(not message:find("login"), "the message for a request not sent " .. name)
end
local sent = #S.requests
S.answer = { cert = { dNSName = { "invalid.example" } } }
T.check(not transport.catalog(settings) and #S.requests == sent, "nothing is sent to a server whose certificate names another")
local by_address = { server_url = "https://192.0.2.7:8443", auth_token = "mock-auth" }
S.answer = { cert = { dNSName = { "192.0.2.7" }, iPAddress = { "192.0.2.8" } }, chunks = { "[]" } }
T.check(not transport.catalog(by_address) and #S.requests == sent, "a server known by its address needs a certificate for that address")
S.answer.cert.iPAddress[2] = "192.0.2.7"
T.check(transport.catalog(by_address), "and is accepted with one")
T.eq(S.request.headers.host, "192.0.2.7:8443", "its port is part of the request")
S.answer = { code = 307, headers = { location = "https://unexpected.test/" } }
sent = #S.requests
T.check(not transport.catalog(settings) and #S.requests == sent + 1, "a redirect is not followed")

-- ── Whose sign-in it is ─────────────────────────────────────────────────
-- A one-way fingerprint of the id the server names and the server's address, for the kept queue of an
-- expired sign-in.
local ID, OTHER = "0a1b2c3d-1111-4222-8333-444455556666", "0a1b2c3d-1111-4222-8333-444455556667"
local function named(id, name, address, token)
    local text = ('{"id":%s,"name":"%s","username":"%s","email":"mira@example.invalid"}'):format(
        type(id) == "string" and '"' .. id .. '"' or tostring(id), name, name)
    S.answer = { chunks = { text:sub(1, 9), text:sub(10) } }
    return transport.identity({ server_url = address or settings.server_url, auth_token = token or "mock-auth" })
end
local asked_before, warnings = #S.requests, #S.logged
local mine = named(ID, "Mira")
T.eq(S.request.method .. " " .. S.request.path, "GET /base/api/v2/user", "the account is asked for with a read-only request")
T.check(#S.requests == asked_before + 1 and S.request.headers.authorization == "Bearer mock-auth", "one, with the account's token")
T.check(type(mine) == "string" and #mine == 64 and mine:match("^%x+$"), "the answer is a fingerprint")
T.check(mine ~= sha256(ID) and not mine:find("0a1b2c3d", 1, true), "that does not show the id")
T.eq(named(ID, "Mira", nil, "another-token"), mine, "the same account after another sign-in has the same one")
T.eq(named(ID:upper(), "Renamed"), mine, "and with another name")
T.eq(named(ID, "Mira", "https://STORYTELLER.example:443/base"), mine, "and with its address written differently")
T.check(named(OTHER, "Mira") ~= mine, "another account of the same name has another one")
T.check(named(OTHER, "Mira", "https://books.example/base/") ~= mine, "and the same name on another server")
T.check(named(ID, "Mira", "https://books.example/base/") ~= mine, "and a copy of the server at another address")
T.eq(#S.logged, warnings, "nothing is logged for an account the server names")
-- No proof: no id, or one that other accounts can have too.
for _, id in ipairs({ "null", "", "7", "Mira", "mira@example.invalid", ID .. "0", (ID:gsub("%-", ":")) }) do
    local account, _, failure = named(id, "Mira")
    T.check(account == nil and failure == "error", "no usable id: " .. id)
end
T.eq(named(7, "Mira"), nil, "a number is no usable id")
T.eq(named(nil, "Mira"), nil, "nor is none at all")
for name, case in pairs({ ["HTTP 404"] = { { code = 404 }, "error" }, ["HTTP 401"] = { { code = 401 }, "login" },
        ["HTTP 503"] = { { code = 503 }, "error" }, ["a timeout"] = { { raise = { "timeout" } }, "offline" },
        ["text that is not JSON"] = { { chunks = { "Mira 0a1b2c3d mira@example.invalid" } }, "error" },
        ["70000 bytes"] = { { chunks = { ("x"):rep(70000) } }, "error" },
        ["11 seconds for the body"] = { { chunks = { "{", "}" }, stall = 11 }, "offline" } }) do
    S.answer = case[1]
    local account, _, failure = transport.identity(settings)
    T.eq(tostring(account) .. " " .. tostring(failure), "nil " .. case[2], "no account after " .. name)
end
for i = warnings + 1, #S.logged do
    for _, secret in ipairs({ "Mira", "mira", "0a1b2c3d", "example", "mock-auth", ID }) do
        T.check(not S.logged[i]:find(secret, 1, true), "the log names nobody: " .. S.logged[i])
    end
end
-- Each step of the question waits 10 s at most; other requests 15 s as before.
local waits, open_connection = {}, web.open
function web.open(...) waits[#waits + 1] = web.TIMEOUT; return open_connection(...) end
T.eq(named(ID, "Mira"), mine, "asked again")
S.answer = { chunks = { "[{}]" } }
T.check(transport.catalog(settings), "and the catalog after it")
web.open = open_connection
T.check(waits[1] == 10 and waits[2] == 15 and web.TIMEOUT == 60, "their time limits: " .. table.concat(waits, " and ") .. " s")

-- ── Covers ──────────────────────────────────────────────────────────────
local cover = { cover_hash = ("a"):rep(64) }
S.answer = { chunks = { "RIFF12abWEBP" }, headers = { etag = "image-v1", ["last-modified"] = "Wed, 18 Apr 2019 00:00:00 GMT" } }
local changed, validators = transport.cover(settings, cover, nil, file)
T.check(changed and validators.extension == "webp" and content(file), "a cover is saved with its format")
T.eq(S.request.path, "/base/api/v2/images/" .. cover.cover_hash .. "?s=352", "the grid's cover is a small one")
clear()
S.answer = { code = 304 }
local unchanged, same = transport.cover(settings, cover, validators, file)
T.eq(S.request.headers["if-none-match"], "image-v1", "a known cover is asked for only if it changed")
T.check(unchanged == false and same == validators and not content(file), "and an unchanged one leaves no file")
S.answer = { chunks = { "not a cover" } }
local saved, message, kind = transport.cover(settings, cover, nil, file)
T.check(not saved and not content(file), "a file that is not an image is not kept")
T.eq(message .. " " .. kind, "Storyteller returned an unsupported cover. error", "and refused")
S.answer = { chunks = { "\255\216\255" .. ("j"):rep(40) } }
local full
saved, full = transport.cover(settings, cover, nil, file, true)
T.check(saved and full.extension == "jpg" and content(file), "a full-size cover is saved")
T.eq(S.request.path, "/base/api/v2/images/" .. cover.cover_hash .. "?s=1680", "it is about the size of the screen")
clear()
S.answer = { chunks = { "RIFF12abWEBP" .. ("w"):rep(5 * 1024 * 1024) } }
T.check(not transport.cover(settings, cover, nil, file) and not content(file), "a small cover over 4 MiB is refused")
T.check(transport.cover(settings, cover, nil, file, true), "a full-size cover up to 8 MiB is kept")
clear()
S.answer = { headers = { ["content-length"] = tostring(9 * 1024 * 1024) }, chunks = { "RIFF12abWEBP" } }
saved, message, kind = transport.cover(settings, cover, nil, file, true)
T.check(not saved and kind == "error" and not content(file), "over 8 MiB is the server's answer, not a lost connection")

-- ── A download and its checks ───────────────────────────────────────────
local book = { uuid = "aa-55", format = "readaloud", file_size = 24000 }
local epub = S.EPUB
local function download(...) return transport.download(settings, book, file, ...) end
-- A whole answer, one that breaks off after 80 bytes, and the rest from a byte on.
local function whole(bytes, etag)
    return { headers = { ["content-length"] = #bytes, ["x-storyteller-hash"] = sha256(bytes), etag = etag }, chunks = { bytes } }
end
local function interrupted(etag)
    local case = whole(epub, etag)
    case.chunks, case.body_raise = { epub:sub(1, 80) }, { "wantread" }
    return case
end
local function rest(start, etag)
    return { code = 206, chunks = { epub:sub(start + 1) }, headers = { ["content-length"] = #epub - start,
        ["x-storyteller-hash"] = sha256(epub), etag = etag,
        ["content-range"] = "bytes " .. start .. "-" .. (#epub - 1) .. "/" .. #epub } }
end
local function refused(case, text, name)
    S.answer = case
    local done, problem = download()
    T.check(not done and problem:find(text, 1, true), name .. ": " .. tostring(problem))
    T.check(not content(file) and not content(file .. ".resume"), name .. " leaves nothing behind")
end

S.answer = whole(epub)
S.answer.chunks = { epub:sub(1, 80), epub:sub(81) }
local reports = {}
local done, extension = download(function(bytes, total) reports[#reports + 1] = bytes .. "/" .. total end)
T.check(done and extension == "epub" and content(file) == epub, "a book is saved")
T.eq(S.request.path, "/base/api/v2/books/aa-55/files?format=readaloud", "in the edition Home chose")
T.eq(reports[1], "80/" .. #epub, "its progress is reported")
clear()
local case = whole(epub)
case.headers["x-storyteller-hash"] = ("f"):rep(64)
refused(case, "checksum", "a book that differs from its checksum")
case.headers["content-length"] = #epub + 20
refused(case, lost, "a book that ends early")
-- With a checksum, and from a server that sends none.
local function refusedEitherWay(bytes, text, name)
    refused(whole(bytes, '"edition"'), text, name)
    local plain = whole(bytes, '"edition"')
    plain.headers["x-storyteller-hash"] = nil
    refused(plain, text, name .. ", sent without a checksum,")
    refused({ chunks = { bytes } }, text, name .. ", sent without any header,")
end
refusedEitherWay("PK\3\4" .. ("x"):rep(120), "readable EPUB", "an archive without an end")
refusedEitherWay("PK\3\4" .. ("x"):rep(120) .. "PK\5\6" .. ("\0"):rep(18), "readable EPUB", "an archive that is not an EPUB")
refusedEitherWay("plain text", "did not return an EPUB", "a file that is no archive")
-- The Kobo's storage cannot hold a file of 4 GiB.
sent = #S.requests
book.file_size = 4 * 1024 * 1024 * 1024
refused(whole(epub), "too large for the Kobo", "a book of 4 GiB")
T.eq(#S.requests, sent, "and it is not asked for")
book.file_size = 4 * 1024 * 1024 * 1024 - 1
S.answer = whole(epub)
T.check(download() and content(file) == epub, "a book one byte smaller is asked for and saved")
clear()
book.file_size = 24000
refused({ headers = { ["content-length"] = 4 * 1024 * 1024 * 1024 }, chunks = { epub } }, "invalid response body", "an answer of 4 GiB")
S.answer = { headers = { ["content-length"] = 4 * 1024 * 1024 * 1024 - 1 }, chunks = { epub } }
done, message, kind = download()
T.check(not done and message == lost and kind == "offline", "an answer one byte smaller is taken, and this one breaks off early")
clear()

book.format = "audiobook"
refusedEitherWay(epub, "multi-track", "an audiobook in many files")
refusedEitherWay("unknown audio", "unsupported audiobook format", "audio Fern does not know")
for header, format in pairs({ ["\0\0\0\32ftypM4B "] = "m4b", ["ID3\4 and frames"] = "mp3", ["\255\251\144 a frame"] = "mp3",
        ["OggS and pages"] = "ogg", ["fLaC and blocks"] = "flac", ["RIFF1234WAVEfmt "] = "wav" }) do
    S.answer = whole(header, '"audio"')
    done, extension = download()
    T.check(done and extension == format, "an audiobook is recognized as " .. format .. ": " .. tostring(extension))
    clear()
end
book.format = "readaloud"

-- ── One quiet retry, before any byte of the book ────────────────────────
local stalled = { headers_raise = { "wantread" } }
local function asked(name, count, ...)
    local before = #S.requests
    S.queue = { ... }
    if #S.queue == 0 then S.queue = nil end
    done, message, kind = download()
    S.queue = nil
    T.eq(#S.requests - before, count, name .. ": requests sent")
    return done
end
T.check(asked("a slow first answer", 2, stalled, whole(epub)) and content(file) == epub, "a slow first answer is asked for again")
clear()
T.check(not asked("a second failure", 2, stalled, { body_raise = "timeout" }) and message == lost, "only once")
T.check(not content(file) and not content(file .. ".resume"), "and nothing is kept of it")
T.check(not asked("a refusal at the retry", 1, { raise = { "wantread" } }, { code = 403 }) and message:find("lacks access"),
    "the retry's own refusal is the one shown")
for i, answer in ipairs({ { code = 401, headers_raise = "timeout" }, { code = 403 }, { code = 503 },
        { headers = { ["content-length"] = 0 } }, { chunks = {} } }) do
    S.answer = answer
    T.check(not asked("answer " .. i, 1), "a server that answered is not asked again")
end
for i, headers in ipairs({ {}, { ["content-length"] = 4096 }, { ["transfer-encoding"] = "chunked" } }) do
    S.answer = { headers = headers, partial_read = ("x"):rep(512) }
    T.check(not asked("a partial read " .. i, 1), "a book that began to arrive is not asked for again")
    T.check(asked("an empty read " .. i, 2, { headers = headers, partial_read = "" }, whole(epub)), "one that did not is")
    clear()
end

-- ── Resume ──────────────────────────────────────────────────────────────
S.answer = interrupted('"edition-1"')
T.check(not asked("a body that breaks off", 1), "a body that breaks off fails")
T.check(content(file) == epub:sub(1, 80) and content(file .. ".resume"), "what arrived is kept with its checkpoint")
T.check(transport.canResume(file), "and a download can go on from it")
do
    local checkpoint = content(file .. ".resume")
    local function put(path, text)
        local output = assert(io.open(path, "wb"))
        assert(output:write(text))
        output:close()
    end
    for name, text in pairs({ ["an empty checkpoint"] = "", ["half a checkpoint"] = checkpoint:sub(1, 20) }) do
        put(file .. ".resume", text)
        T.check(not transport.canResume(file), "but not with " .. name)
    end
    put(file .. ".resume", checkpoint)
    os.rename(file, file .. ".away")
    T.check(not transport.canResume(file), "nor with a checkpoint alone")
    os.rename(file .. ".away", file)
end
S.queue, reports = { stalled, rest(80, '"edition-1"') }, {}
T.check(download(function(bytes) reports[#reports + 1] = bytes end), "the next try resumes it")
for i = 0, 1 do T.eq(S.requests[#S.requests - i].headers.range, "bytes=80-", "asking only for the rest") end
T.eq(S.request.headers["if-range"], '"edition-1"', "of the same edition")
T.check(reports[1] == 80 and content(file) == epub and content(file .. ".resume"), "progress goes on from there")
T.check(transport.canResume(file), "a complete partial that was not moved yet counts as one to go on from")
T.check(asked("a book not published yet", 0), "a verified book that could not be moved is taken from the disk")
-- The server's first data shows that it takes the sign-in: told once, and not for the bytes of the earlier partial.
local accepted, bytes_seen = 0, nil
local function accept() accepted = accepted + 1 end
T.check(download(nil, accept) and accepted == 0, "a file finished from disk says nothing about the sign-in")
clear()
S.answer = interrupted('"edition-1"')
T.check(not download(nil, accept) and accepted == 1, "the first data of a download accepts the sign-in")
S.answer = { code = 401 }
T.check(not download(function(bytes) bytes_seen = bytes end, accept) and bytes_seen == 80 and accepted == 1,
    "a refused resume shows the partial's bytes and accepts nothing")
S.answer = rest(80, '"edition-1"')
S.answer.chunks = { S.answer.chunks[1]:sub(1, 20), S.answer.chunks[1]:sub(21) }
T.check(download(nil, accept) and accepted == 2, "a resumed book accepts it once, however many parts it has")
clear()

S.answer = interrupted('"edition-1"')
download()
local newer = epub .. "different edition"
S.answer = whole(newer, '"edition-2"')
T.check(download() and S.request.headers.range == "bytes=80-" and content(file) == newer, "a newer edition replaces what was kept")
clear()
for i, wrong in ipairs({ rest(79, '"edition-1"'), rest(80, '"edition-2"'), { code = 416 } }) do
    S.answer = interrupted('"edition-1"')
    download()
    T.check(asked("a wrong rest " .. i, 2, wrong, whole(epub, '"edition-1"')), "a rest that does not fit starts the book over")
    T.check(S.requests[#S.requests - 1].headers.range == "bytes=80-" and not S.request.headers.range, "asking for all of it")
    T.eq(content(file), epub, "and saves it whole")
    clear()
end
refused(interrupted('W/"weak"'), lost, "a book whose edition cannot be told apart")
S.answer = interrupted('"edition-1"')
download()
local input = assert(io.open(file, "r+b"))
assert(input:write("corrupt"))
input:close()
refused(rest(80, '"edition-1"'), "checksum", "a kept part that was damaged")

-- ── The kinds of failure ────────────────────────────────────────────────
-- Home's download queue goes by them. "retry" and "offline" are a lost connection: the book stays first and is
-- tried again on the next connection event or after a pause. A short server fault and the 30-minute limit with a
-- resume checkpoint count as one. "login" is an expired sign-in: the queue stops and is kept. Anything else is
-- the download's own failure: the book leaves the queue.
local function fails(name, cases, want, connections, text)
    S.answer, S.queue = cases[1], #cases > 1 and cases or nil
    local before = S.opened
    done, message, kind = download()
    S.queue = nil
    T.eq(tostring(done) .. " " .. tostring(kind), "nil " .. want, name .. ": the kind of failure")
    T.eq(message, text or lost, name .. ": the message")
    T.eq(S.opened - before, connections, name .. ": connections")
    clear()
end
local size = { ["content-length"] = #epub }
local closed, timeout, slow_headers = { raise = { "connection refused" } }, { raise = "timeout" }, { headers_raise = "timeout" }
local no_body = { headers = size, body_raise = "timeout" }
-- No byte of the book arrived, on the first try and on the quiet retry.
fails("a refused connection", { closed, closed }, "retry", 2)
fails("two timeouts while connecting", { timeout, timeout }, "retry", 2)
fails("two timeouts while waiting for the headers", { slow_headers, slow_headers }, "retry", 2)
fails("two timeouts before the first byte of the body", { no_body, no_body }, "retry", 2)
fails("a timeout, then a refused connection", { timeout, closed }, "retry", 2)
-- Part of the book arrived, then the body broke off or ended early. No retry.
fails("a body that breaks off", { interrupted('"edition-1"') }, "offline", 1)
fails("a body that breaks off without a checkpoint", { { chunks = { epub:sub(1, 80) }, body_raise = "timeout" } }, "offline", 1)
fails("a body the connection interrupts", { { chunks = { epub:sub(1, 80) }, read_error = true } }, "offline", 1)
fails("a body that ends early", { { headers = size, chunks = { epub:sub(1, 80) } } }, "offline", 1)
fails("a body that breaks off on the quiet retry", { timeout, interrupted('"edition-1"') }, "offline", 2)
-- A short server fault: no quiet retry, and tried again like a lost connection.
for _, code in ipairs({ 408, 429, 502, 503, 504, 520, 521, 522, 523, 524 }) do -- 520 to 524: a proxy before the server
    fails("HTTP " .. code, { { code = code } }, "offline", 1, "Storyteller returned HTTP " .. code .. ".")
end
fails("HTTP 503 whose headers stall", { { code = 503, headers_raise = "timeout" } }, "offline", 1, "Storyteller returned HTTP 503.")
-- The server answered, or the Kobo stopped the transfer.
for _, code in ipairs({ 400, 404, 410, 500, 501, 505, 519, 525, 526 }) do
    fails("HTTP " .. code, { { code = code } }, "error", 1, "Storyteller returned HTTP " .. code .. ".")
end
local lacks_access = "Storyteller sign-in expired or this account lacks access."
fails("HTTP 401", { { code = 401 } }, "login", 1, lacks_access)
-- One book this account may not have is not an expired sign-in: it must not stop the queue.
fails("HTTP 403", { { code = 403 } }, "error", 1, lacks_access)
-- With a resume checkpoint the limit is a pause: nothing received is lost, and the next try goes on from there.
-- So do a server fault and an expired sign-in in the middle of a book.
local function unfinished(name, answer, want)
    S.answer = answer
    done, message, kind = download()
    T.eq(tostring(done) .. " " .. tostring(kind), "nil " .. want, name .. ": the kind of failure")
    T.check(content(file) == epub:sub(1, 80) and content(file .. ".resume"), name .. ": the partial and its resume checkpoint stay")
end
local slow = interrupted('"edition-1"')
slow.chunks, slow.body_raise = nil, nil
function slow.generate(sink)
    assert(sink(epub:sub(1, 80)))
    S.clock = S.clock + 30 * 60 + 1
    assert(sink(epub:sub(81)))
end
unfinished("the 30-minute limit with a resume checkpoint", slow, "offline")
unfinished("HTTP 503 on a resumed book", { code = 503 }, "offline")
unfinished("HTTP 401 on a resumed book", { code = 401 }, "login")
S.answer = rest(80, '"edition-1"')
T.check(download() and S.request.headers.range == "bytes=80-" and content(file) == epub, "the next try finishes the book from its checkpoint")
clear()
fails("the 30-minute limit without a resume checkpoint", { { stall = 30 * 60 + 1, headers = size, chunks = { epub } } }, "error", 1)
S.answer = { stall = 30 * 60 - 60, headers = size, chunks = { epub } }
T.check(download(), "a download just inside the 30-minute limit is kept")
clear()
local open = io.open
io.open = function(path, mode) -- luacheck: ignore -- as on a full disk
    if path ~= file or mode ~= "wb" then return open(path, mode) end
    return { write = function() return nil, "No space left on device" end, close = function() return true end }
end
fails("a failed write", { { headers = size, chunks = { epub } } }, "error", 1)
io.open = open -- luacheck: ignore
-- Also with a resume checkpoint: a full disk is never tried again by itself.
S.answer = interrupted('"edition-1"')
T.check(not download() and content(file .. ".resume"), "a book with a resume checkpoint")
io.open = function(path, mode) -- luacheck: ignore
    if path ~= file or mode ~= "ab" then return open(path, mode) end
    return { write = function() return nil, "No space left on device" end, close = function() return true end }
end
S.answer = rest(80, '"edition-1"')
done, message, kind = download()
io.open = open -- luacheck: ignore
T.eq(kind, "error", "a full disk on a resumed book: the kind of failure")
clear()

-- ── What the log says ───────────────────────────────────────────────────
-- Every failure is logged with its real cause, while the message stays the same. The kind decides Home's badge:
-- "offline" is a request the server never answered (a quiet retry, no badge); its answer or bad data never is.
S.logged = {}
local offline, invalid = "Storyteller network request failed.", "Storyteller returned an invalid response body."
local function catalog(answer, text, cause, want)
    S.answer = answer
    local before = #S.logged
    local books, problem, got = transport.catalog(settings)
    T.check(not books and problem == text and got == want, cause .. ": " .. tostring(problem) .. " " .. tostring(got))
    T.eq(#S.logged, before + 1, cause .. ": one warning")
    local line = S.logged[#S.logged] or ""
    T.check(line:find(cause, 1, true) and line:find("GET /api/v2/books", 1, true), "the log says " .. cause .. ": " .. line)
end
catalog({ raise = { "host or service not provided, or not known: storyteller.example" } }, offline,
    "network request failed: host or service not provided, or not known: <server>", "offline")
catalog({ raise = { "closed (https://storyteller.example/base/api/v2/books Bearer mock-auth)" } }, offline,
    "closed (<url> Bearer <redacted>", "offline")
catalog({ raise = "timeout" }, offline, "network request failed: timeout after", "offline")
catalog({ raise = "wantread" }, offline, "network request failed: wantread after", "offline")
catalog({ raise = "No route to host" }, offline, "network request failed: No route to host", "offline")
catalog({ read_error = true }, offline, "interrupted", "offline")
catalog({ cert = { dNSName = { "invalid.example" } } }, offline, "hostname verification failed", "offline")
catalog({ code = 503 }, "Storyteller returned HTTP 503.", "server answered HTTP 503", "error")
catalog({ code = 404 }, "Storyteller returned HTTP 404.", "server answered HTTP 404", "error")
catalog({ code = 401 }, "Storyteller rejected the saved sign-in.", "server answered HTTP 401", "login")
catalog({ code = 403 }, "This account lacks permission to access this resource.", "server answered HTTP 403", "error")
catalog({ headers = { ["content-encoding"] = "gzip" } }, invalid, "invalid response: HTTP 200 content-encoding gzip", "error")
catalog({ chunks = { "{html}" } }, "Unexpected Storyteller catalog.", "catalog is not a JSON array", nil)
catalog({ chunks = { "[{" } }, "Couldn’t read the Storyteller catalog.", "catalog JSON could not be decoded", nil)
-- A reply that breaks off keeps what the server already said.
catalog({ code = 503, headers_raise = "timeout" }, "Storyteller returned HTTP 503.", "server answered HTTP 503", "error")
catalog({ code = 401, headers_raise = "closed" }, "Storyteller rejected the saved sign-in.", "server answered HTTP 401", "login")
catalog({ code = 200, headers_raise = "timeout" }, offline, "network request failed: timeout", "offline")
catalog({ chunks = {} }, invalid, "invalid response: HTTP 200 empty body", "error")
catalog({ chunks = { (" "):rep(24 * 1024 * 1024 + 1) } }, invalid, "invalid response: HTTP 200 body over 25165824 bytes", "error")
catalog({ headers = { ["content-length"] = "2" }, chunks = { "[]x" } }, invalid, "body over", "error")
-- A deadline or a body cut short is still a network failure.
catalog({ stall = 60, chunks = { "[{}]" } }, offline, "body exceeded its time limit", "offline")
catalog({ headers = { ["content-length"] = "10" }, chunks = { "[{}]" } }, offline, "incomplete response body", "offline")
local before = #S.logged
S.answer = { code = 304 }
T.check(transport.cover(settings, cover, validators, file) == false and #S.logged == before, "a cover that did not change is no failure")
S.answer = { code = 500 }
transport.cover(settings, cover, nil, file)
T.check(S.logged[#S.logged]:find("GET /api/v2/images/<id> server answered HTTP 500", 1, true), "a cover's failure does not say which")
for _, line in ipairs(S.logged) do
    for _, secret in ipairs({ "storyteller.example", "mock-auth", "/base", cover.cover_hash }) do
        T.check(not line:find(secret, 1, true), "the log keeps " .. secret .. " to itself: " .. line)
    end
end
T.eq(S.unverified, 0, "every connection checked the server's certificate")
T.eq(transport.pathLabel("/api/v2/books/0b1c2d3e-0000-4000-8000-123456789abc/files?format=ebook"), "/api/v2/books/<id>/files",
    "a path is logged without the book")
T.eq(transport.redact("bad 192.0.2.7:443", settings), "bad <address>:443", "and an address is left out")
T.eq(transport.redact("sent Bearer another-token", settings), "sent Bearer <redacted>", "also a token that is not this account's")
T.finish()
