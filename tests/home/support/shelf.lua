-- The whole of Storyteller on Home: the cover grid's patch sets it up as it does on the Kobo, its worker talks to
-- the server of support/server.lua, and downloads land in a real folder. Workers run inside the test, at once.
--   local L = T.use("shelf")(options)    a signed-in reader and three local books, before Fern starts
--       options.server_url, .size        the account's address; the size the catalog gives for its books
--   The library's list, Cover browser's database, images, the network manager, the ZIP reader and the clock
--   (os.time too) are stand-ins. What Home writes is in real files.
--   L.start()                   Fern starts and shows Home; the catalog has arrived
--   L.home, L.server, L.k       support/grid.lua, support/server.lua, T.koreader's result; L.sheets  support/sheets.lua
--   L.books                     the catalog: { uuid, title, place in the series Tides or nil }, in order; L.titles()  the tiles, "a | b"
--   L.tap(title), L.hold(title) a finger on a book's tile; L.run()  the running workers' results arrive
--   L.controller()              what Home's file chooser holds; L.network  what the network manager says
--   L.downloads()               how many books the server was asked for
--   L.hold_workers = true       workers started from now on stay alive; L.workers  { pid, running, killed }
--   L.opened                    the files Home asked stock to open: no reader starts; L.read(path), L.write(path, text)  files in the library, L.path
local ffi = require("ffi")
ffi.cdef[[ int mkdir(const char *path, unsigned int mode); ]]

return function(T)
    return function(options)
        options = options or {}
        local k = T.koreader({ ui = "stock", settings = { show_parent_folder = false } })
        local home, server = T.use("grid"), T.use("server")
        server.use_archiver()
        T.use("widgets").IconWidget._render = function(icon) -- a tinted glyph is read
            icon._bb = require("ffi/blitbuffer").new(icon.width, icon.height)
        end
        local L = { k = k, home = home, server = server, workers = {}, opened = {}, network = { connected = true },
            path = home.data .. "/library",
            books = { { "11111111-2222-3333-4444-555555555555", "Tidewater" }, { "22222222-3333-4444-5555-666666666666", "Undertow" } } }
        k.settings.storyteller_sync = { server_url = options.server_url or server.settings.server_url, auth_token = server.settings.auth_token }

        require("logger").warn = function(...) server.logged[#server.logged + 1] = { ... } end

        -- Real files, all of them below the data folder.
        home.path = L.path
        home.addBooks(3, L.path)
        require("util").makePath = function(folder)
            for i = #home.data + 2, #folder do if folder:sub(i, i) == "/" then ffi.C.mkdir(folder:sub(1, i - 1), 448) end end
            ffi.C.mkdir(folder, 448)
            return true
        end
        require("util").makePath(L.path)
        local names = 0
        os.tmpname = function() names = names + 1; return home.data .. "/worker" .. names end
        -- The time of day is the scene's clock too, so a slow computer changes nothing.
        local rename, time, date = os.rename, os.time, os.date
        os.time = function(moment) if moment then return time(moment) end; return math.floor(k.clock / 1000000) end
        os.date = function(format, moment) return date(format, moment or os.time()) end
        os.rename = function(from, to) -- a file moved into the library is on Home's list
            local ok, err = rename(from, to)
            if ok and to:sub(1, #L.path + 1) == L.path .. "/" then home.files[to] = "file" end
            return ok, err
        end
        T.atexit(function() os.rename, os.time, os.date = rename, time, date end)
        function L.read(path)
            local file = io.open(path, "rb")
            if not file then return nil end
            local text = file:read("*a")
            file:close()
            return text
        end
        function L.write(path, text)
            local file = assert(io.open(path, "wb"))
            file:write(text)
            file:close()
            home.files[path] = "file"
        end

        -- Workers, and the network.
        local util = require("ffi/util")
        util.df = function() return 1e12, 1e12 end
        util.runInSubProcess = function(task)
            local worker = { pid = 90000000 + #L.workers, running = L.hold_workers }
            L.workers[#L.workers + 1] = worker
            if not worker.running then task() end
            return worker.pid
        end
        local function find(pid) for _, worker in ipairs(L.workers) do if worker.pid == pid then return worker end end end
        util.isSubProcessDone = function(pid) return not find(pid).running end
        package.loaded.ffi = setmetatable({ os = "Other", C = setmetatable({
            getpid = function() return 1 end,
            kill = function(pid) local worker = find(pid); worker.killed, worker.running = true, false end,
        }, { __index = ffi.C }) }, { __index = ffi })
        T.atexit(function() package.loaded.ffi = ffi end)
        T.module("ui/network/manager", { isWifiOn = function() return L.network.connected end, isConnected = function() return L.network.connected end,
            willRerunWhenConnected = function(_, callback) L.network.waiting = callback end })

        local sha256 = require("ffi/sha2").sha256
        server.answer = function(request)
            if request.path:find("/api/v2/user$") then
                return { chunks = { '{"id":"0a1b2c3d-1111-4222-8333-444455556666"}' } }
            end
            if request.path:find("/api/v2/books$") then
                local catalog = {}
                for i, book in ipairs(L.books) do
                    catalog[i] = { uuid = book[1], title = book[2], authors = { { name = "Ada Example" } },
                        series = book[3] and { { name = "Tides", position = book[3] } } or nil,
                        readaloud = { status = "ALIGNED", filepath = "book.epub", fileSize = options.size or #server.EPUB } }
                end
                return { chunks = { require("json").encode(catalog) } }
            end
            return { headers = { ["content-length"] = #server.EPUB, ["x-storyteller-hash"] = sha256(server.EPUB), etag = '"1"' }, chunks = { server.EPUB } }
        end
        function L.downloads()
            local count = 0
            for _, request in ipairs(server.requests) do if request.path:find("/files?", 1, true) then count = count + 1 end end
            return count
        end

        function L.start()
            home.link("patches")
            home.start()
            L.sheets = T.use("sheets")
            require("apps/filemanager/filemanagerutil").openFile = function(_, path) L.opened[#L.opened + 1] = path end
            home.show()
            L.run()
        end
        function L.run()
            home.paint()
            k.ui.advance(2)
            home.paint()
        end
        function L.controller() return home.chooser()._storyteller_home end
        function L.titles()
            local titles = {}
            for i, tile in ipairs(home.tiles()) do titles[i] = tile.entry.storyteller_book and tile.entry.storyteller_book.title or tile.entry.text end
            return table.concat(titles, " | ")
        end
        local Event, Geom = require("ui/event"), require("ui/geometry")
        local function touch(ges, title)
            for _, tile in ipairs(home.tiles()) do
                local entry = tile.entry
                if entry.text == title or entry.storyteller_book and entry.storyteller_book.title == title then
                    local at = tile.dimen
                    k.ui.manager:sendEvent(Event:new("Gesture", { ges = ges, time = 0,
                        pos = Geom:new{ x = at.x + math.floor(at.w / 2), y = at.y + math.floor(at.h / 2), w = 0, h = 0 } }))
                    return k.ui.tick()
                end
            end
            error(title .. " is not on Home: " .. L.titles(), 2)
        end
        function L.tap(title) touch("tap", title) end
        function L.hold(title) touch("hold", title) end
        return L
    end
end
