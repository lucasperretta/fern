-- The moment a book opens: stock's own ReaderUI:showReaderCoroutine and window manager, with
-- 2-book-opening-hourglass.lua on top, KoboPopup's real frame and a small shelf of books.
--   local O = T.use("opening")(options)   options as for T.koreader; start again with another screen the same way
--   O.open(file, seamless)      opens a book; returns the notice on top
--   O.books[file]               { title, authors, has_cover, cover_bb }; O.cover(w, h)  an image of that size
--   O.info                      the panel's cover cache: O.info.saved[file], .decodes, .ms (what one takes); and the reads past
--                               it: .plain without a cover, .asked for one
--   O.notices                   stock notices made; O.images, O.icons  the widgets made; O.shadows, O.logs, O.freed
--   O.targets                   what the loading bar was told: a rectangle, or false for none
--   O.opened                    the files the reader opened; O.failure, O.reader_failure  an error before it, or in it
--   O.card                      what the patch returns; O.UI  the window manager's helpers (support/ui.lua). Each of
--                               O.k.screen_refreshes also has dither
return function(T)
    local file = assert(io.open(T.stock() .. "/frontend/apps/reader/readerui.lua"))
    local stock_open = assert(file:read("*a"):match("\n(function ReaderUI:showReaderCoroutine.-\nend)\n"))
    file:close()
    return function(options)
        options = options or {}
        options.ui = "stock"
        local k = T.koreader(options)
        local W = T.use("widgets")
        local O = { k = k, UI = k.ui, notices = {}, images = {}, icons = {}, shadows = {}, logs = {}, freed = 0, targets = {}, opened = {} }
        local noop = function() end
        for _, mode in ipairs({ "UI", "Partial", "FlashUI", "FlashPartial", "Full" }) do
            local refresh = k.screen["refresh" .. mode .. "Imp"]
            k.screen["refresh" .. mode .. "Imp"] = function(screen, x, y, w, h, dither)
                refresh(screen, x, y, w, h, dither)
                k.screen_refreshes[#k.screen_refreshes].dither = dither and true or false
            end
        end
        local lfs = require("libs/libkoreader-lfs")
        function lfs.attributes(path, field)
            local found = io.open(path, "rb")
            if not found then return nil end
            found:close()
            return field == "mode" and "file" or { mode = "file" }
        end
        local logger = require("logger")
        for _, level in ipairs({ "info", "warn" }) do
            logger[level] = function(...)
                local parts = { level }
                for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
                O.logs[#O.logs + 1] = table.concat(parts, " ")
            end
        end
        function O.logged(text)
            for _, line in ipairs(O.logs) do if line:find(text, 1, true) then return line end end
        end

        local Image = W.class{}
        function Image:init() O.images[#O.images + 1] = self end
        function Image:getSize() -- fitted into width × height, as stock does for scale_factor 0
            local scale = math.min(self.width / self.image.w, self.height / self.image.h)
            return { w = math.floor(self.image.w * scale + 0.5), h = math.floor(self.image.h * scale + 0.5) }
        end
        function Image:paintTo(_, x, y) self.painted_at = { x = x, y = y } end
        T.module("ui/widget/imagewidget", Image)
        function W.IconWidget:init() O.icons[#O.icons + 1] = self end
        function W.IconWidget:paintTo(_, x, y) self.painted_at = { x = x, y = y } end
        for _, widget in ipairs({ Image, W.IconWidget, W.TextWidget, W.TextBoxWidget }) do
            function widget.free() O.freed = O.freed + 1 end
        end
        local wrap = W.TextBoxWidget.init
        function W.TextBoxWidget:init() -- height_adjust: as high as its lines, when they are fewer than fit
            wrap(self)
            if self.height_adjust then self.shown_lines = math.min(self.lines, self.shown_lines) end
        end
        local Notice = W.class{}
        function Notice:init() O.notices[#O.notices + 1] = self end
        T.module("ui/widget/infomessage", Notice)
        require("ui/rendertext").sizeUtf8Text = function(_, _, _, face, text) return { x = math.floor(#text * face.size / 2) } end

        local ReaderUI = {}
        function ReaderUI:showFileManager() end
        function ReaderUI:doShowReader(path)
            if O.reader_failure then error(O.reader_failure) end
            O.opened[#O.opened + 1] = path
        end
        k.device.setIgnoreInput = noop
        k.device.input.inhibitInputUntil = noop
        k.device.input.setIgnoreInput = noop
        local environment = setmetatable({ ReaderUI = ReaderUI, UIManager = k.ui.manager, InfoMessage = Notice, T = function(text) return text end,
            _ = function(text) return text end, BD = { filepath = tostring }, filemanagerutil = { abbreviate = tostring },
            logger = logger, Device = k.device, Input = k.device.input,
            io = { stderr = { write = noop } } }, { __index = _G })
        setfenv(assert(loadstring(stock_open, "@readerui.lua")), environment)()
        T.module("apps/reader/readerui", ReaderUI)
        local forceRePaint = k.ui.manager.forceRePaint
        function k.ui.manager.forceRePaint(self)
            O.repaints = (O.repaints or 0) + 1
            forceRePaint(self)
            if O.failure then error(O.failure) end
        end

        function O.cover(w, h)
            return { w = w, h = h, free = noop, getWidth = function() return w end, getHeight = function() return h end }
        end
        local function cover() return O.cover(600, 900) end
        O.books = {
            ["/books/Tidewater Lanterns.epub"] = { title = "Tidewater Lanterns", authors = "Ada Example", has_cover = true, cover_bb = cover() },
            ["/books/long.epub"] = { title = "The Life and Opinions of a Made-Up Gentleman, Told at Length",
                authors = "R. Sample\nM. Placeholder", has_cover = true, cover_bb = cover() },
            ["/books/no author.epub"] = { title = "The Glass Orchard", has_cover = true, cover_bb = cover() },
            ["/books/storyteller.epub"] = { title = "Harbor of Small Bells", authors = "Ada Example", has_cover = true,
                cover_bb = cover(), _fern_storyteller_cover = true },
            ["/books/no cover.epub"] = { title = "Notes on Small Weather", authors = "M. Placeholder", has_cover = false },
            ["/books/empty title.epub"] = { title = "  ", authors = "J. Fixture", has_cover = false },
        }
        O.info = { saved = {}, decodes = 0, ms = 5, plain = 0, asked = 0 }
        package.loaded.kobo_book_info = {
            cached = function(path) return O.info.saved[path] end,
            get = function(path)
                if path == "/books/raises.epub" then error("database is locked") end
                O.info.decodes = O.info.decodes + 1
                k.clock = k.clock + O.info.ms * 1000
                local book = O.books[path]
                if book and book.has_cover then O.info.saved[path] = book end
                return book
            end,
        }
        T.module("bookinfomanager", { getBookInfo = function(_, path, with_cover)
            local kind = with_cover and "asked" or "plain"
            O.info[kind] = O.info[kind] + 1
            local book = O.books[path]
            return book and { title = book.title, authors = book.authors, has_cover = book.has_cover }
        end })
        package.loaded.fern_loading_bar = { setDirectTarget = function(place) O.targets[#O.targets + 1] = place or false end }
        package.loaded.fern_home_progress = nil

        local Popup = dofile(T.repo .. "/patches/KoboPopup.lua")
        local paintShadow = Popup.paintShadow
        function Popup.paintShadow(...) O.shadows[#O.shadows + 1] = true; return paintShadow(...) end
        O.card = T.patch("2-book-opening-hourglass")
        function O.open(path, seamless)
            package.loaded["apps/reader/readerui"]:showReaderCoroutine(path, nil, seamless)
            return k.ui.windows()[#k.ui.windows()]
        end
        return O
    end
end
