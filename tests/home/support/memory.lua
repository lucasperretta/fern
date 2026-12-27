-- The Lua heap of a download worker: as much live memory as Fern has, books of any size as LuaSocket delivers
-- them, and digests that only look at what they are handed. Files are real.
--   M.start(heap)          loads the transport with this many KB of live objects around it: M.transport
--   M.download(size, format, headers)   downloads a book of this many bytes: an EPUB, or for an "ebook" nothing
--                          that Fern can read. Returns what the transport does
--   M.file                 where the book goes; M.present(path)  is it there
--   M.peak                 KB the heap grew by since the download began, or since its first byte was hashed
--   M.CHECKSUM             the answer of both digests; M.system = false  only KOReader's own is there
--   M.hashed, M.strings, M.buffers   bytes hashed, and how many strings and buffers they came in
--   M.library              the system library that was asked for
--   M.live()               Fern's objects are all still there
return function(T)
    local ffi, S = require("ffi"), T.use("server")
    local M = { file = T.folder() .. "/download", CHECKSUM = ("5a"):rep(32), system = true, peak = 0 }
    S.use_archiver()
    require("libs/libkoreader-lfs").attributes = function(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        local size = file:seek("end")
        file:close()
        return size
    end
    function M.present(path)
        local file = io.open(path, "rb")
        if file then file:close() end
        return file ~= nil
    end

    local heap, objects = {}, 0
    function M.start(size)
        M.transport = S.load()
        local empty = collectgarbage("count")
        while collectgarbage("count") - empty < size do
            objects = objects + 1
            heap[objects] = { objects, tostring(objects), function() return objects end, { a = objects, b = {} } }
        end
        collectgarbage() -- settles the collector's own idea of the heap
    end
    function M.live() return #heap == objects and objects > 0 end

    local base
    local function measure()
        collectgarbage()
        base, M.peak = collectgarbage("count"), 0
    end
    local function sample() M.peak = math.max(M.peak, collectgarbage("count") - base) end
    -- Distinct 2 KB strings.
    local function body(size, head, tail)
        return function(sink)
            local sent, index = 0, 0
            while sent < size do
                index = index + 1
                local chunk = ("%08d"):format(index):rep(256)
                if index == 1 then chunk = head .. chunk:sub(#head + 1) end
                if sent + #chunk >= size then chunk = chunk:sub(1, #chunk - #tail) .. tail end
                assert(sink(chunk))
                sent = sent + #chunk
                sample()
            end
        end
    end
    function M.download(size, format, headers)
        headers = headers or {}
        headers["content-length"] = size
        local readable = format ~= "ebook"
        S.answer = { headers = headers, generate = body(size, readable and S.EPUB:sub(1, 26) or "", readable and S.EPUB:sub(-22) or "") }
        os.remove(M.file .. ".resume")
        M.hashed, M.strings, M.buffers = 0, 0, 0
        measure()
        return M.transport.download(S.settings, { uuid = "aa-56", format = format }, M.file)
    end

    local seen
    local function take(data, length)
        if M.hashed == 0 then measure(); seen = {} end
        if type(data) == "cdata" then
            local address = tonumber(ffi.cast("uintptr_t", data))
            if not seen[address] then seen[address], M.buffers = true, M.buffers + 1 end
        else
            M.strings = M.strings + 1
        end
        M.hashed = M.hashed + length
        sample()
    end
    local crypto = {
        EVP_MD_CTX_new = function() return ffi.new("int[1]") end,
        EVP_MD_CTX_free = function() end,
        EVP_sha256 = function() return nil end,
        EVP_DigestInit_ex = function() return 1 end,
        EVP_DigestUpdate = function(_, data, length) take(data, length); return 1 end,
        EVP_DigestFinal_ex = function(_, result) ffi.fill(result, 32, 0x5a); return 1 end,
    }
    ffi.loadlib = function(name, version)
        M.library = name .. " " .. version
        return M.system and crypto or error("not on this device")
    end
    require("ffi/sha2").sha256 = function()
        return function(part)
            if not part then return M.CHECKSUM end
            take(part, #part)
            return true
        end
    end
    return M
end
