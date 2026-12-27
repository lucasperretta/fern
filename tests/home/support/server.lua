-- A stand-in for Storyteller behind the library's socket, TLS and HTTP modules: the real StorytellerHomeTransport.lua
-- sends its requests here. Ask for it after T.koreader().
--   S.settings            the account it accepts, https://storyteller.example/base/
--   S.answer = case       what each request gets; S.queue = { case, … }  answers for the next ones, in order
--   S.requests            { method, path, headers }, in order; S.request  the last one; S.opened  connections tried;
--                         S.unverified  those that would not check the server's certificate
--   S.clock               seconds on the server's clock; it moves a little at every look
--   S.load()              the transport module; S.logged  its warnings
--   S.EPUB                a small body that passes for an EPUB, for S.use_archiver()
-- A case: code (200), headers, chunks (the body), cert (the name in the certificate; the right one unless given),
--   raise         the connection fails with this error        headers_raise, body_raise   it breaks there
--   partial_read  the first body read fails with these bytes  read_error   the body ends with an error
--   stall         seconds the body takes                      generate(sink)   writes the body itself
-- or a function that gets the request and returns such a case.
return function(T)
    assert(T.k, 'call T.koreader() before T.use("server")')
    local host = "storyteller.example"
    local S = { requests = {}, logged = {}, opened = 0, unverified = 0, clock = 100, answer = {},
        settings = { server_url = "https://" .. host .. "/base/", auth_token = "mock-auth" } }

    T.module("socket", { gettime = function() S.clock = S.clock + 0.01; return S.clock end })
    package.loaded["socket.url"] = nil -- stock's own
    local case
    T.module("ssl.https", { TIMEOUT = 60, tcp = function(params)
        if params.verify ~= "peer" or params.cafile ~= "data/ca-bundle.crt" then S.unverified = S.unverified + 1 end
        return function()
            local cert = case.cert or { dNSName = { "*.example" } }
            return { connect = function() return true end, close = function() return true end,
                getpeercertificate = function()
                    return { extensions = function() return { ["2.5.29.17"] = cert } end }
                end }
        end
    end })
    T.module("socket.http", { TIMEOUT = 60, USERAGENT = "Test", open = function(name, port, create)
        S.opened = S.opened + 1
        local pick = S.queue and table.remove(S.queue, 1) or S.answer
        case = type(pick) == "table" and pick or {}
        -- LuaSocket's try() raises its error wrapped in a table.
        if case.raise then error(case.raise, 0) end
        local socket = create()
        assert(socket:connect(name, port))
        function socket.receive(_, size)
            if not size then return "1000" end
            return nil, "wantread", case.partial_read
        end
        local request
        return {
            c = socket,
            close = function() return true end,
            sendrequestline = function(_, method, path) request = { host = name, method = method, path = path } end,
            sendheaders = function(_, headers)
                request.headers = headers
                S.request, S.requests[#S.requests + 1] = request, request
                if type(pick) == "function" then case = pick(request) end
            end,
            receivestatusline = function() return case.code or 200 end,
            receiveheaders = function()
                if case.headers_raise then error(case.headers_raise, 0) end
                return case.headers or {}
            end,
            receivebody = function(self, headers, sink)
                if case.partial_read then
                    -- Stock LuaSocket discards the third return value on an error, before any bytes reach the sink.
                    if headers["transfer-encoding"] then self.c:receive() end
                    local _, err = self.c:receive(4096)
                    error({ err }, 0)
                end
                if case.stall then S.clock = S.clock + case.stall end
                if case.generate then case.generate(sink) end
                for _, chunk in ipairs(case.chunks or {}) do assert(sink(chunk)) end
                if case.body_raise then error(case.body_raise, 0) end
                if case.read_error then return assert(sink(nil, "interrupted")) end
                assert(sink(nil))
            end,
        }
    end })

    S.EPUB = "PK\3\4" .. "META-INF/container.xml" .. ("x"):rep(120) .. "PK\5\6" .. ("\0"):rep(18)
    -- The ZIP reader is a C library: a file with the two marks of S.EPUB has the one entry that matters.
    function S.use_archiver()
        T.module("ffi/archiver", { Reader = { new = function()
            local entries
            return {
                open = function(_, path)
                    local file = assert(io.open(path, "rb"))
                    local bytes = file:read("*a")
                    file:close()
                    local epub = bytes:find("META-INF/container.xml", 1, true) and bytes:find("PK\5\6", 1, true)
                    entries = epub and { { path = "META-INF/container.xml", mode = "file" } } or {}
                    return true
                end,
                next = function() return table.remove(entries) end,
                close = function() end,
            }
        end } })
    end
    function S.load()
        require("logger").warn = function(...)
            local parts = {}
            for i = 1, select("#", ...) do parts[i] = tostring((select(i, ...))) end
            S.logged[#S.logged + 1] = table.concat(parts, " ")
        end
        return dofile(T.repo .. "/patches/storyteller-home/StorytellerHomeTransport.lua")
    end
    return S
end
