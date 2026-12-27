-- A Storyteller account's covers on the Kobo, in a real folder, and stand-ins for what shows them: images that
-- only know their size and file, sidecars with a Book link, and Cover browser's book records.
-- Ask for it after T.koreader() or T.use("panel").
--   C.account(address, token)   signs in; returns the account's folder. C.catalog(folder, books)
--                               and C.downloads(folder, books) write its two lists
--   C.write(path, text), C.read(path)   files; C.times[path] = seconds  when one was changed (1)
--   C.sidecars[path] = uuid     the Book link saved with a book
--   C.image(w, h, path)         an image; C.sizes[path]  the size a file has when decoded (C.size)
--   C.decoded                   files decoded, in order; C.slow  what one takes, in ms (0); C.freed  how many images were freed
--   C.opened                    books stock opened for the cover inside their file, in order
--   C.records[path]             what Cover browser knows of a book; C.browser  its module, C.looked  how often asked
--   C.load()                    the patch, from its start; returns FernStorytellerCover.lua
local ffi = require("ffi")
ffi.cdef[[ int mkdir(const char *path, unsigned int mode); ]]

return function(T)
    local C = { data = T.folder(), times = {}, sidecars = {}, sizes = {}, size = { 1200, 1800 }, decoded = {},
        slow = 0, freed = 0, opened = {}, records = {}, looked = 0 }
    local json = require("json")
    require("logger").warn = function() end

    local function makePath(folder)
        for i = #C.data + 2, #folder do if folder:sub(i, i) == "/" then ffi.C.mkdir(folder:sub(1, i - 1), 448) end end
        ffi.C.mkdir(folder, 448)
        return true
    end
    function C.write(path, text)
        makePath(path:match("^(.*)/"))
        local file = assert(io.open(path, "wb"))
        file:write(text)
        file:close()
    end
    function C.read(path)
        local file = io.open(path, "rb")
        if not file then return nil end
        local text = file:read("*a")
        file:close()
        return text
    end
    require("util").makePath = makePath
    require("libs/libkoreader-lfs").attributes = function(path, field)
        if not C.read(path) then return nil end
        local found = { mode = "file", modification = C.times[path] or 1 }
        if field then return found[field] end
        return found
    end
    require("datastorage").getDataDir = function() return C.data end

    T.module("ffi/sha2", { sha256 = function(text) return (text:gsub("[^%w]", "_")) end })
    function C.account(address, token)
        G_reader_settings:saveSetting("storyteller_sync", { server_url = address, auth_token = token })
        return C.data .. "/cache/storyteller-home/" .. ((address .. "\0" .. token):gsub("[^%w]", "_")) .. "/"
    end
    local function newer(path) C.times[path] = (C.times[path] or 0) + 1 end
    function C.catalog(folder, books)
        C.write(folder .. "catalog.json", json.encode({ books = books }))
        newer(folder .. "catalog.json")
    end
    function C.downloads(folder, books) C.write(folder .. "downloads.json", json.encode(books)) end

    T.module("docsettings", {
        findSidecarFile = function(_, path) return C.sidecars[path] and path .. ".sdr/metadata.lua" end,
        findCustomCoverFile = function() end,
        findCustomMetadataFile = function() end,
        open = function(_, path)
            return { readSetting = function(_, key) if key == "storyteller_book_uuid" then return C.sidecars[path] end end }
        end,
    })

    function C.image(w, h, path)
        local image = { w = w, h = h, path = path }
        function image:getWidth() return self.w end
        function image:getHeight() return self.h end
        function image:copy() return C.image(self.w, self.h, self.path) end
        function image:free() C.freed = C.freed + 1 end
        function image:writePNG(file)
            C.write(file, self.w .. "x" .. self.h)
            C.sizes[file] = { self.w, self.h }
        end
        return image
    end
    T.module("ui/renderimage", {
        renderImageFile = function(_, path)
            C.decoded[#C.decoded + 1] = path
            T.k.clock = T.k.clock + C.slow * 1000
            local size = C.sizes[path] or C.size
            return C.image(size[1], size[2], path)
        end,
        scaleBlitBuffer = function(_, image, w, h, free)
            if free then image:free() end
            return C.image(w, h, image.path)
        end,
    })
    -- Stock's own way to a book's cover: the one inside its file.
    C.BookInfo = T.module("apps/filemanager/filemanagerbookinfo", {
        getCoverImage = function(_, document, file)
            local book = tostring(file or document and document.file)
            C.opened[#C.opened + 1] = book
            return C.image(10, 10, "file of " .. book)
        end })
    function C.newBrowser()
        C.browser = T.module("bookinfomanager", {
            getBookInfo = function(_, path, with_cover)
                C.looked = C.looked + 1
                local record = C.records[path]
                if not record then return nil end
                local info = {}
                for key, value in pairs(record) do info[key] = value end
                if with_cover and record.has_cover then info.cover_bb = C.image(record.cover_w, record.cover_h, "record of " .. path) end
                return info
            end,
            isCachedCoverInvalid = function() return true end,
            extractBookInfo = function() end,
        })
        return C.browser
    end
    C.newBrowser()
    local plugins = T.use("registry")
    C.plugins = plugins
    function C.load()
        package.loaded.fern_storyteller_cover = nil
        plugins.functions.coverbrowser = nil
        T.patch("2-fern-storyteller-covers")
        plugins.run("coverbrowser", {})
        return package.loaded.fern_storyteller_cover
    end
    return C
end
