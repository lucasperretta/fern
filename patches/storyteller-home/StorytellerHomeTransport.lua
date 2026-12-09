-- Authenticated, blocking I/O for the Storyteller Home worker processes.
local http = require("socket.http")
local https = require("ssl.https")
local json = require("json")
local lfs = require("libs/libkoreader-lfs")
local socket = require("socket")
local url = require("socket.url")

local Transport = {}

local CA_FILE = "data/ca-bundle.crt"
local MAX_CATALOG_BYTES = 24 * 1024 * 1024
local MAX_COVER_BYTES = 4 * 1024 * 1024
-- Kobo's FAT32 user storage cannot hold a single file at or above 4 GiB.
local MAX_BOOK_BYTES = 4 * 1024 * 1024 * 1024 - 1

local function readEndpoint(settings)
    if type(settings) ~= "table" or type(settings.server_url) ~= "string"
            or type(settings.auth_token) ~= "string" or settings.auth_token == ""
            or settings.auth_token:find("[%s%c]") or settings.server_url:find("[%s%c]") then
        return nil, "Storyteller login required."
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

local function safeValidator(value)
    return type(value) == "string" and #value <= 512 and not value:find("[%c]")
        and value or nil
end

-- The low-level LuaSocket API exposes response headers before streaming the
-- body. It also leaves redirects to the caller, so the bearer token stays on
-- the configured host.
local function get(settings, path, accept, limits, sink, validators, download)
    local endpoint, endpoint_error = readEndpoint(settings)
    if not endpoint then return nil, endpoint_error, "setup" end

    local connection
    local started = socket.gettime()
    local total_bytes = 0
    local previous_http_timeout, previous_https_timeout = http.TIMEOUT, https.TIMEOUT
    http.TIMEOUT, https.TIMEOUT = 15, 15
    local ok, status, result_headers, problem = pcall(function()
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
        local headers = connection:receiveheaders()
        if code ~= 200 and not (code == 206 and download and download.range) then
            return code, headers
        end
        local bytes = tonumber(headers["content-length"])
        if bytes and (bytes < 1 or bytes > limits.bytes) then
            return code, nil, "invalid"
        end
        if headers["content-encoding"] and headers["content-encoding"] ~= "identity" then
            return code, nil, "invalid"
        end
        if download and not download.prepare(code, headers, bytes) then return code, headers end
        connection:receivebody(headers, function(chunk, read_error)
            if not chunk then
                if read_error then return nil, read_error end
                return 1
            end
            total_bytes = total_bytes + #chunk
            if total_bytes > (bytes or limits.bytes) or socket.gettime() - started > limits.seconds then
                return nil, "body exceeded its size or time limit"
            end
            return sink(chunk, total_bytes, bytes, headers)
        end)
        if total_bytes == 0 or (bytes and total_bytes ~= bytes) then
            error("incomplete response body")
        end
        return code, headers
    end)
    if connection then pcall(connection.close, connection) end
    http.TIMEOUT, https.TIMEOUT = previous_http_timeout, previous_https_timeout
    if not ok or not status then return nil, "Storyteller network request failed.", "offline" end
    if problem == "invalid" then
        return nil, "Storyteller returned an invalid response body.", "error"
    end
    if path ~= "/api/v2/books" and (status == 401 or status == 403) then
        return nil, "Storyteller login expired or this account lacks access.", "login"
    end
    if status == 401 then
        return nil, "Storyteller rejected the saved login.", "login"
    elseif status == 403 then
        return nil, "This account lacks permission to access this resource.", "error"
    end
    if status ~= 200 and not (status == 304 and validators)
            and not (download and download.range and (status == 206 or status == 416)) then
        return nil, "Storyteller returned HTTP " .. tostring(status) .. ".", status >= 500 and "offline" or "error"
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
    if not body:match("^%s*%[") then return nil, "Unexpected Storyteller catalog." end
    local ok, books = pcall(json.decode, body)
    if not ok or type(books) ~= "table" then
        return nil, "Could not read the Storyteller catalog."
    end
    return books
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
    return function(chunk)
        if chunk then return crypto.EVP_DigestUpdate(ctx, chunk, #chunk) == 1 end
        local result = ffi.new("unsigned char[32]")
        if crypto.EVP_DigestFinal_ex(ctx, result, nil) ~= 1 then return nil end
        return (ffi.string(result, 32):gsub(".", function(byte)
            return string.format("%02x", byte:byte())
        end))
    end
end

local function stageCover(settings, path, destination, validators)
    local file = io.open(destination, "wb")
    if not file then return nil, "Could not create the cover file." end
    local status, result = get(settings, path, "image/webp,image/jpeg,image/png",
        { bytes = MAX_COVER_BYTES, seconds = 45 }, function(chunk)
            local written, err = file:write(chunk)
            if not written then return nil, err end
            return 1
        end, validators)
    local closed = file:close()
    if status == 304 and closed then os.remove(destination); return false, validators end
    if status ~= 200 or not closed then
        os.remove(destination)
        return nil, status and "Could not save the cover file." or result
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

function Transport.cover(settings, book, validators, destination)
    local hash = book.cover_hash
    if type(hash) ~= "string" or #hash ~= 64 or not hash:match("^%x+$") then
        return nil, "No Storyteller cover is available."
    end
    local path = "/api/v2/images/" .. hash .. "?s=352"
    local changed, result = stageCover(settings, path, destination, validators)
    if not changed then return changed, result end
    local extension = imageFormat(destination)
    if not extension then
        os.remove(destination)
        return nil, "Storyteller returned an unsupported cover."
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

local function fileHash(path)
    local ok, digest = pcall(newSha256)
    if not ok then digest = require("ffi/sha2").sha256() end
    local file = io.open(path, "rb")
    if not file then return end
    local good = true
    while true do
        local chunk, err = file:read(128 * 1024)
        if not chunk then
            if err then good = false end
            break
        end
        if not digest(chunk) then good = false; break end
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

local function receiveDownload(settings, accept, path, destination, resume, progress)
    local offset, writer, metadata, prepare_error, restart = 0
    local response, err = get(settings, path, accept,
        { bytes = MAX_BOOK_BYTES, seconds = 30 * 60 }, function(chunk, bytes)
            local written, write_error = writer:write(chunk)
            if not written then return nil, write_error end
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
                    prepare_error = "Could not open the download file."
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
        return nil, "Could not save the download file."
    end
    if response == 416 or restart then return nil, nil, true end
    if prepare_error or not response then return nil, prepare_error or err end
    return metadata
end

function Transport.download(settings, book, destination, report_progress)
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
    local resume = readResume(destination)
    if not resume then discardDownload(destination) end
    local metadata, err, restart
    if resume and resume.offset == resume.size then
        metadata = resume
    else
        if resume then progress(resume.offset, resume.size) end
        metadata, err, restart = receiveDownload(settings, accept, path, destination, resume, progress)
        if restart then
            discardDownload(destination)
            last_update = nil
            metadata, err = receiveDownload(settings, accept, path, destination, nil, progress)
        end
    end
    if not metadata then
        if not readResume(destination) then discardDownload(destination) end
        return nil, err or "Storyteller download failed."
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
