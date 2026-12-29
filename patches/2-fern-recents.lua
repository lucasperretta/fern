--[[
Recently opened on Home's shelves.

KOReader's list of the books opened last, in the window of 2-fern-collections.lua
(package.loaded.fern_shelf_list): the last one first, with Home's covers, progress
ribbons, download badges and book sheet.

- A star marks a book that is in a collection.
- A book whose file is gone stays as Deleted until the reader removes it: on its own
  sheet, or all of them with Remove deleted files… in Filter.
- A book removed with Remove download stays too, by the note of the removed
  downloads, and a tap downloads it again. It never counts as deleted.
- Removing a book never touches its file, and Undo puts it back in its place.

Delete this file to get the stock list back.
]]
local History = require("apps/filemanager/filemanagerhistory")
local ReadHistory = require("readhistory")
local ffiUtil = require("ffi/util")

-- KOReader timestamps the first entry before saving the book. It may be
-- gone by then, and a link may no longer lead to the book we opened.
local init, update = History.init, ReadHistory.updateLastBookTime
if type(init) == "function" and type(update) == "function" then
    function History:init(...)
        local doc = self.ui.document
        if doc and doc.file then self._fern_open_file = ffiUtil.realpath(doc.file) end
        return init(self, ...)
    end

    function ReadHistory:updateLastBookTime(no_flush)
        local Reader = package.loaded["apps/reader/readerui"]
        local reader = Reader and Reader.instance
        local history = reader and reader.document and reader.history
        local first = self.hist[1]
        if history and first and first.file and first.file == history._fern_open_file then
            return update(self, no_flush)
        end
    end
end

local M = package.loaded.fern_shelf_list
if not M then return end

local DocSettings = require("docsettings")
local ReadCollection = require("readcollection")
local util = require("util")
local _ = require("gettext")
local T = ffiUtil.template

-- The books opened last, on the Kobo or not, the last one first.
local function recentBooks(win)
    local items, seen = {}, {}
    for __, entry in ipairs(ReadHistory.hist) do
        local item = win:bookItem(entry.file)
        item.time, seen[entry.file] = tonumber(entry.time) or 0, true
        items[#items + 1] = item
    end
    for uuid, record in pairs(M.removedBooks()) do
        local time = tonumber(record.opened)
        if time and not seen[record.real] and not seen[record.path] then
            local item = win:remoteItem(uuid, record)
            item.time = time
            items[#items + 1] = item
        end
    end
    for index, item in ipairs(items) do item.place = index end
    table.sort(items, function(a, b)
        if a.time ~= b.time then return a.time > b.time end
        return a.place < b.place
    end)
    return items
end

-- Takes books out of the list. Returns what puts them back at their time.
local function takeOut(files)
    local entries, notes = {}, {}
    for file in pairs(files) do
        local index = ReadHistory:getIndexByFile(file)
        if index then
            local entry = ReadHistory.hist[index]
            -- KOReader also removes the history file older versions kept for a book.
            local path = DocSettings:getHistoryPath(entry.file)
            local old = io.open(path, "rb")
            entries[#entries + 1] = { entry = entry, path = path, old = old and old:read("*a") }
            if old then old:close() end
            ReadHistory:removeItem(entry, index, true)
        end
    end
    for __, record in pairs(M.removedBooks()) do
        if (files[record.real] or files[record.path]) and record.opened then
            notes[record], record.opened = record.opened, nil
        end
    end
    if #entries > 0 then ReadHistory:_flush() end
    if next(notes) then M.saveRemovedBooks() end
    return function()
        for __, taken in ipairs(entries) do
            if not ReadHistory:getIndexByFile(taken.entry.file) then
                local at = 1
                while ReadHistory.hist[at] and ReadHistory.hist[at].time > taken.entry.time do at = at + 1 end
                table.insert(ReadHistory.hist, at, taken.entry)
                if taken.old then util.writeToFile(taken.old, taken.path) end
            end
        end
        for record, opened in pairs(notes) do record.opened = record.opened or opened end
        if #entries > 0 then ReadHistory:_flush() end
        if next(notes) then M.saveRemovedBooks() end
    end
end

local function remove(win, files)
    local count = util.tableSize(files)
    local undo = takeOut(files)
    M.touched(win)
    M.offerUndo(win, count == 1 and _("Removed from Recently opened") or T(_("%1 books removed"), count), undo)
end

local remove_row = { label = _("Remove from Recently opened"), run = function(win, item)
    remove(win, { [item.file] = true })
end }

-- The collections the list is filtered by, as one word: a name, or how many.
local function collectionsName(names)
    local count, only = 0, nil
    for name in pairs(names or {}) do count, only = count + 1, name end
    if count == 0 then return end
    return count == 1 and M.collectionTitle(only) or T(_("%1 collections"), count)
end

local function inCollections(win, item, names)
    for name in pairs(names or {}) do
        if item.remote then
            local inside = false
            for uuid, record in pairs(M.removedBooks()) do
                if uuid == item.storyteller_uuid then inside = record.collections[name] ~= nil end
            end
            if not inside then return false end
        elseif not ReadCollection:isFileInCollection(item.file, name) then
            return false
        end
    end
    return true
end

local function filterSheet(win, view)
    local counts, gone = { all = #view.everything }, {}
    for __, item in ipairs(view.everything) do
        local status = win:status(item)
        counts[status] = (counts[status] or 0) + 1
        if item.missing then gone[item.file] = true end
    end
    local function choose(p, filter, collections)
        p:close()
        view:setFilter(win, filter, collections)
    end
    M.openSheet(win, { title = _("Filter books"), header_icon = "filter", build = function(p)
        M.row(p, { label = _("All"), value = tostring(counts.all), checked = not view:filtered(),
            run = function() choose(p, "all") end })
        for __, status in ipairs(M.statuses) do
            M.row(p, { label = status[2], value = tostring(counts[status[1]] or 0), checked = view.filter == status[1],
                run = function() choose(p, status[1], view.collections) end })
        end
        M.row(p, { label = _("Collection"), value = collectionsName(view.collections) or _("Any"), arrow = true,
            run = function()
                p:close()
                M.chooseCollections(win, { title = _("Filter by collection"), filter = true,
                    selected = view.collections, choose = function(names)
                        view:setFilter(win, view.filter, next(names) and names or nil)
                    end })
            end })
        M.row(p, { label = _("Remove deleted files…"), enabled = next(gone) ~= nil and M.knowsRemoved(), run = function()
            p:close()
            M.askRemoveDeleted(util.tableSize(gone), function() remove(win, gone) end)
        end })
    end })
end

local function recentView()
    local view = { name = "history", star_mark = true, remove = remove_row,
        filter = G_reader_settings:readSetting("history_filter", "all") }
    function view:load(win)
        self.everything = recentBooks(win)
        self:dropIdle()
        self.items = {}
        for __, item in ipairs(self.everything) do
            if (self.filter == "all" or win:status(item) == self.filter) and inCollections(win, item, self.collections) then
                self.items[#self.items + 1] = item
            end
        end
    end
    -- The status stays for the next time, as in KOReader; the collection does not.
    function view:keepFilter(filter, collections)
        self.filter, self.collections, self.page = filter, collections, 1
        G_reader_settings:saveSetting("history_filter", filter)
    end
    function view:setFilter(win, filter, collections)
        self:keepFilter(filter, collections)
        win:reload()
    end
    -- A filter with nothing left to filter goes off: Deleted once no file is gone, and
    -- every one of an empty list.
    function view:dropIdle()
        if #self.everything == 0 then
            if self:filtered() then self:keepFilter("all") end
            return
        end
        if self.filter ~= "deleted" then return end
        for __, item in ipairs(self.everything) do if item.missing then return end end
        self:keepFilter("all", self.collections)
    end
    function view:filtered() return self.filter ~= "all" or self.collections ~= nil end
    -- The status and each collection count as one filter.
    function view:note()
        local on = {}
        for __, status in ipairs(M.statuses) do
            if status[1] == self.filter then on[1] = status[2] end
        end
        for name in pairs(self.collections or {}) do on[#on + 1] = M.collectionTitle(name) end
        return M.filterNote(on)
    end
    function view:head(win)
        local on = self:filtered()
        return { title = _("Recently opened"), note = self:note(),
            count = on and T(_("%1 of %2"), #self.items, #self.everything)
                or M.bookCount(#self.everything),
            clear = on and function() self:setFilter(win, "all", nil) end or nil }
    end
    function view:foot(win)
        if #self.everything == 0 then return {} end
        return { right = { { id = "filter", icon = "filter", dot = self:filtered(),
            run = function() filterSheet(win, self) end } } }
    end
    function view:empty()
        if #self.everything == 0 then
            return { title = _("No books yet"), text = _("Books you open appear here, newest first.") }
        end
        return { title = _("No books here"), text = _("Nothing in this list matches the filter.") }
    end
    -- Search looks in the books the list shows: Show all is the way to all of them.
    function view:search()
        return { name = "history", star_mark = true, remove = self.remove, note = function() return self:note() end,
            books = function(win)
                self:load(win)
                return self.items
            end }
    end
    function view:actions(win)
        M.fileActions(win, function(p, files)
            M.row(p, { label = remove_row.label, icon = "x", enabled = next(files) ~= nil, run = function()
                p:close()
                win:endSelection()
                remove(win, files)
            end })
        end)
    end
    return view
end

local stock = { show = History.onShowHist, search = History.onSearchHistory, metadata = History.onBookMetadataChanged }

function History:onShowHist(search)
    local open = self.booklist_menu
    if open and open.view and not open.closed then open:leave() end
    local win = M.openList(self, recentView())
    if not win then return stock.show(self, search) end
    if search and search.search_string then
        win:startSearch()
        win:setQuery(win.view.finder, search.search_string)
    end
    return true
end

-- From a gesture: the list with its search open.
function History:onSearchHistory()
    if self.booklist_menu and not self.booklist_menu.view then return stock.search(self) end
    if not self.booklist_menu then self:onShowHist() end
    if self.booklist_menu and self.booklist_menu.view then self.booklist_menu:startSearch() end
    return true
end

function History:onBookMetadataChanged(changed)
    if self.booklist_menu and self.booklist_menu.view then
        self.booklist_menu:resetBookInfoCache()
        self.booklist_menu:dropCovers()
        self.booklist_menu:changed()
        return
    end
    return stock.metadata(self, changed)
end

-- This list has an Undo and Fern's names of its own.
History._fern_undo, History._fern_names = true, true
