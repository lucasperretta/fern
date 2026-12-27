-- Authenticated, blocking I/O for the Storyteller Home worker processes.
local http = require("socket.http")
local https = require("ssl.https")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local socket = require("socket")
local url = require("socket.url")

local Transport = {}

local CA_FILE = "data/ca-bundle.crt"
local MAX_CATALOG_BYTES = 24 * 1024 * 1024
local MAX_ACCOUNT_BYTES = 64 * 1024
local MAX_COVER_BYTES = 4 * 1024 * 1024
-- The original upload, fetched only for downloaded books (about 0.2 MB as WebP).
local MAX_FULL_COVER_BYTES = 8 * 1024 * 1024
-- Kobo's FAT32 user storage cannot hold a single file at or above 4 GiB.
local MAX_BOOK_BYTES = 4 * 1024 * 1024 * 1024 - 1

-- A worker's memory must not grow with the book. LuaJIT's collector does a fixed
-- amount of work per allocation, whatever its size, and a worker carries Fern's
-- whole Lua heap to mark. Strings made faster than that are never freed: reading
-- a book in 128 KB strings to hash it kept the whole book in memory, and the
-- 2 KB strings of the receive loop piled up to about twice Fern's heap. The
-- loops below call a guard with the bytes they handled. Every GUARD_INTERVAL
-- bytes it looks at the Lua heap and collects once the heap has grown by
-- GUARD_GROWTH_KB, so the garbage stays under about 20 MB whatever the cause,
-- and a loop that makes none pays for no collection.
local GUARD_INTERVAL = 4 * 1024 * 1024
local GUARD_GROWTH_KB = 16 * 1024

local function memoryGuard()
    local floor, pending = collectgarbage("count"), 0
    return function(bytes)
        pending = pending + bytes
        if pending < GUARD_INTERVAL then return end
        pending = 0
        if collectgarbage("count") - floor >= GUARD_GROWTH_KB then
            collectgarbage()
            floor = collectgarbage("count")
        end
    end
end

local function readEndpoint(settings)
    -- Missing or unusable credentials mean "signed out": the window of Sync then
    -- offers the sign-in help instead of a retry.
    if type(settings) ~= "table" or type(settings.auth_token) ~= "string"
            or settings.auth_token == "" or settings.auth_token:find("[%s%c]") then
        return nil, "Storyteller sign-in required.", "signed_out"
    end
    if type(settings.server_url) ~= "string" or settings.server_url:find("[%s%c]") then
        return nil, "Storyteller requires an HTTPS server address."
    end
    local endpoint = url.parse(settings.server_url)
    if not endpoint or endpoint.scheme ~= "https" or not endpoint.host
            or not endpoint.host:match("^[A-Za-z0-9.%-]+$")
            or endpoint.user or endpoint.password or endpoint.fragment
            or endpoint.query or endpoint.params then
        return nil, "Storyteller requires an HTTPS server address."
    end
    local port = tonumber(endpoint.port or 443)
    if not port or port ~= math.floor(port) or port < 1 or port > 65535 then
        return nil, "Invalid Storyteller server port."
    end
    endpoint.port = port
    endpoint.path = (endpoint.path or ""):gsub("/+$", "")
    return endpoint
end

local function certificateMatches(connection, host)
    local certificate = connection:getpeercertificate()
    local extensions = certificate and certificate:extensions()
    local san = extensions and extensions["2.5.29.17"]
    if not san then return false end
    host = host:lower()
    if host:match("^%d+%.%d+%.%d+%.%d+$") then
        for _, ip in ipairs(san.iPAddress or {}) do
            if ip == host then return true end
        end
        return false
    end
    local parent_domain = host:match("^[^.]+%.(.+)$")
    for _, name in ipairs(san.dNSName or {}) do
        name = name:lower()
        if host == name or (parent_domain and name == "*." .. parent_domain) then
            return true
        end
    end
    return false
end

local function openConnection(endpoint)
    local create = https.tcp{
        protocol = "any",
        options = { "all", "no_sslv2", "no_sslv3", "no_tlsv1", "no_tlsv1_1" },
        verify = "peer",
        cafile = CA_FILE,
    }
    local function verifiedSocket()
        local connection = create()
        local connect = connection.connect
        function connection:connect(host, port)
            local ok, err = connect(self, host, port)
            if not ok then return nil, err end
            if not certificateMatches(self, host) then
                self:close()
                return nil, "Storyteller hostname verification failed."
            end
            return ok
        end
        return connection
    end
    return http.open(endpoint.host, endpoint.port, verifiedSocket)
end

local function escapePattern(text)
    return (text:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"))
end

-- Log text may be shared: drop the server address, any URL and the token.
function Transport.redact(text, settings)
    if type(text) == "table" then text = text[1] end -- LuaSocket's try() wraps its errors
    text = tostring(text):gsub("%a[%w+.%-]*://[^%s\"'<>]+", "<url>")
    if type(settings) == "table" then
        for _, secret in ipairs({ settings.auth_token, settings.server_url }) do
            if type(secret) == "string" and #secret >= 4 then
                text = text:gsub(escapePattern(secret), "<redacted>")
            end
        end
        local endpoint = type(settings.server_url) == "string" and url.parse(settings.server_url)
        local host = endpoint and endpoint.host
        if type(host) == "string" and #host >= 3 then
            text = text:gsub(escapePattern(host), "<server>")
        end
    end
    text = text:gsub("[Bb]earer%s+[^%s\"']+", "Bearer <redacted>")
    text = text:gsub("%d+%.%d+%.%d+%.%d+", "<address>")
    text = text:gsub("%c", " ")
    if #text > 200 then text = text:sub(1, 200) .. "…" end
    return text
end

-- The API path alone: no server address, base path, query or identifiers.
function Transport.pathLabel(path)
    path = tostring(path):gsub("[?#].*$", "")
    return (path:gsub("/([^/]+)", function(segment)
        if #segment >= 8 and segment:match("^[%x%-]+$") then return "/<id>" end
    end))
end

local function warn(path, settings, ...)
    local parts = { ... }
    for index = 1, select("#", ...) do parts[index] = Transport.redact(parts[index], settings) end
    logger.warn("Storyteller Home: GET", Transport.pathLabel(path), table.concat(parts, " "))
end

local function safeValidator(value)
    return type(value) == "string" and #value <= 512 and not value:find("[%c]")
        and value or nil
end

local transient = {
    wantread = true, wantwrite = true, timeout = true, closed = true,
    ["connection reset by peer"] = true, ["connection refused"] = true,
    ["network is unreachable"] = true, ["no route to host"] = true,
    ["temporary failure in name resolution"] = true,
}

-- Answers of a server, or the proxy before it, that is busy or restarting: the
-- same request can succeed a moment later. Home's download queue tries such a
-- download again as it does one that lost its connection. 520 to 524 are a proxy's
-- own numbers for a server that did not answer it, or not properly.
local short_fault = { [408] = true, [429] = true, [502] = true, [503] = true, [504] = true,
    [520] = true, [521] = true, [522] = true, [523] = true, [524] = true }

-- The low-level LuaSocket API exposes response headers before streaming the
-- body. It also leaves redirects to the caller, so the bearer token stays on
-- the configured host.
local function get(settings, path, accept, limits, sink, validators, download)
    local endpoint, endpoint_error, endpoint_failure = readEndpoint(settings)
    if not endpoint then
        warn(path, nil, "not sent:", endpoint_error)
        return nil, endpoint_error, endpoint_failure or "setup"
    end

    local connection
    local started = socket.gettime()
    local total_bytes = 0
    -- What the server already said when a later read fails (R80): an error status
    -- line, a body over its size limit, or a complete but empty body is a server
    -- reply, never "offline".
    local reply_code, oversized
    -- The disk or the time limit ended a download's body, not the network.
    local stopped_here, timed_out
    local previous_http_timeout, previous_https_timeout = http.TIMEOUT, https.TIMEOUT
    local wait = math.min(15, limits.seconds)
    http.TIMEOUT, https.TIMEOUT = wait, wait
    local ok, status, result_headers, problem, problem_detail = pcall(function()
        connection = openConnection(endpoint)
        connection:sendrequestline("GET", endpoint.path .. path)
        local request_headers = {
            host = endpoint.host .. (endpoint.port == 443 and "" or ":" .. endpoint.port),
            authorization = "Bearer " .. settings.auth_token,
            accept = accept,
            ["accept-encoding"] = "identity",
            connection = "close",
            ["user-agent"] = http.USERAGENT,
        }
        if validators then
            request_headers["if-none-match"] = safeValidator(validators.etag)
            request_headers["if-modified-since"] = safeValidator(validators.last_modified)
        end
        if download and download.range then
            request_headers.range = "bytes=" .. download.range.offset .. "-"
            request_headers["if-range"] = download.range.etag
        end
        connection:sendheaders(request_headers)
        local code = connection:receivestatusline()
        reply_code = code
        local headers = connection:receiveheaders()
        if code ~= 200 and not (code == 206 and download and download.range) then
            return code, headers
        end
        local bytes = tonumber(headers["content-length"])
        if bytes and (bytes < 1 or bytes > limits.bytes) then
            return code, nil, "invalid", "content-length " .. bytes .. " outside 1.." .. limits.bytes
        end
        if headers["content-encoding"] and headers["content-encoding"] ~= "identity" then
            return code, nil, "invalid", "content-encoding " .. tostring(headers["content-encoding"])
        end
        if download and not download.prepare(code, headers, bytes) then return code, headers end
        -- LuaSocket drops partial bytes on a failed numeric body read before
        -- calling the sink. Observe the first such read on this connection only.
        local stream = download and connection.c
        if stream and stream.receive then
            local receive = stream.receive
            function stream:receive(size, ...)
                if type(size) ~= "number" then return receive(self, size, ...) end
                self.receive = receive
                local data, err, partial = receive(self, size, ...)
                if err and partial and #partial > 0 then download.saw_partial = true end
                return data, err, partial
            end
        end
        connection:receivebody(headers, function(chunk, read_error)
            if not chunk then
                if read_error then return nil, read_error end
                return 1
            end
            total_bytes = total_bytes + #chunk
            if total_bytes > (bytes or limits.bytes) then
                oversized = true
                return nil, "body exceeded its size limit"
            end
            if socket.gettime() - started > limits.seconds then
                timed_out = true
                return nil, "body exceeded its time limit"
            end
            local accepted, sink_error = sink(chunk, total_bytes, bytes, headers)
            if not accepted then stopped_here = true end
            return accepted, sink_error
        end)
        if total_bytes == 0 and not bytes then
            -- The body ended cleanly with nothing in it.
            return code, nil, "invalid", "empty body"
        end
        if total_bytes == 0 or (bytes and total_bytes ~= bytes) then
            error("incomplete response body")
        end
        return code, headers
    end)
    if connection then pcall(connection.close, connection) end
    http.TIMEOUT, https.TIMEOUT = previous_http_timeout, previous_https_timeout
    local elapsed = string.format("after %.1fs, %d body bytes", socket.gettime() - started, total_bytes)
    if not ok and oversized then
        warn(path, settings, "invalid response: HTTP", reply_code, "body over", limits.bytes, "bytes", elapsed)
        return nil, "Storyteller returned an invalid response body.", "error"
    end
    if not ok and type(reply_code) == "number" and reply_code >= 400 then
        -- The status line arrived, then the headers or body stalled: keep the status.
        ok, status, result_headers = true, reply_code, nil
    end
    if not ok then
        -- Name the real cause: DNS, refused connection, TLS, hostname check, timeout,
        -- interrupted body or the time limit.
        warn(path, settings, "network request failed:", status, elapsed)
        if download then
            -- Home keeps a download that lost its connection ("offline", "retry")
            -- in the download queue; one that could not be written is a failure.
            if stopped_here then return nil, "Couldn’t download the book.", "error" end
            if timed_out then return nil, "Couldn’t download the book.", "limit" end
            local cause = type(status) == "table" and status[1] or status
            local retry = total_bytes == 0 and not download.saw_partial and (not reply_code or reply_code == 200
                or (reply_code == 206 and download.range))
                and type(cause) == "string" and transient[cause:lower()]
            return nil, "Couldn’t download the book.", retry and "retry" or "offline"
        end
        return nil, "Storyteller network request failed.", "offline"
    end
    if not status then
        warn(path, settings, "network request failed: no HTTP status line", elapsed)
        return nil, "Storyteller network request failed.", "offline"
    end
    if problem == "invalid" then
        warn(path, settings, "invalid response: HTTP", status, problem_detail or "", elapsed)
        return nil, "Storyteller returned an invalid response body.", "error"
    end
    if status ~= 200 and not (status == 304 and validators)
            and not (download and download.range and (status == 206 or status == 416)) then
        warn(path, settings, "server answered HTTP", status, elapsed)
    end
    if path ~= "/api/v2/books" and (status == 401 or status == 403) then
        -- An expired sign-in stops the whole download queue. A book this account
        -- may not have (403) is that download's own failure.
        return nil, "Storyteller sign-in expired or this account lacks access.",
            download and status == 403 and "error" or "login"
    end
    if status == 401 then
        return nil, "Storyteller rejected the saved sign-in.", "login"
    elseif status == 403 then
        return nil, "This account lacks permission to access this resource.", "error"
    end
    if status ~= 200 and not (status == 304 and validators)
            and not (download and download.range and (status == 206 or status == 416)) then
        -- The server answered, so this is not a network failure: "offline" is kept for
        -- requests that got no reply (Home retries those quietly, with no badge). Only
        -- a download's short server fault counts as a lost connection.
        return nil, "Storyteller returned HTTP " .. tostring(status) .. ".",
            download and short_fault[status] and "offline" or "error"
    end
    return status, result_headers
end

function Transport.catalog(settings)
    local parts = {}
    local status, headers_or_error, failure = get(settings, "/api/v2/books", "application/json",
        { bytes = MAX_CATALOG_BYTES, seconds = 45 }, function(chunk)
            parts[#parts + 1] = chunk
            return 1
        end)
    if status ~= 200 then return nil, headers_or_error, failure end
    local body = table.concat(parts)
    if not body:match("^%s*%[") then
        warn("/api/v2/books", settings, "catalog is not a JSON array,", #body, "bytes")
        return nil, "Unexpected Storyteller catalog."
    end
    local ok, books = pcall(json.decode, body)
    if not ok or type(books) ~= "table" then
        warn("/api/v2/books", settings, "catalog JSON could not be decoded:", ok and type(books) or books)
        return nil, "Couldn’t read the Storyteller catalog."
    end
    return books
end

-- Whose sign-in this is, as the server says it: GET /api/v2/user answers with the
-- account's id, a random UUID that stays the same when the account signs in again
-- or is renamed. Returns a one-way fingerprint of that id and the server's address,
-- so another account, the same name on another server and another address all
-- differ. The answer also has the reader's name and email address: neither leaves
-- this function, and nothing of the answer is logged. An id of another form is no
-- proof, so there is no fingerprint.
function Transport.identity(settings)
    local parts = {}
    local status, problem, failure = get(settings, "/api/v2/user", "application/json",
        { bytes = MAX_ACCOUNT_BYTES, seconds = 10 }, function(chunk)
            parts[#parts + 1] = chunk
            return 1
        end)
    if status ~= 200 then return nil, problem, failure end
    local ok, user = pcall(json.decode, table.concat(parts))
    local id = ok and type(user) == "table" and user.id
    if type(id) ~= "string" or #id ~= 36 or not id:match("^%x+%-%x+%-%x+%-%x+%-%x+$") then
        logger.warn("Storyteller Home: the server named no usable account")
        return nil, "Storyteller named no usable account.", "error"
    end
    local endpoint = readEndpoint(settings)
    return require("ffi/sha2").sha256(table.concat({ "Fern Storyteller account", endpoint.host:lower(),
        endpoint.port, endpoint.path, id:lower() }, "\0"))
end

local function newSha256()
    local ffi = require("ffi")
    ffi.cdef[[
        typedef struct evp_md_ctx_st EVP_MD_CTX;
        typedef struct evp_md_st EVP_MD;
        EVP_MD_CTX *EVP_MD_CTX_new(void);
        void EVP_MD_CTX_free(EVP_MD_CTX *);
        const EVP_MD *EVP_sha256(void);
        int EVP_DigestInit_ex(EVP_MD_CTX *ctx, const EVP_MD *type, void *impl);
        int EVP_DigestUpdate(EVP_MD_CTX *ctx, const void *d, size_t cnt);
        int EVP_DigestFinal_ex(EVP_MD_CTX *ctx, unsigned char *md, unsigned int *s);
    ]]
    local crypto = ffi.loadlib("crypto", "57")
    local ctx = crypto.EVP_MD_CTX_new()
    if ctx == nil then error("could not allocate download digest") end
    ffi.gc(ctx, crypto.EVP_MD_CTX_free)
    if crypto.EVP_DigestInit_ex(ctx, crypto.EVP_sha256(), nil) ~= 1 then
        error("could not start download digest")
    end
    -- chunk: a string, or a buffer with its length.
    return function(chunk, length)
        if chunk then return crypto.EVP_DigestUpdate(ctx, chunk, length or #chunk) == 1 end
        local result = ffi.new("unsigned char[32]")
        if crypto.EVP_DigestFinal_ex(ctx, result, nil) ~= 1 then return nil end
        return (ffi.string(result, 32):gsub(".", function(byte)
            return string.format("%02x", byte:byte())
        end))
    end
end

local function stageCover(settings, path, destination, validators, max_bytes)
    local file = io.open(destination, "wb")
    if not file then return nil, "Couldn’t create the cover file." end
    local status, result, failure = get(settings, path, "image/webp,image/jpeg,image/png",
        { bytes = max_bytes, seconds = 45 }, function(chunk)
            local written, err = file:write(chunk)
            if not written then return nil, err end
            return 1
        end, validators)
    local closed = file:close()
    if status == 304 and closed then os.remove(destination); return false, validators end
    if status ~= 200 or not closed then
        os.remove(destination)
        return nil, status and "Couldn’t save the cover file." or result, failure
    end
    return true, result
end

local function imageFormat(path)
    local file = io.open(path, "rb")
    if not file then return end
    local signature = file:read(12) or ""
    file:close()
    if signature:sub(1, 3) == "\255\216\255" then return "jpg" end
    if signature:sub(1, 8) == "\137PNG\r\n\26\n" then return "png" end
    if signature:sub(1, 4) == "RIFF" and signature:sub(9, 12) == "WEBP" then return "webp" end
end

-- Home's grid uses the small cover (s=352, about 250 × 384). full asks for
-- s=1680, the original up to about the screen's size (a 1045 × 1600 original
-- comes back as is), for the large screens of a book on the Kobo. On failure the third value is get's class ("offline" when the server
-- never answered); an unsupported image is "error".
function Transport.cover(settings, book, validators, destination, full)
    local hash = book.cover_hash
    if type(hash) ~= "string" or #hash ~= 64 or not hash:match("^%x+$") then
        return nil, "No Storyteller cover is available."
    end
    local path = "/api/v2/images/" .. hash .. (full and "?s=1680" or "?s=352")
    local changed, result, failure = stageCover(settings, path, destination, validators,
        full and MAX_FULL_COVER_BYTES or MAX_COVER_BYTES)
    if not changed then return changed, result, failure end
    local extension = imageFormat(destination)
    if not extension then
        os.remove(destination)
        return nil, "Storyteller returned an unsupported cover.", "error"
    end
    return true, {
        etag = safeValidator(result.etag),
        last_modified = safeValidator(result["last-modified"]),
        extension = extension,
    }
end

local function validHash(value)
    if type(value) == "string" and #value == 64 and value:match("^%x+$") then return value:lower() end
end

local function strongETag(value)
    local tag = safeValidator(value)
    if tag and tag:match('^"[^"]+"$') and not tag:find("%s") then return tag end
end

local function clearResume(destination)
    os.remove(destination .. ".resume")
    os.remove(destination .. ".resume.tmp")
end

local function discardDownload(destination)
    os.remove(destination)
    clearResume(destination)
end

local function readResume(destination)
    local file = io.open(destination .. ".resume", "rb")
    if not file then return end
    local data = file:read(1024) or ""
    file:close()
    local etag, hash, size = data:match("^1\n([^\n]+)\n(%x+)\n(%d+)\n$")
    local offset = lfs.attributes(destination, "size")
    size = tonumber(size)
    if strongETag(etag) and validHash(hash) and size and size <= MAX_BOOK_BYTES
            and offset and offset > 0 and offset <= size then
        return { etag = etag, hash = hash, size = size, offset = offset }
    end
end

-- Whether a download can go on from this partial.
function Transport.canResume(destination)
    return readResume(destination) ~= nil
end

local function saveResume(destination, data)
    if not (data.etag and data.hash and data.size) then return end
    local tmp = destination .. ".resume.tmp"
    local file = io.open(tmp, "wb")
    if not file then return end
    local written = file:write("1\n", data.etag, "\n", data.hash, "\n", tostring(data.size), "\n")
    local closed = file:close()
    if written and closed and os.rename(tmp, destination .. ".resume") then return true end
    os.remove(tmp)
end

local function rangeMatches(metadata, headers, bytes)
    local range = headers["content-range"]
    if type(range) ~= "string" then return false end
    local start, finish, total = range:match("^bytes (%d+)%-(%d+)/(%d+)$")
    return tonumber(start) == metadata.offset and tonumber(finish) == metadata.size - 1
        and tonumber(total) == metadata.size and bytes == metadata.size - metadata.offset
        and strongETag(headers.etag) == metadata.etag
        and validHash(headers["x-storyteller-hash"]) == metadata.hash
end

local HASH_CHUNK = 128 * 1024

-- C's fread and ferror, which LuaJIT lets take a Lua file, with one buffer to
-- reuse for the whole file. Nothing when this build lacks them.
local function bufferReader()
    local ok, ffi, fread, ferror = pcall(function()
        local ffi = require("ffi")
        require("ffi/posix_h")
        return ffi, ffi.C.fread, ffi.C.ferror
    end)
    if ok then return ffi.new("uint8_t[?]", HASH_CHUNK), fread, ferror, ffi end
end

local function fileHash(path)
    local ok, digest = pcall(newSha256)
    local buffer, fread, ferror, ffi = bufferReader()
    if not ok then
        -- KOReader's Lua digest takes strings only; the guard frees them.
        local update = require("ffi/sha2").sha256()
        digest = function(chunk, length)
            if not chunk then return update() end
            return update(length and ffi.string(chunk, length) or chunk)
        end
    end
    local file = io.open(path, "rb")
    if not file then return end
    local guard = memoryGuard()
    local good = true
    while true do
        if buffer then
            -- No string per chunk: the digest reads the same buffer each time.
            local count = tonumber(fread(buffer, 1, HASH_CHUNK, file))
            if count > 0 and not digest(buffer, count) then good = false; break end
            if count < HASH_CHUNK then
                if ferror(file) ~= 0 then good = false end
                break
            end
        else
            local chunk, err = file:read(HASH_CHUNK)
            if not chunk then
                if err then good = false end
                break
            end
            if not digest(chunk) then good = false; break end
        end
        guard(HASH_CHUNK)
    end
    local closed = file:close()
    if good and closed then return digest() end
end

local function hasEpubContainer(path)
    -- Use KOReader's ZIP reader instead of seeks from the end of a large file.
    -- It handles ZIP64 and confirms that the response is an EPUB container.
    local archive = require("ffi/archiver").Reader:new()
    if not archive:open(path) then return false end
    local found = false
    while true do
        local entry = archive:next()
        if not entry then break end
        if entry.path == "META-INF/container.xml" and entry.mode == "file" then
            found = true
            break
        end
    end
    archive:close()
    return found
end

local function bookFormat(path, format)
    local file = io.open(path, "rb")
    if not file then return end
    local header = file:read(12) or ""
    file:close()
    if header:sub(1, 4) == "PK\3\4" then
        if format == "audiobook" then return nil, "Storyteller returned a multi-track audiobook archive." end
        if hasEpubContainer(path) then return "epub" end
        return nil, "The downloaded file does not contain a readable EPUB."
    end
    if format ~= "audiobook" then return nil, "Storyteller did not return an EPUB." end
    if header:sub(5, 8) == "ftyp" then return "m4b" end
    local first, second = header:byte(1, 2)
    if header:sub(1, 3) == "ID3" or (first == 255 and second and second >= 224) then
        return "mp3"
    end
    if header:sub(1, 4) == "OggS" then return "ogg" end
    if header:sub(1, 4) == "fLaC" then return "flac" end
    if header:sub(1, 4) == "RIFF" and header:sub(9, 12) == "WAVE" then return "wav" end
    return nil, "Storyteller returned an unsupported audiobook format."
end

local function receiveDownload(settings, accept, path, destination, resume, progress, received)
    local offset, writer, metadata, prepare_error, restart = 0
    local guard = memoryGuard()
    local response, err, failure = get(settings, path, accept,
        { bytes = MAX_BOOK_BYTES, seconds = 30 * 60 }, function(chunk, bytes)
            received()
            local written, write_error = writer:write(chunk)
            if not written then return nil, write_error end
            -- LuaSocket hands over a new string per 2 KB.
            guard(#chunk)
            if progress then progress(offset + bytes, metadata.size) end
            return 1
        end, nil, {
            range = resume,
            prepare = function(code, headers, length)
                if code == 206 then
                    if not rangeMatches(resume, headers, length) then
                        restart = true
                        return false
                    end
                    offset, metadata = resume.offset, resume
                else
                    metadata = { size = length, etag = strongETag(headers.etag),
                        hash = validHash(headers["x-storyteller-hash"]) }
                    if headers["x-storyteller-hash"] and not metadata.hash then
                        prepare_error = "Storyteller returned an invalid file checksum."
                        return false
                    end
                end
                writer = io.open(destination, code == 206 and "ab" or "wb")
                if not writer then
                    prepare_error = "Couldn’t open the download file."
                    return false
                end
                if code == 200 then
                    clearResume(destination)
                    saveResume(destination, metadata)
                end
                return true
            end,
        })
    if writer and not writer:close() then
        return nil, "Couldn’t save the download file."
    end
    if response == 416 or restart then return nil, nil, "restart" end
    if prepare_error or not response then return nil, prepare_error or err, failure end
    return metadata
end

-- report_progress(bytes, total): also told the bytes of an earlier partial.
-- report_accepted(): once, when the server sends the first data of this download.
function Transport.download(settings, book, destination, report_progress, report_accepted)
    local uuid, format = book.uuid, book.format
    if type(uuid) ~= "string" or not uuid:match("^[%w%-]+$") or #uuid > 64
            or (format ~= "readaloud" and format ~= "ebook" and format ~= "audiobook") then
        return nil, "This Storyteller edition cannot be downloaded."
    end
    local expected = tonumber(book.file_size)
    if expected and expected > MAX_BOOK_BYTES then return nil, "This book is too large for the Kobo storage format." end
    local accept = format == "audiobook" and "audio/*,application/octet-stream" or "application/epub+zip"
    local path = "/api/v2/books/" .. uuid .. "/files?format=" .. format
    local last_update
    local function progress(bytes, total)
        local now = socket.gettime()
        if report_progress and (not last_update or now - last_update >= 0.5) then
            report_progress(bytes, total or expected)
            last_update = now
        end
    end
    local function received()
        local report = report_accepted
        report_accepted = nil
        if report then report() end
    end
    local resume = readResume(destination)
    if not resume then discardDownload(destination) end
    local metadata, err, failure
    if resume and resume.offset == resume.size then
        metadata = resume
    else
        if resume then progress(resume.offset, resume.size) end
        local retried = false
        while true do
            metadata, err, failure = receiveDownload(settings, accept, path, destination, resume, progress, received)
            if failure == "restart" and resume then
                discardDownload(destination)
                resume, last_update = nil, nil
            elseif failure == "retry" and not retried then
                retried = true
                -- A full response to a range request may have truncated the partial.
                resume = readResume(destination)
            else
                break
            end
        end
    end
    if not metadata then
        local checkpoint = readResume(destination)
        if not checkpoint then discardDownload(destination) end
        -- The time limit loses nothing with a checkpoint: the next try goes on
        -- from there. Without one it would start from zero, again and again.
        if failure == "limit" then failure = checkpoint and "offline" or "error" end
        -- The third value is get's failure kind: "offline" or "retry" when the
        -- server never answered, the body broke off, the server had a short
        -- fault, or the time limit left a checkpoint; "login" when the sign-in
        -- expired.
        return nil, err or "Storyteller download failed.", failure
    end
    if metadata.size and lfs.attributes(destination, "size") ~= metadata.size then
        if not readResume(destination) then discardDownload(destination) end
        return nil, "The Storyteller download is incomplete. Tap the book to retry."
    end
    if metadata.hash and fileHash(destination) ~= metadata.hash then
        discardDownload(destination)
        return nil, "The Storyteller download failed its checksum."
    end
    local extension, format_error = bookFormat(destination, format)
    if not extension then
        discardDownload(destination)
        return nil, format_error
    end
    -- Keep the validated checkpoint until the caller publishes the file.
    return true, extension
end

return Transport
