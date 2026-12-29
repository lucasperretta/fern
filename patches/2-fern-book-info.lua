--[[
Book information, Book status, the end of a book, Reading statistics and the
questions around them.

- Book information: a page with the cover card, the book's fields and the
  file's. A field opens a sheet with what it holds and what can be done with
  it. KOReader still builds every value (FileManagerBookInfo:show) and saves it.
- Book status and the end of a book: sheets over the page being read, with the
  same saved record (doc_settings "summary") and the same actions as KOReader's.
  The Sleep screen keeps KOReader's own status page.
- Book metadata archive, and the metadata, cover cache, last book and "settings
  of this book" questions: Fern's frame, a short title and one sentence.
- Reading statistics and Calendar view: FernStatistics.lua.

Set the reader setting kobo_reader_sheets_off to true for stock behavior.
]]
local logger = require("logger")
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local loaded, Statistics = pcall(function() return package.loaded.fern_statistics or dofile(dir .. "FernStatistics.lua") end)
if not loaded then
    logger.warn("Fern book information: could not load its parts", Statistics)
    return
end
local P = Statistics.parts
local W = package.loaded.fern_window
local BookList = require("ui/widget/booklist")
local UI = require("ui/uimanager")
local userpatch = require("userpatch")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template

local M = { parts = P }

local function off() return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off") end

-- ── The book's cover and names ──────────────────────────────────────────
-- A copy the caller frees. From the open book, else from the cover cache;
-- a closed book is never opened for it.
function M.cover(ui, file)
    local open = ui and ui.document and (not file or ui.document.file == file)
    if open and ui.bookinfo then
        local ok, image = pcall(ui.bookinfo.getCoverImage, ui.bookinfo, ui.document)
        if ok and image then return image end
    end
    local manager = file and package.loaded.bookinfomanager
    if type(manager) == "table" and manager.getBookInfo then
        local ok, info = pcall(manager.getBookInfo, manager, file, true)
        if ok and type(info) == "table" and info.cover_bb then return info.cover_bb end
    end
end
Statistics.cover = M.cover
-- For a book M.cover found none for: true when it has none, not when nobody looked yet.
local function coverless(ui, file)
    if ui and ui.document and ui.document.file == file then return ui.bookinfo ~= nil end
    local manager = package.loaded.bookinfomanager
    local ok, info = pcall(function() return manager:getBookInfo(file, false) end)
    return ok and type(info) == "table" and info.cover_fetched ~= nil and not info.has_cover
end
local function names(ui, file)
    local props = ui and ui.document and ui.document.file == file and ui.doc_props
    if not props then
        local manager = package.loaded.bookinfomanager
        local ok, info = pcall(function() return manager:getBookInfo(file, false) end)
        props = ok and type(info) == "table" and info.has_meta and not info.ignore_meta and info or nil
    end
    local name = select(2, util.splitFilePathName(file)):gsub("%.[^.]+$", "")
    local author = props and props.authors
    return props and (props.display_title or props.title) or name, author and author:gsub("\n", ", ") or nil
end
local function release(image) if image and image.free then image:free() end end

-- ── Book status ─────────────────────────────────────────────────────────
local function saveRating(ui, stars)
    local summary = ui.doc_settings:readSetting("summary")
    summary.rating = stars ~= 0 and stars or nil
    BookList.setBookInfoCacheProperty(ui.document.file, "rating", stars)
end

local function reviewDialog(note, save)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = _("Review"), input = note or "", input_hint = _("A few words about the book"),
        scroll = true, allow_newline = true,
        text_height = require("device").screen:scaleBySize(150),
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UI:close(dialog) end },
            { text = _("Save review"), callback = function()
                local text = dialog:getInputText()
                UI:close(dialog)
                save(text ~= "" and text or nil)
            end },
        }},
    }
    UI:show(dialog)
    dialog:onShowKeyboard()
    return dialog
end
M.reviewDialog = reviewDialog

local STATUS = { "reading", "abandoned", "complete" }
function M.status(ui, close_callback)
    local settings, file = ui.doc_settings, ui.document.file
    local summary = settings:readSetting("summary") or {}
    local cover = M.cover(ui)
    local stats = ui.statistics and ui.statistics:getStatsBookStatus() or {}
    local share = ui:getCurrentPage() / ui.document:getPageCount()
    local title, author = names(ui, file)
    local changed, sheet
    local n_a = _("N/A")
    local figures = {
        { value = stats.days and tostring(stats.days) or n_a, label = _("Days") },
        { value = stats.time and Statistics.duration(stats.time) or n_a, label = _("Time") },
        { value = stats.pages and tostring(stats.pages) or n_a, label = _("Read pages") },
    }
    sheet = P.sheet{
        name = "fern_book_status", title = _("Book status"), wide = 1360,
        onClose = function()
            if changed then settings:flush() end
            release(cover)
            if close_callback then close_callback() end
        end,
        build = function(c, x, y, w)
            local land = P.landscape()
            local h, card = P.card(c, w, { title = title, author = author, cover = cover, file = file, language = ui.doc_props and ui.doc_props.language }, { h = 92, draw = function(left, top, wide)
                P.progress(c, left, top + 18, wide - 8, share)
                local text = c:box(T(_("%1 % read"), math.floor(share * 100 + 0.5)), 31, wide, { fg = "muted" })
                c:place(text, left, top + 50)
            end }, land and 170 or 210)
            card(x, y)
            local half = land and math.floor((w - 44) / 2) or w
            local current = util.arrayContains(STATUS, summary.status) or 1
            local top = y + h
            local th = P.tabs(c, x, top, half, { { label = _("Reading") }, { label = _("On hold") }, { label = _("Finished") } }, current,
                function(i)
                    summary.status, summary.modified, changed = STATUS[i], os.date("%Y-%m-%d", os.time()), true
                    BookList.setBookInfoCacheProperty(file, "status", STATUS[i])
                    c:refresh()
                end)
            local fh, figure = P.figures(c, half, figures)
            figure(x, top + th + 14)
            local left_h = th + 14 + fh
            local rx, ry = land and x + half + 44 or x, land and top or top + left_h + 12
            local across = 5 * 96 + 4 * 6
            P.stars(c, rx + math.floor((half - across) / 2), ry, summary.rating, function(stars)
                saveRating(ui, stars)
                changed = true
                c:refresh()
            end)
            local rh, row = P.measure(c, half, { id = "review", icon = "note", text = _("Review"), chevron = true, sub_lines = 2,
                sub = summary.note and summary.note ~= "" and summary.note or _("A few words about the book"),
                run = function()
                    reviewDialog(summary.note, function(note)
                        summary.note, changed = note, true
                        sheet:refresh()
                    end)
                end })
            row(rx, ry + 104, "review", true)
            local right_h = 104 + rh
            return h + (land and math.max(left_h, right_h) or left_h + 12 + right_h) + 14
        end,
    }
    UI:show(sheet)
    return sheet
end

-- ── The end of a book ───────────────────────────────────────────────────
-- `stock` is KOReader's own list of six buttons; every action below is its.
function M.ending(reader_status, stock)
    local ui = reader_status.ui
    local rows = stock.buttons
    local book_status, beginning, next_file, delete, browser = rows[1][2], rows[2][1], rows[2][2], rows[3][1], rows[3][2]
    local file = ui.document.file
    local cover = M.cover(ui)
    local title, author = names(ui, file)
    local more, sheet = false, nil
    local last = nil -- true once the folder was read and holds no next book
    sheet = P.sheet{
        name = "end_document", title = _("You’ve reached the end"), wide = 1360,
        onClose = function() release(cover) end,
        build = function(c, x, y, w, _room, edge)
            if more then
                local list = {
                    { id = "beginning", icon = "flag", text = beginning.text, run = beginning.callback },
                    { id = "status", icon = "book-check", text = book_status.text, chevron = true, run = book_status.callback },
                    { id = "delete", icon = "trash", text = delete.text, run = delete.callback },
                }
                return P.rows(c, x, y, w, 9999, list) + 8
            end
            local summary = ui.doc_settings:readSetting("summary") or {}
            local done = summary.status == "complete"
            local h, card = P.card(c, w, { title = title, author = author, cover = cover, file = file, language = ui.doc_props and ui.doc_props.language }, { h = 104, draw = function(left, top)
                P.stars(c, left - 12, top + 8, summary.rating, function(stars) saveRating(ui, stars); c:refresh() end)
            end }, P.landscape() and 140 or 180)
            card(x, y)
            h = h + P.button(c, "primary", x, y + h, w, done and _("Mark as reading") or _("Mark as finished"),
                function() reader_status:markBook(); c:refresh() end, { main = not done, icon = "check" }) + 28
            c:rect(edge.x, y + h, edge.w, 3, "line")
            local list = {
                { id = "next_file", icon = "skip", text = next_file.text, chevron = next_file.enabled and not last,
                    enabled = next_file.enabled and not last,
                    sub = not next_file.enabled and _("Not available while books are sorted by date.") or last and _("This is the last file in the folder.") or nil,
                    run = next_file.callback },
                { id = "browser", icon = "folder", text = browser.text, run = browser.callback },
                { id = "more", icon = "ellipsis", text = _("More actions"), chevron = true, run = function()
                    local spec = sheet.spec
                    more = true
                    spec.title, spec.back = _("More actions"), function()
                        more, spec.title, spec.back = false, _("You’ve reached the end"), nil
                        sheet:refresh()
                    end
                    sheet:refresh()
                end },
            }
            return h + 3 + P.rows(c, x, y + h + 3, w, 9999, list) + 8
        end,
    }
    if next_file.enabled then
        sheet.on_show = function()
            UI:nextTick(function()
                if sheet.canvas.closed or last ~= nil then return end
                local FileChooser = require("ui/widget/filechooser")
                local ok, found = pcall(function()
                    return FileChooser:new{ ui = ui }:getNextOrPreviousFileInFolder(file) or false
                end)
                last = ok and found == false
                if last then sheet:refresh() end
            end)
        end
    end
    return sheet
end

local function hookStatus()
    local ReaderStatus = require("apps/reader/modules/readerstatus")
    local ButtonDialog, slot = userpatch.getUpValue(ReaderStatus.onEndOfBook, "ButtonDialog")
    if not ButtonDialog then return logger.warn("Fern book information: the end of a book changed") end
    local reader
    userpatch.replaceUpValue(ReaderStatus.onEndOfBook, slot, setmetatable({ new = function(_self, o)
        local b = o and o.buttons
        if not off() and o.name == "end_document" and reader and b and b[1] and b[2] and b[3] and b[1][2] and b[2][2] and b[3][2] and not b[4] then
            local ok, sheet = pcall(M.ending, reader, o)
            if ok then return sheet end
            logger.warn("Fern end of book:", sheet)
        end
        return ButtonDialog:new(o)
    end }, { __index = ButtonDialog }))
    local ending = ReaderStatus.onEndOfBook
    ReaderStatus.onEndOfBook = function(self, ...)
        reader = self
        return ending(self, ...)
    end
    local status = ReaderStatus.onShowBookStatus
    ReaderStatus.onShowBookStatus = function(self, close_callback)
        if off() then return status(self, close_callback) end
        local ok, err = pcall(M.status, self.ui, close_callback)
        if not ok then
            logger.warn("Fern book status:", err)
            return status(self, close_callback)
        end
        return true
    end
end

-- ── Book information ────────────────────────────────────────────────────
-- A stock key: "\u{F040} Title:" is a field the reader changed.
local function field(key)
    local own = key:find("\u{F040}", 1, true) ~= nil
    return key:gsub("^\u{F040}%s*", ""):gsub(":%s*$", ""), own
end

-- The page for the rows stock made. keys: which row is which field.
function M.page(info, o)
    local keys = {}
    for id, text in pairs(info.prop_text) do keys[(field(text))] = id end
    local first = { "title", "authors", "series", "series_index", "language", "keywords", "description" }
    local by, others, file = {}, {}, nil
    for _i, pair in ipairs(o.kv_pairs) do
        local label, own = field(pair[1])
        local id = keys[label]
        local item = { id = id, label = label, own = own, pair = pair }
        if id and id ~= "cover" and id ~= "pages" then by[id] = item else others[#others + 1] = item end
        if label == _("Filename:"):gsub(":$", "") then file = pair[2] end
    end
    local path = M.path
    local cover = M.cover(info.ui, path)
    local none = not cover and coverless(info.ui, path)
    local n_a = _("N/A")
    local function value(id) local v = by[id] and by[id].pair[2]; if v ~= n_a then return v end end
    local page
    page = P.page{
        title = o.title, name = "fern_book_information",
        onClose = function() release(cover) end,
        cancel = function() if o.close_callback then o.close_callback() end end,
        build = function(c, x, y, w, room)
            local series = value("series")
            local index = value("series_index")
            local rows = { { block = function(canvas, wide)
                local h, card = P.card(canvas, wide, { title = value("title") or file or n_a, author = value("authors") and tostring(value("authors")):gsub("\n", ", "),
                    line = series and series .. (index and " · " .. index or "") or nil, cover = cover, file = path, language = value("language") }, nil, P.landscape() and 130 or 180)
                return h + 3, function(left, top)
                    card(left, top)
                    canvas:rect(left, top + h, wide, 3, "rule")
                end
            end } }
            for _i, id in ipairs(first) do
                local item = by[id]
                if item then
                    local text = tostring(item.pair[2])
                    local row = { id = id, text = item.label }
                    if id == "description" then
                        row.sub, row.sub_lines, row.chevron = text:gsub("%s+", " "), 2, true
                        row.run = item.pair.callback or item.pair.hold_callback
                        row.hold = item.pair.hold_callback
                    else
                        row.value, row.end_icon, row.run = text:gsub("\n", ", "), item.pair.hold_callback and "pen", item.pair.hold_callback
                    end
                    rows[#rows + 1] = row
                end
            end
            for i, item in ipairs(others) do
                local pair = item.pair
                local text, run = tostring(pair[2]), pair.callback
                local review = pair.hold_callback and item.id ~= "cover"
                if item.id == "cover" and none and not item.own then text, run = _("No cover image available."), function() end end
                rows[#rows + 1] = { text = item.label, fresh = i == 1 and not P.landscape(), value = text:gsub("\n", " "), value_lines = 2,
                    id = item.id or "info" .. i, run = run or review and pair.hold_callback or nil, hold = pair.hold_callback,
                    chevron = run and run == pair.callback or nil, end_icon = review and "pen" or nil }
            end
            return P.rows(c, x, y, w, room, rows)
        end,
    }
    page.kv_pairs = o.kv_pairs
    function page:onClose()
        if o.close_callback then o.close_callback() end
        UI:close(self)
        return true
    end
    return page
end

-- One field: what it holds, then what can be done with it. The actions and
-- their conditions are those of BookInfo:showCustomDialog.
function M.fieldSheet(info, file, props, key)
    local Device = require("device")
    local cover = not key
    local id = key or "cover"
    local custom, original, own
    if key then
        custom = info.custom_doc_settings
        original = props[key]
        if custom then
            original = custom:readSetting("doc_props")[key]
            own = custom:readSetting("custom_props")[key]
        end
    else
        own = info.custom_book_cover
    end
    local function plain(text)
        if text == nil then return nil end
        text = tostring(text)
        return key == "description" and util.htmlToPlainTextIfHtml(text) or text
    end
    original = plain(original)
    local now = plain(own) or original
    local label = info.prop_text[id]:gsub(":%s*$", "")
    local sheet
    local function reset()
        P.choose{
            title = cover and _("Reset custom cover?") or _("Reset custom?"), rows = cover
                and { { text = _("The image file is deleted. The book shows its own cover again."), lines = 4 } }
                or { { text = _("Now"), sub = now or _("N/A"), sub_lines = 3 }, { text = _("In the book file"), sub = original or _("N/A"), sub_lines = 3 } },
            actions = { { label = _("Cancel"), cancel = true, id = "cancel" }, W.primary(_("Reset"), function()
                UI:close(sheet)
                if cover then info:setCustomCover(file, props) else info:setCustomMetadata(file, props, key) end
            end) },
        }
    end
    local rows = {}
    if key then
        rows[1] = { block = function(c, w)
            local text, cut = P.text(c, now or _("N/A"), 40, w - 16, 8)
            local h = text:getSize().h + 60
            return h, function(x, y)
                c:place(text, x + 8, y + 30)
                if cut then c:target("value", x - 20, y, w + 40, h, function() P.read(label, now, nil, true) end) end
                c:rect(x, y + h - 3, w, 3, "rule")
            end
        end }
    end
    rows[#rows + 1] = { id = "set", icon = "pen", text = _("Set custom"), enabled = not cover or own == nil, run = function()
        UI:close(sheet)
        if cover then info:setCustomCover(file, props) else info:showCustomEditDialog(file, props, key) end
    end }
    if key then
        rows[#rows + 1] = { id = "copy", icon = "copy", text = _("Copy original"), enabled = original ~= nil and Device:hasClipboard(), run = function()
            UI:close(sheet)
            Device.input.setClipboardText(original)
        end }
    end
    rows[#rows + 1] = { id = "original", icon = "search", text = _("View original"), enabled = cover or original ~= nil, run = function()
        if cover then return info:onShowBookCover(file, true) end
        P.read(label, original, _("In the book file"), true)
    end }
    rows[#rows + 1] = { id = "reset", icon = "refresh", text = _("Reset custom"), enabled = own ~= nil, run = reset }
    sheet = P.choose{ title = label, rows = rows, name = "fern_book_field" }
    return sheet
end

-- The books whose metadata is saved by hash.
function M.hashed(DocSettings)
    local rows = {}
    for i, found in ipairs(DocSettings.findSidecarFilesInHashLocation()) do
        local settings = DocSettings.openSettingsFile(found[1])
        local props = settings:readSetting("doc_props") or {}
        local own = found[2] and DocSettings.openSettingsFile(found[2]):readSetting("custom_props") or {}
        local path = settings:readSetting("doc_path") or ""
        local file = require("libs/libkoreader-lfs").attributes(path, "mode") == "file" and path or _("The file is no longer here")
        local title = own.title or props.title or select(2, util.splitFilePathName(path)):gsub("%.[^.]+$", "")
        local author = own.authors or props.authors
        author = author and author:gsub("\n", ", ") or nil
        rows[i] = { id = "book" .. i, text = title, sub = P.join(author, file):gsub("\n\n", " · "), sub_lines = 2,
            run = function() P.read(title, P.join(author, file)) end }
    end
    local page = P.page{ title = _("Metadata saved by hash"), sub = #rows > 0 and T(_("Books: %1"), #rows) or nil, name = "fern_hash_metadata",
        build = function(c, x, y, w, room)
            if #rows == 0 then return P.empty(c, x, y, w, room, { icon = "book", title = _("No metadata saved by hash") }) end
            local note = c:box(T(_("The metadata of these books is in the folder %1, which can make file lists slower. Open a book once to move its metadata to the place you chose, or delete the folder."),
                DocSettings.getSidecarStorage("hash")), 34, w - 16, { fg = "muted" })
            c:place(note, x + 8, y + 26)
            local top = note:getSize().h + 48
            c:rect(x, y + top, w, 3, "rule")
            return top + P.rows(c, x, y + top + 3, w, room - top - 3, rows)
        end }
    UI:show(page)
    return page
end

local function hookInformation()
    local BookInfo = require("apps/filemanager/filemanagerbookinfo")
    for _i, name in ipairs({ "show", "showBookProp", "showCustomDialog", "showCustomEditDialog", "editSummary", "showNotebookFileDialog",
            "setCustomMetadata", "setCustomCover" }) do
        if type(BookInfo[name]) ~= "function" then return logger.warn("Fern book information: stock changed", name) end
    end
    local show = BookInfo.show
    BookInfo.show = function(self, doc_settings_or_file, book_props)
        if off() then return show(self, doc_settings_or_file, book_props) end
        M.path = type(doc_settings_or_file) == "table" and doc_settings_or_file:readSetting("doc_path") or doc_settings_or_file
        -- Stock looks its page up when it needs it. Only this call gets ours.
        local name = "ui/widget/keyvaluepage"
        local stock = require(name)
        package.loaded[name] = setmetatable({ new = function(_class, o)
            local ok, page = pcall(M.page, self, o)
            if ok then return page end
            logger.warn("Fern book information:", page)
            return stock:new(o)
        end }, { __index = stock })
        local ok, err = pcall(show, self, doc_settings_or_file, book_props)
        package.loaded[name] = stock
        if not ok then error(err, 0) end
    end
    local prop = BookInfo.showBookProp
    BookInfo.showBookProp = function(self, key, text)
        if off() then return prop(self, key, text) end
        local title = self.kvp_widget and self.kvp_widget.kv_pairs and not self.kvp_widget.canvas.closed and M.path or self.document and self.document.file
        P.read(self.prop_text[key]:gsub(":%s*$", ""), text, title and names(self.ui, title) or nil)
    end
    local custom = BookInfo.showCustomDialog
    BookInfo.showCustomDialog = function(self, file, props, key)
        if off() then return custom(self, file, props, key) end
        M.fieldSheet(self, file, props, key)
    end
    -- The books whose metadata is saved by hash: the same records as stock's text, one row each.
    local hashed, DocSettings = BookInfo.showBooksWithHashBasedMetadata, require("docsettings")
    if type(hashed) == "function" and DocSettings.findSidecarFilesInHashLocation and DocSettings.openSettingsFile then
        BookInfo.showBooksWithHashBasedMetadata = function(...)
            if off() then return hashed(...) end
            local ok, err = pcall(M.hashed, DocSettings)
            if not ok then
                logger.warn("Fern book information:", err)
                return hashed(...)
            end
        end
    end
    -- The text field names only what it holds.
    local InputDialog, slot = userpatch.getUpValue(BookInfo.showCustomEditDialog, "InputDialog")
    if InputDialog then
        local prefix = _("Edit book metadata:") .. " "
        userpatch.replaceUpValue(BookInfo.showCustomEditDialog, slot, setmetatable({ new = function(_class, o)
            if not off() and type(o.title) == "string" and o.title:sub(1, #prefix) == prefix then o.title = o.title:sub(#prefix + 1) end
            return InputDialog:new(o)
        end }, { __index = InputDialog }))
    end
    local ButtonDialog, button_slot = userpatch.getUpValue(BookInfo.showNotebookFileDialog, "ButtonDialog")
    if ButtonDialog then
        userpatch.replaceUpValue(BookInfo.showNotebookFileDialog, button_slot, M.buttons(ButtonDialog, function(o)
            return { title = _("Notebook file"), sub = tostring(o.title):gsub(".*/", "") }
        end))
    end
    -- Rating and review: the stars save at once, the review from its own field.
    local summary_dialog = BookInfo.editSummary
    BookInfo.editSummary = function(self, doc_settings_or_file, props)
        if off() then return summary_dialog(self, doc_settings_or_file, props) end
        local filemanagerutil = require("apps/filemanager/filemanagerutil")
        local summary = type(doc_settings_or_file) == "table" and doc_settings_or_file:readSetting("summary") or {}
        local sheet
        local function save(cache, saved)
            UI:close(sheet)
            local settings = filemanagerutil.saveSummary(doc_settings_or_file, summary)
            BookList.setBookInfoCacheProperty(settings:readSetting("doc_path"), cache, saved)
            self.summary_updated = true
            self.kvp_widget:onClose()
            self:show(settings, props)
        end
        sheet = P.sheet{ title = _("Rating and review"), name = "fern_book_review", build = function(c, x, y, w)
            P.stars(c, x + math.floor((w - 504) / 2), y + 24, summary.rating, function(stars)
                summary.rating = stars ~= 0 and stars or nil
                save("rating", summary.rating)
            end)
            local h, row = P.measure(c, w, { id = "review", icon = "note", text = _("Review"), chevron = true, sub_lines = 3,
                sub = summary.note or _("A few words about the book"), run = function()
                    reviewDialog(summary.note, function(note)
                        summary.note = note
                        save("been_opened", true)
                    end)
                end })
            row(x, y + 132, "review", true)
            return 140 + h
        end }
        UI:show(sheet)
        return sheet
    end
end

-- A stock ButtonDialog as rows: every button with its own action, hold and state.
local ICONS = { [_("Delete")] = "trash", [_("Copy")] = "copy", [_("Edit")] = "pen", [_("View")] = "search", [_("Choose")] = "folder", [_("Create")] = "plus",
    [_("Book information")] = "info", [_("Reset default")] = "refresh", [_("Bookmarks")] = "mark",
    [_("Book deleted")] = "book", [_("Book deleted") .. " \u{2713}"] = "check" }
function M.buttons(stock, head) return P.buttons(stock, head, ICONS) end

-- ── Book metadata archive ───────────────────────────────────────────────
local function hookArchive()
    local Archive = require("ui/widget/bookmetadataarchive")
    local ButtonDialog, slot = userpatch.getUpValue(Archive.showBookDialog, "ButtonDialog")
    if not (ButtonDialog and Archive.getBookList and Archive.updateBookList) then
        return logger.warn("Fern book information: the metadata archive changed")
    end
    local function lines(item)
        local author, title = item.text:match("^(.-) • (.*)$")
        return title or item.text, author
    end
    userpatch.replaceUpValue(Archive.showBookDialog, slot, M.buttons(ButtonDialog, function(o)
        local author, title = tostring(o.title):match("^(.-)\n(.*)$")
        return { title = title or o.title, sub = author }
    end))
    local list = Archive.showBookList
    Archive.showBookList = function(self, ui)
        if off() then return list(self, ui) end
        self.ui = ui or require("apps/filemanager/filemanager").instance or require("apps/reader/readerui").instance
        self.books = self.getBookList()
        local covers, page = {}, nil
        page = P.page{
            title = _("Book metadata archive"), name = "fern_metadata_archive",
            sub = #self.books > 0 and T(_("Books: %1"), #self.books) or nil,
            onClose = function()
                for _file, image in pairs(covers) do release(image) end
                self.books, self.book_list = nil, nil
            end,
            build = function(c, x, y, w, room)
                if #self.books == 0 then
                    return P.empty(c, x, y, w, room, { icon = "book", title = _("Nothing archived"), text = _("Fern keeps the metadata of deleted books here.") })
                end
                local rows = {}
                for i, item in ipairs(self.books) do
                    item.idx = i
                    local title, author = lines(item)
                    local path = item.doc_settings:readSetting("doc_path")
                    rows[i] = { id = "book" .. i, text = title, sub = author, value = item.mandatory, run = function() self:showBookDialog(item) end,
                        cover = function()
                            if covers[path] == nil then covers[path] = M.cover(nil, path) or false end
                            return covers[path]
                        end }
                end
                return P.rows(c, x, y, w, room, rows)
            end,
        }
        self.book_list = page
        -- The two calls stock makes on its list.
        function page:switchItemTable(_title, books)
            self.spec.sub = #books > 0 and T(_("Books: %1"), #books) or nil
            self:refresh()
        end
        function page:updateItems() self:refresh() end
        UI:show(page)
    end
end

-- ── Questions and notices ───────────────────────────────────────────────
local function askBook(title, ok, file, widget)
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = ReaderUI and ReaderUI.instance
    local name, author = names(ui, file)
    local cover = M.cover(ui, file)
    return W.frame{ title = title, buildBody = function(c, x, y, inner)
        local h, draw = P.measure(c, inner, { text = name, sub = author, cover = cover or false })
        draw(x, y + 14, "book", true)
        return h + 20
    end, actions = { { label = _("Cancel"), cancel = true, id = "cancel", run = function() if widget.cancel_callback then widget.cancel_callback() end end },
        W.primary(ok, function() widget.ok_callback() end) }, onClose = function() release(cover) end }
end

local function openQuestion(stock, title, which)
    return { stock = stock, title = title, build = function(widget)
        return askBook(title, _("Open"), which(), widget)
    end }
end

local function lastFile() return G_reader_settings:readSetting("lastfile") end
local function previousFile()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = ReaderUI and ReaderUI.instance
    return ui and ui.menu and ui.menu.getPreviousFile and ui.menu:getPreviousFile() or lastFile()
end

M.questions = {
    openQuestion(_("Would you like to open the last document: %1?"), _("Open the last book?"), lastFile),
    openQuestion(_("Would you like to open the previous document: %1?"), _("Open the previous book?"), previousFile),
    { stock = _("Cannot open last document"), title = _("Cannot open the last book"), build = function(widget, entry, found)
        local file = lastFile()
        entry.body = file and (names(nil, file)) or _("No book was opened yet.")
        return P.asked(widget, entry, found)
    end },
    { stock = _("Reset current document settings to their default values?\n\nReading position, highlights and bookmarks will be kept.\nThe document will be reloaded."),
        title = _("Reset the settings of this book?"),
        body = _("Cleared: the settings of this book, its reading status, rating and review, and its link to Storyteller.") .. "\n\n"
            .. _("Kept: your reading position, highlights, bookmarks and notes.") },
    { stock = _("Save current document settings as default values?"), title = _("Use for new books too?"),
        body = _("The books you have already opened keep their own settings."), cancel = _("This book only"), ok = _("New books too") },
    { stock = _[[This book was previously opened on this device.
Would you like to restore its metadata from the archive?
Discarded metadata will be removed from the archive.]], title = _("Restore this book’s metadata?"),
        body = _("You opened it before on this Kobo.") .. "\n\n" .. _("Discard removes it from the archive."),
        choice = true, closed = function() -- the book stays closed and the archive as it is
            if #UI._window_stack == 0 then require("apps/reader/readerui"):showFileManager() end
        end },
    { stock = _("Scan books in current folder and subfolders for their metadata location?"), title = _("Look for book metadata to move?"),
        body = _("Fern looks in this folder and the folders inside it.") },
    { stock = _("No books with metadata not in your preferred location found."), title = _("Nothing to move"),
        body = _("The metadata of every book here is where you chose.") },
    { stock = _("Delete metadata from archive?"), title = _("Delete this metadata?"),
        body = _("The reading position, highlights and notes saved for this book are lost.") },
    { stock = _("Mark book as deleted?"), title = _("Mark book as deleted?"), body = _("Its metadata stays in the archive.") },
    { stock = _("Are you sure that you want to delete cover and metadata cache?\n(This will also reset your display mode settings.)"),
        title = _("Delete the cover cache?"), ok = _("Delete"),
        body = _("Fern reads the covers again when it needs them.") .. " " .. _("The display mode settings of the lists are reset too.") },
    { stock = _("Are you sure that you want to prune cache of removed books?\n(This may take a while.)"), title = _("Remove deleted books from the cover cache?"),
        ok = _("Remove"), body = _("This can take a while.") },
    { stock = _("Are you sure that you want to compact cache database?\n(This may take a while.)"), title = _("Make the cover cache smaller?"),
        ok = _("Continue"), body = _("This can take a while.") },
}
do -- One book or several: the count is the sentence.
    local ngettext = _.ngettext
    local tail = "\n" .. _("Move book metadata to your preferred location?")
    M.questions[#M.questions + 1] = { stock = ngettext("1 book with metadata not in your preferred location found.",
        "%1 books with metadata not in your preferred location found.", 1) .. tail, title = _("Move book metadata?"), body = _("1 book") }
    M.questions[#M.questions + 1] = { stock = ngettext("1 book with metadata not in your preferred location found.",
        "%1 books with metadata not in your preferred location found.", 2) .. tail, title = _("Move book metadata?"), body = _("%1 books") }
end

local DocSettings = require("docsettings")
local function storage(id) return DocSettings.getSidecarStorage and DocSettings.getSidecarStorage(id) or id end
local heads = { _("Next to the book"), T(_("All in %1"), storage("dir")), T(_("All in %1"), storage("hash")), _("Which one to choose") }
M.help = {
    metadata = { title = _("Book metadata location"), headings = heads, body = table.concat({
        _("Reading progress, highlights, bookmarks, notes and the settings of each book are its metadata. Fern keeps them in a folder that ends in .sdr. You choose where."),
        heads[1], _("You see these folders when you browse your files here or on a computer. They move with the book when you rearrange your files, and any copy of your books includes them."),
        heads[2], _("Only Fern sees these folders, so your files stay tidy. If you move or rename a book outside Fern, it may not find the metadata again. A copy of your books does not include them."),
        heads[3], _("Fern recognizes each book by its contents, so you can rename, move or copy it anywhere. A change inside the file, such as writing highlights into a PDF, can break that link. File lists open more slowly."),
        heads[4], T(_("Next to the book is the usual one. Choose %1 if you have copies of the same book in several places."), storage("hash")),
    }, "\n") },
}
-- These start with a sentence stock then continues with paths and warnings.
for _i, entry in ipairs({
    { start = _("Book view settings, reading progress, highlights, bookmarks and notes (collectively known as metadata) are stored in a separate folder named <book-filename>.sdr (\".sdr\" meaning \"sidecar\")."),
        title = M.help.metadata.title, body = M.help.metadata.body, headings = heads },
    { start = T(_("%1 requires calculating partial file hashes of documents which may slow down file browser navigation."):match("^[^.]*"), storage("hash")),
        title = _("Metadata saved by hash"), body = _("Fern reads each file once more to find its metadata. Moving or renaming a book keeps its reading position.") },
    { start = _("Warning: You currently have documents with hash-based metadata."):match("^[^.]*"), title = _("Some metadata is still saved by hash"),
        body = _("Open those books once to move it, or delete it. Until then, file lists can open more slowly.") },
    { start = _("This sets how often to rewrite to disk global settings and book metadata"), title = _("Save book metadata"),
        body = _("Fern saves your settings, reading position, highlights and bookmarks when you close the book, when the Kobo sleeps and on Exit.") .. "\n\n"
            .. _("Saving at an interval as well can keep more of them after a crash. A short interval writes to the storage more often, which wears it and, on this Kobo, can damage files if it stops suddenly.") },
    { start = _("Book metadata (view settings, bookmarks, notes) can be saved to the archive when deleting a book."), title = _("Book metadata archive"),
        body = _("When you delete a book, Fern can keep its settings, bookmarks and notes here. If the book comes back, Fern can use them again.") .. "\n\n"
            .. _("To keep them also for a book deleted on a computer, let Fern save them each time you close a book.") },
}) do
    entry.stock = entry.start
    entry.prefix = true
    M.questions[#M.questions + 1] = entry
end

P.reword(Statistics.questions)
P.reword(M.questions)
P.reword({
    { stock = _("You've reached the end of the document.\nThe current book has been marked as finished."),
        title = _("You’ve reached the end"), body = _("The book is marked as finished.") },
    { stock = _("Could not open next file. Sort by date does not support this feature."), title = _("No next book"),
        body = _("Your books are sorted by date, so there is no next one. Choose another order in Library.") },
})

for name, hook in pairs({ status = hookStatus, information = hookInformation, archive = hookArchive }) do
    local ok, err = pcall(hook)
    if not ok then logger.warn("Fern book information:", name, err) end
end
userpatch.registerPatchPluginFunc("statistics", function(plugin)
    if off() then return end
    local ok, err = pcall(Statistics.install, plugin)
    if not ok then logger.warn("Fern statistics:", err) end
end)

package.loaded.fern_book_info = M
return M
