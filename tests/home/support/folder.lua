-- A folder of books on Home, opened as the Home folder view, on the cover grid's world (tests/support/grid.lua).
--   local F = T.use("folder")   after T.koreader({ ui = "stock" })
--   F.SEA, F.TIDES, F.LATE      the folder, its first book, and a book whose cover Home has not read yet
--   F.open(); F.panel()         opens the folder with a tap on Home; the open sheet. F.view() is its cover grid
--   F.gesture(ges, rect, direction); F.press(key)   input in the middle of a rectangle, or from a button
--   F.item(path)                the folder's own record of a book: _fern_bounds is its cover on the screen; and its index
--   F.draw()                    draws what waits; F.sent then has its refreshes { x, y, w, h, mode, dither }
--   F.asked()                   the refreshes the open folder asked for since the last call, in the same form: as
--                               asked, before stock aligns them to its blocks or joins them with others
--   F.extracting                the covers a background job reads, nil for none. F.jobs lists the jobs started, each
--                               by its books' names in order; F.stopped counts those another job ended, as in stock
--   F.unfinished[path] = true   the job has begun this book: it has a row in the database, and no cover yet
--   F.ignored[path] = "Y"       Ignore cover; F.written[text]  the font size a tile's text was made with
return function(T)
    local k, home, W = T.k, T.use("grid"), T.use("widgets")
    local Event, Geom, Key = require("ui/event"), require("ui/geometry"), require("device/key")
    local books, SEA = require("bookinfomanager"), "/library/Sea"
    local F = { jobs = {}, stopped = 0, unfinished = {}, SEA = SEA, TIDES = SEA .. "/Atides.epub", LATE = SEA .. "/Blate.epub", ignored = {}, written = {}, sent = {} }

    -- Two books and a folder first, then 22 more books: 25 things, three pages of 4 × 3, one book on the last.
    home.addBooks(5)
    home.addBooks(22, SEA)
    home.files[F.TIDES], home.files[F.LATE], home.files[SEA .. "/Short pieces"] = "file", "file", "directory"
    home.addBooks(8, SEA .. "/Short pieces")
    for i = 1, 3 do home.files[SEA .. "/Short pieces/part" .. i] = "directory" end

    home.covers[F.LATE] = false
    local getBookInfo = books.getBookInfo
    local ignored_metadata = {}
    function books:getBookInfo(path, with_cover)
        local info = getBookInfo(self, path, with_cover)
        if F.unfinished[path] then return { in_progress = 1LL } end -- the database counts in 64 bits
        if info then
            info.ignore_cover, info.ignore_meta, info.in_progress = F.ignored[path], ignored_metadata[path], 0LL
        end
        return info
    end
    function books:extractInBackground(list)
        if F.extracting then F.stopped = F.stopped + 1 end
        F.extracting = list
        local names = {}
        for i, book in ipairs(list) do names[i] = book.filepath:match("([^/]+)%.%w+$") end
        F.jobs[#F.jobs + 1] = table.concat(names, " ")
        return true
    end
    function books:isExtractingInBackground() return F.extracting ~= nil end
    function books:setBookInfoProperties(path, properties)
        if properties.ignore_cover ~= nil then F.ignored[path] = properties.ignore_cover or nil end
        if properties.ignore_meta ~= nil then ignored_metadata[path] = properties.ignore_meta or nil end
    end

    for _, mode in ipairs({ "UI", "Partial", "FlashUI", "FlashPartial", "Full", "NoMergeUI", "NoMergePartial" }) do
        k.screen["refresh" .. mode .. "Imp"] = function(_, x, y, w, h, dither)
            local region = Geom:new{ x = x, y = y, w = w, h = h }
            region.mode, region.dither = mode, dither and true or false
            F.sent[#F.sent + 1] = region
        end
    end
    k.screen.hw_dithering = true
    home.start()
    T.patch("2-kobo-home-sheets")
    T.patch("2-fern-library-folder")
    local newText = W.TextBoxWidget.new
    function W.TextBoxWidget:new(options)
        if options.text then F.written[options.text] = options.face.size end
        return newText(self, options)
    end
    home.show()
    home.paint()

    function F.panel() return home.manager.instance and home.manager.instance._fern_folder end
    function F.view() return T.upvalue(F.panel().turn, "state").view end
    function F.item(path)
        for index, item in ipairs(F.view().items) do if item.path == path then return item, index end end
    end
    function F.gesture(ges, at, direction)
        k.ui.manager:sendEvent(Event:new("Gesture", { ges = ges, direction = direction, distance = 400, time = 0,
            pos = Geom:new{ x = at.x + math.floor(at.w / 2), y = at.y + math.floor(at.h / 2), w = 0, h = 0 } }))
    end
    function F.press(name) k.ui.manager:sendEvent(Event:new("KeyPress", Key:new(name, {}))) end
    function F.draw() F.sent = {}; home.paint() end
    local seen = 0
    function F.asked()
        local list, requests = {}, k.ui.refreshes
        for i = seen + 1, #requests do
            local request = requests[i]
            if F.panel() and request.widget == F.panel() then -- another window's may be answered once only
                local mode, region, dither = request.mode, request.region, nil
                if type(mode) == "function" then mode, region, dither = mode() end
                region = region or k.screen:getSize() -- as stock: no region is the whole screen
                if mode then
                    list[#list + 1] = { x = region.x, y = region.y, w = region.w, h = region.h, mode = mode, dither = dither or false }
                end
            end
        end
        seen = #requests
        return list
    end
    function F.open()
        F.gesture("tap", home.tile(SEA).dimen)
        return assert(F.panel(), "a tap on the folder opened nothing")
    end
    return F
end
