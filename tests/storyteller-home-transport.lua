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
function web.open(name, port, create)
    if queued then scenario = table.remove(queued, 1); if #queued == 0 then queued = nil end end
    local socket = create()
    assert(socket:connect(name, port))
    return {
        close = function() return true end,
        sendrequestline = function(_, method, path) request = { method = method, path = path } end,
        sendheaders = function(_, headers) request.headers = headers; requests[#requests+1] = request end,
        receivestatusline = function() return scenario.code or 200 end,
        receiveheaders = function() return scenario.headers or {} end,
        receivebody = function(_, _, sink)
            for _, chunk in ipairs(scenario.chunks or {}) do assert(sink(chunk)) end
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
assert(not transport.cover(settings, cover, nil, file) and not io.open(file, "rb"))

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
        read_error = true,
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

scenario = interrupted('"edition-1"')
assert(not transport.download(settings, book, file))
assert(content(file) == epub:sub(1, 80) and present(file .. ".resume"))
scenario = partial(80, '"edition-1"')
local first_progress
assert(transport.download(settings, book, file, function(bytes) first_progress = first_progress or bytes end))
assert(request.headers.range == "bytes=80-" and request.headers["if-range"] == '"edition-1"')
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
print("Storyteller Home transport tests passed (resume, fallback, checksum, EPUB validation)")
