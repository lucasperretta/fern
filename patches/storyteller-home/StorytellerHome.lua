local module_dir = ...
local lfs = require("libs/libkoreader-lfs")
local Model = dofile(module_dir .. "/StorytellerHomeModel.lua")
local Transport = dofile(module_dir .. "/StorytellerHomeTransport.lua")
local search_path = module_dir .. "/StorytellerHomeSearch.lua"
local _, _, search_errno = lfs.attributes(search_path, "mode")
if search_errno == 2 then -- ENOENT
    search_path = module_dir .. "/../STHOME/SEARCH.LUA"
end
local Search = dofile(search_path)
local ButtonDialog = require("ui/widget/buttondialog")
local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local FFIUtil = require("ffi/util")
local InfoMessage = require("ui/widget/infomessage")
local NetworkMgr = require("ui/network/manager")
local NetworkListener = require("ui/network/networklistener")
local UIManager = require("ui/uimanager")
local ffi = require("ffi")
local json = require("json")
local logger = require("logger")
local sha256 = require("ffi/sha2").sha256
local util = require("util")
local _ = require("gettext")
local parent_death_signal = 1 -- Linux PR_SET_PDEATHSIG
if ffi.os == "Linux" then ffi.cdef("int prctl(int option, ...);") end

local Home = {}
Home.__index = Home
local states, jobs = {}, {}
local active_view, catalog_account, catalog_connected
local catalog_context = 0
local max_downloads = 2
local function downloadKey(uuid)
    return "download:" .. uuid
end
local cache_root = DataStorage:getDataDir() .. "/cache/storyteller-home/"
local extensions = { "webp", "jpg", "png" }

-- Every caller reports a failure, so the message stays until it is tapped.
local function announce(text)
    UIManager:show(InfoMessage:new{ text = text })
end

local function showSign(kind, detail)
    local sign = package.loaded.kobo_status_sign
    if sign and sign.show then pcall(sign.show, { kind = kind, detail = detail }) end
end

local function readJSON(path)
    local file = io.open(path, "rb")
    if not file then return end
    local content = file:read("*a")
    file:close()
    local ok, value = pcall(json.decode, content)
    if ok and type(value) == "table" then return value end
end

local function writeJSON(path, value)
    local ok, content = pcall(json.encode, value)
    if not ok then return end
    local file = io.open(path .. ".new", "wb")
    if not file then return end
    local wrote = file:write(content)
    local finished = file:close()
    if wrote and finished and os.rename(path .. ".new", path) then return true end
    os.remove(path .. ".new")
end

local function clearJob(job, discard_partial)
    os.remove(job.output)
    os.remove(job.output .. ".new")
    os.remove(job.output .. ".progress")
    os.remove(job.output .. ".progress.new")
    if job.partial and (discard_partial or not job.is_download) then
        os.remove(job.partial)
        os.remove(job.partial .. ".resume")
        os.remove(job.partial .. ".resume.tmp")
    end
end

-- Worker logs name the job kind, never the book or the server.
local function jobLabel(kind)
    return kind:sub(1, 9) == "download:" and "download" or kind
end

local function startJob(state, kind, partial, task, progress, done)
    if state[kind] then return end
    local path = os.tmpname()
    if not path then return end
    local job = {
        output = path, partial = partial, state = state, kind = kind,
        is_download = kind:sub(1, 9) == "download:", started = os.time(),
    }
    local parent_pid = ffi.C.getpid()
    local pid = FFIUtil.runInSubProcess(function()
        if ffi.os == "Linux" then
            local signal = ffi.cast("unsigned long", 9)
            local zero = ffi.cast("unsigned long", 0)
            if ffi.C.prctl(parent_death_signal, signal, zero, zero, zero) ~= 0
                    or ffi.C.getppid() ~= parent_pid then return end
        end
        local ok, result = pcall(task, path)
        if not ok then
            logger.warn("Storyteller Home:", jobLabel(kind), "worker error:",
                Transport.redact(result, state.settings))
        elseif type(result) == "table" and not writeJSON(path, result) then
            logger.warn("Storyteller Home:", jobLabel(kind), "worker could not write its result")
        end
    end)
    if not pid then
        logger.warn("Storyteller Home: could not start the", jobLabel(kind), "worker")
        clearJob(job)
        return
    end
    state[kind], jobs[job], job.pid = job, true, pid
    job.poll = function()
        if not jobs[job] then return end
        if FFIUtil.isSubProcessDone(pid) then
            local result = readJSON(path)
            if not result then
                -- Not a network error: the worker crashed, was killed or lost its result.
                logger.warn("Storyteller Home:", jobLabel(kind), "worker ended without a result after",
                    os.time() - job.started, "s")
            end
            state[kind], jobs[job] = nil, nil
            local ok = pcall(done, result)
            clearJob(job)
            if not ok then logger.warn("Storyteller Home: could not publish a background job") end
        else
            if progress then pcall(progress, path) end
            UIManager:scheduleIn(1, job.poll)
        end
    end
    UIManager:scheduleIn(1, job.poll)
    return job
end

local function stopJob(job, discard_partial, keep_completed)
    UIManager:unschedule(job.poll)
    if not FFIUtil.isSubProcessDone(job.pid) then
        -- A stopped job publishes nothing, so a Fern restart or a cancel never
        -- reads as a network error.
        logger.info("Storyteller Home: stopped the running", jobLabel(job.kind), "worker after",
            os.time() - job.started, "s")
        -- The process cannot be recycled until this parent reaps it.
        ffi.C.kill(job.pid, 9)
        FFIUtil.isSubProcessDone(job.pid, true)
    end
    if keep_completed then
        local result = readJSON(job.output)
        if result and result.extension then
            job.poll()
            return false
        end
    end
    job.state[job.kind], jobs[job] = nil, nil
    clearJob(job, discard_partial)
    return true
end

function Home.stopWorkers()
    for job in pairs(jobs) do stopJob(job, false) end
end

-- Storyteller Sync's own defaults (main.lua at the pinned commit). Earlier Home builds
-- stored an empty table before the plugin could add them. The plugin's table always
-- holds both sync strategies, and no menu removes them, so a table with neither came
-- from Home: fill in only the missing defaults and keep everything else. Not
-- auto_sync: the plugin works it out from the user's choice (R80). On upgrade
-- it keeps only a stored true as that choice; a stored false, which earlier
-- builds and Home's earlier repair wrote, gets the new default (on).
local SYNC_DEFAULTS = { pages_before_update = 5, sync_forward = 1, sync_backward = 3 }

local function repairSyncDefaults(settings)
    if settings.sync_forward ~= nil or settings.sync_backward ~= nil then return end
    for key, value in pairs(SYNC_DEFAULTS) do
        if settings[key] == nil then settings[key] = value end
    end
end

local function accountState()
    -- No default here: readSetting would store it before the plugin stores its own.
    local settings = G_reader_settings:readSetting("storyteller_sync")
    if type(settings) == "table" then repairSyncDefaults(settings) end
    if type(settings) ~= "table" or type(settings.server_url) ~= "string"
            or type(settings.auth_token) ~= "string" or settings.auth_token == "" then
        catalog_account = nil
        return
    end
    -- Scope offline data to the authenticated account without storing its token in the cache.
    local key = sha256(settings.server_url .. "\0" .. settings.auth_token)
    if key ~= catalog_account then
        catalog_account = key
        catalog_context = catalog_context + 1
    end
    if not states[key] then
        local dir = cache_root .. key .. "/"
        util.makePath(dir .. "covers")
        local saved = readJSON(dir .. "catalog.json") or {}
        states[key] = {
            settings = { server_url = settings.server_url, auth_token = settings.auth_token },
            dir = dir, key = key,
            books = saved.books or {},
            downloads = readJSON(dir .. "downloads.json") or {},
        }
    end
    return states[key]
end

local function coverFile(state, hash)
    if not hash then return end
    for _, ext in ipairs(extensions) do
        local name = hash .. "." .. ext
        if lfs.attributes(state.dir .. "covers/" .. name, "mode") == "file" then return name end
    end
end

-- On screen: shown, and not under a full-screen window such as History.
local function onScreen(view)
    if not view.visible() then return false end
    local manager = view.chooser and view.chooser.ui
    if not manager or not UIManager.topdown_widgets_iter then return true end
    for window in UIManager:topdown_widgets_iter() do
        if window == manager then return true end
        if window.covers_fullscreen and not window.invisible then return false end
    end
    return true
end

local function currentView(state)
    local view = state.view
    if view and view.state == state and view.visible() and accountState() == state then return view end
end

function Home.new(chooser, visible, audio)
    local state = accountState()
    local self = setmetatable({
        chooser = chooser, visible = visible, getAudio = audio,
        state = state, query = "", cover_on_screen = {}, badges = {},
    }, Home)
    active_view = self
    if state then state.view = self end
    return self
end

function Home:hideSearchKeyboard()
    if self.search then Search.hideKeyboard(self.search) end
end

function Home:searchSnapshot()
    local input = self.search and self.search.input
    return {
        query = input and input:getText() or self.query,
        open = self.search_open,
        keyboard = input and input:isKeyboardVisible() or false,
    }
end

function Home:dispose()
    if self.sync_popup then self.sync_popup:close() end
    if self.sort_sheet then self.sort_sheet:close() end
    -- Folder actions / selection Actions (plus_dialog) and the footer More sheet.
    local manager = self.chooser and self.chooser.ui
    local sheets = package.loaded.kobo_home_sheets
    if sheets and sheets.closeAll then
        sheets.closeAll(manager)
    elseif manager and manager._kobo_more_sheet then
        manager._kobo_more_sheet:close()
    end
    self.search_open = false
    if self.search then
        Search.dispose(self.search)
        self.search = nil
    end
    if self.state and self.state.view == self then self.state.view = nil end
    if active_view == self then active_view = nil end
end

function Home:useCurrentAccount()
    local state = accountState()
    if state == self.state then return state end
    if self.state and self.state.view == self then self.state.view = nil end
    self.state = state
    self.local_books = nil
    if state then state.view = self end
    return state
end

local function catalogConnection()
    local wifi_on = NetworkMgr:isWifiOn()
    local connected = wifi_on and NetworkMgr:isConnected()
    if catalog_connected and not connected then catalog_context = catalog_context + 1 end
    catalog_connected = connected
    if not wifi_on then return false, _("Wi-Fi is off.") end
    if not connected then return false, _("Wi-Fi is not connected.") end
    return true
end

function Home:catalogStatus()
    local state = accountState()
    local connected, message = catalogConnection()
    if not connected then return "offline", message end
    if not state then return "signed_out" end
    if state.catalog_job then return "refreshing", nil, state.catalog_job.receipt end
    if state.catalog_context == catalog_context then
        return state.catalog_status, state.catalog_error, state.catalog_receipt
    end
    return "unknown"
end

local function catalogChanged()
    local view = active_view
    if view and view.visible() and view.catalog_changed then view.catalog_changed() end
end

local function publishCatalogStatus(state, context, status, message, receipt, requested)
    local current = catalogConnection() and accountState() == state and context == catalog_context
    if current then
        state.catalog_context, state.catalog_status, state.catalog_error = context, status, message
        state.catalog_receipt = receipt
    end
    catalogChanged()
    if not current then return end
    if status == "ready" then
        state.catalog_notice_status, state.catalog_notice_error = nil, nil
        if requested then showSign("sync", _("The Storyteller catalog is up to date.")) end
    elseif status == "error" or status == "login" or requested and status == "setup" then
        if requested or state.catalog_notice_status ~= status or state.catalog_notice_error ~= message then
            state.catalog_notice_status, state.catalog_notice_error = status, message
            showSign("sync-failed", message or _("Couldn’t sync the Storyteller catalog."))
        end
    end
end

-- Keep the result tied to one connection even when Home is closed.
local radio_update_pending
local function updateCatalogConnection()
    radio_update_pending = false
    catalogChanged()
end

-- Wi-Fi connecting and a wake refresh the catalog while Home is on screen. One
-- tick at a time; refresh() merges calls under 3 s apart, never starts a second
-- request while one runs, and waits for a connection when there is none yet.
local event_refresh_pending
local function refreshAfterEvent()
    event_refresh_pending = false
    local view = active_view
    if view and onScreen(view) then view:refresh(false) end
end

local requestFullCovers -- defined with the full-size covers below

local function watchNetworkEvent(name, invalidate, refresh)
    local original = NetworkListener[name]
    NetworkListener[name] = function(self, ...)
        if invalidate then
            catalog_context = catalog_context + 1
            catalog_connected = false
        end
        if active_view and not radio_update_pending then
            radio_update_pending = true
            UIManager:nextTick(updateCatalogConnection)
        end
        if name == "onNetworkConnected" then requestFullCovers() end
        if refresh and active_view and not event_refresh_pending then
            event_refresh_pending = true
            UIManager:nextTick(refreshAfterEvent)
        end
        if original then return original(self, ...) end
    end
end

watchNetworkEvent("onNetworkConnecting", true)
watchNetworkEvent("onNetworkDisconnecting", true)
watchNetworkEvent("onNetworkDisconnected", true)
watchNetworkEvent("onSuspend", true)
watchNetworkEvent("onNetworkConnected", false, true)
watchNetworkEvent("onResume", false, true)

function Home:attachSearch(chooser, width, height)
    if not self.search_open or chooser ~= self.chooser then return end
    if not self.search then
        local field = Search.new(self, width, height)
        self.search = field
        local show_keyboard = self.show_search_keyboard ~= false
        self.show_search_keyboard = nil
        if show_keyboard then
            UIManager:nextTick(function()
                if self.search == field and self.visible() then Search.showKeyboard(field) end
            end)
        end
    end
    return self.search
end

function Home:rebuild(reset)
    if not self.visible() then return end
    local chooser = self.chooser
    if reset then chooser.path_items[chooser.path] = 1 end
    self.rebuilding = true
    chooser:refreshPath()
    self.rebuilding = false
end

function Home:toggleSearch()
    local old = self.search
    self.search_open = not self.search_open
    if not self.search_open then self.search, self.query = nil, "" end
    self:rebuild(not self.search_open)
    if old and not self.search_open then Search.dispose(old) end
end

function Home:serverBooksVisible()
    return G_reader_settings:nilOrTrue("storyteller_home_show_remote")
end

function Home:toggleServerBooks()
    G_reader_settings:flipNilOrTrue("storyteller_home_show_remote")
    G_reader_settings:flush()
    self:rebuild(true)
end

local sort_modes = {
    {"last_read", _("Last read")},
    {"title_asc", _("Title A–Z")},
    {"title_desc", _("Title Z–A")},
    {"author", _("Author A–Z")},
    {"series", _("Series order")},
    {"recently_added", _("Recently added")},
}
-- The Home sort sheet (2-kobo-home-sheets.lua) reads the same choices.
Home.sort_modes = sort_modes

function Home:sortMode()
    return G_reader_settings:readSetting("storyteller_home_sort", "last_read")
end

function Home:setSortMode(mode)
    if mode == self:sortMode() then return end
    G_reader_settings:saveSetting("storyteller_home_sort", mode)
    G_reader_settings:flush()
    self:rebuild(true)
end

function Home:showSortMenu()
    local dialog
    local selected = self:sortMode()
    local buttons = {}
    for _, option in ipairs(sort_modes) do
        local mode, label = option[1], option[2]
        buttons[#buttons + 1] = {{
            text = (mode == selected and "✓  " or "") .. label,
            callback = function()
                UIManager:close(dialog)
                self:setSortMode(mode)
            end,
        }}
    end
    dialog = ButtonDialog:new{ title = _("Sort books"), buttons = buttons }
    UIManager:show(dialog)
end

function Home:setQuery(query)
    if query == self.query or not self.search then return end
    self.query = query
    self:rebuild(true)
end

local function readIdentity(item, bookinfo)
    local settings, info
    local reader = package.loaded["apps/reader/readerui"]
    local ui = type(reader) == "table" and reader.instance
    if ui and ui.document and (ui.document.file or ui.document.file_path) == item.path and ui.doc_settings then
        settings = ui.doc_settings
    elseif DocSettings:hasSidecarFile(item.path) then
        settings = DocSettings:open(item.path)
    end
    if bookinfo then info = bookinfo:getBookInfo(item.path, false) end
    return settings and settings:readSetting("storyteller_book_uuid"),
        info and info.title, info and info.authors, info and info.series, info and info.series_index
end

local function virtualEntry(state, book, path, added_at)
    return {
        text = book.title, path = path or state.dir .. "remote-" .. book.uuid,
        is_file = true,
        storyteller_book = book,
        storyteller_local = path ~= nil,
        storyteller_uuid = book.uuid,
        storyteller_sort = {
            title = book.title, author = book.author, series = book.series,
            series_index = book.series_index, added_at = path and (added_at or 0) or (book.added_at or ""),
            last_read = path and (lfs.attributes(path, "access") or 0) or 0,
        },
    }
end

function Home:items(items, bookinfo)
    local state = self.state
    local books = state and state.books or {}
    local selection = self.chooser.ui and self.chooser.ui.selected_files
    local show_remote = self:serverBooksVisible()
    local local_items, remote_items, other = {}, {}, {}
    self.cover_on_screen, self.badges = {}, {}
    local identity = {}
    local function readItem(item)
        local result = identity[item]
        if not result then
            local uuid, title, author, series, series_index = readIdentity(item, bookinfo)
            result = { uuid = uuid, title = title, author = author, series = series, series_index = tonumber(series_index) }
            identity[item] = result
        end
        return result.uuid, result.title, result.author
    end
    local matched = Model.matchLocal(items, books, readItem)
    self.local_books = matched
    local by_uuid = {}
    for _, book in ipairs(books) do by_uuid[book.uuid] = book end
    for _, item in ipairs(items) do
        local book = by_uuid[item.storyteller_uuid]
        local info = identity[item] or {}
        local download = state and state.downloads[item.storyteller_uuid]
        if type(download) == "table" and download.path == item.path then
            item.storyteller_cover_book = book or download.book
        elseif info.uuid then
            item.storyteller_cover_book = book
        else
            item.storyteller_cover_book = nil
        end
        if item.is_file and Model.matchText(self.query, item.text, info.title, info.author, info.series,
                book and book.title, book and book.author, book and book.series) then
            item.storyteller_sort = {
                title = info.title or (book and book.title) or item.text,
                author = info.author or (book and book.author),
                series = info.series or (book and book.series),
                series_index = info.series_index or (book and book.series_index),
                added_at = item.attr.change or item.attr.modification or 0,
                last_read = item.attr.access or 0,
            }
            local_items[#local_items + 1] = item
        elseif not item.is_file and self.query == "" then
            other[#other + 1] = item
        end
    end
    if state then
        for uuid, download in pairs(state.downloads) do
            if not matched[uuid] and type(download) == "table" and type(download.path) == "string"
                    and lfs.attributes(download.path, "mode") == "file" then
                local book = by_uuid[uuid] or download.book
                if book and Model.matchText(self.query, book.title, book.author, book.series) then
                    local entry = virtualEntry(state, book, download.path, download.added_at)
                    entry.dim = selection and selection[entry.path]
                    local_items[#local_items + 1] = entry
                end
                matched[uuid] = download.path
            end
        end
        if show_remote then
            for _, book in ipairs(books) do
                if not matched[book.uuid] and Model.matchText(self.query, book.title, book.author, book.series) then
                    remote_items[#remote_items + 1] = virtualEntry(state, book)
                end
            end
        end
    end
    -- Use the same access time as KOReader's last-read sort.
    local mode = self:sortMode()
    Model.sort(local_items, mode, true)
    Model.sort(remote_items, mode)
    for _, item in ipairs(remote_items) do local_items[#local_items + 1] = item end
    for _, item in ipairs(other) do local_items[#local_items + 1] = item end
    return local_items
end

function Home:coverFor(book)
    local state = self.state
    if not state then return end
    local current = coverFile(state, book.cover_hash)
    local name = current or book.cached_cover
    if type(name) == "string" and name:match("^%x+%.[a-z]+$")
            and (current or lfs.attributes(state.dir .. "covers/" .. name, "mode") == "file") then
        return state.dir .. "covers/" .. name
    end
end

function Home:watchCover(book)
    local cover = self:coverFor(book)
    self.cover_on_screen[book] = cover or false
    return cover
end

function Home:updateVisibleCovers()
    if not self.visible() then return end
    for book, known in pairs(self.cover_on_screen) do
        if (self:coverFor(book) or false) ~= known then
            self:rebuild(false)
            if self.book_popup then self.book_popup:refreshSoon() end
            return
        end
    end
end

-- Full-size covers. The grid's covers are small (s=352). Large screens (sleep
-- screen, Book details, Book cover, listening lock screen) draw a linked
-- book's cover through FernStorytellerCover.render, which prefers a full-size
-- copy: the server's original, kept as covers/full/<cover_hash>.<ext> only for
-- books on the Kobo. Those are the downloads (a downloads.json record whose
-- file is here) and the books FernStorytellerCover has drawn, linked by their
-- sidecar or a download: it leaves covers/full/<cover_hash>.want holding the
-- book's path. Copies are fetched in the background after the small covers,
-- when a download finishes, when Wi-Fi connects, when a book opens and when a
-- new marker appears, only on Wi-Fi already connected. The refresh removes
-- copies and markers no book still uses.
local function fullCoverFile(state, hash)
    if type(hash) ~= "string" then return end
    for _, ext in ipairs(extensions) do
        local name = hash .. "." .. ext
        if lfs.attributes(state.dir .. "covers/full/" .. name, "mode") == "file" then return name end
    end
end

local function validCoverHash(hash)
    return type(hash) == "string" and #hash == 64 and hash:match("^%x+$") and hash
end

local function fullCoverNames(state)
    local listed, iterate, handle = pcall(lfs.dir, state.dir .. "covers/full/")
    local names = {}
    if not listed or type(iterate) ~= "function" then return names end
    for name in iterate, handle do names[#names + 1] = name end
    return names
end

local function readMarker(path)
    local file = io.open(path, "rb")
    if not file then return end
    local content = file:read("*a")
    file:close()
    return type(content) == "string" and content ~= "" and content or nil
end

-- cover_hash → true for each book on the Kobo: downloads still here (the
-- catalog's cover when it lists the book, else the record's, as
-- FernStorytellerCover does), and markers whose book is still here and whose
-- hash the catalog still lists. With stale, also the markers to remove.
local function wantedFullCovers(state, stale)
    local by_uuid, listed, wanted = {}, {}, {}
    for _, book in ipairs(state.books) do
        if type(book) == "table" then
            if book.uuid then by_uuid[book.uuid] = book end
            local hash = validCoverHash(book.cover_hash)
            if hash then listed[hash] = true end
        end
    end
    for uuid, download in pairs(state.downloads) do
        if type(download) == "table" and type(download.path) == "string"
                and lfs.attributes(download.path, "mode") == "file" then
            local book = by_uuid[uuid] or download.book
            local hash = type(book) == "table" and validCoverHash(book.cover_hash)
            -- Book link takes precedence over the original download record.
            -- Recheck before pruning or fetching, as for USB books below.
            if stale or not fullCoverFile(state, hash) then
                local ok, linked = pcall(readIdentity, download)
                if ok and linked and linked ~= uuid then
                    hash = by_uuid[linked] and validCoverHash(by_uuid[linked].cover_hash)
                end
            end
            if hash then wanted[hash] = true end
        end
    end
    local folder = state.dir .. "covers/full/"
    for _, name in ipairs(fullCoverNames(state)) do
        local hash = name:match("^(%x+)%.want$")
        if hash and #hash == 64 then
            local book_path = readMarker(folder .. name)
            local current = listed[hash] and book_path and lfs.attributes(book_path, "mode") == "file"
            if current and (stale or not fullCoverFile(state, hash)) then
                -- A USB book can be linked to another edition while both
                -- covers are still in the catalog. Keep the copy on read errors.
                local ok, uuid = pcall(readIdentity, {path = book_path})
                if ok and uuid then current = by_uuid[uuid] and by_uuid[uuid].cover_hash == hash end
            end
            if current then
                wanted[hash] = true
            elseif stale then
                stale[#stale + 1] = folder .. name
            end
        end
    end
    return wanted
end

-- Covers the server answered for with something unusable (too large, not an
-- image, an HTTP error) are not asked again until Fern restarts. Three
-- failures in a row end the batch, as for the small covers.
local function startFullCovers(state)
    if state.covers_job or not NetworkMgr:isConnected() then return end
    if state.full_covers_job then
        state.full_covers_again = true
        return
    end
    state.full_covers_again = nil
    state.full_covers_refused = state.full_covers_refused or {}
    local queue = {}
    for hash in pairs(wantedFullCovers(state)) do
        if not state.full_covers_refused[hash] and not fullCoverFile(state, hash) then
            queue[#queue + 1] = { cover_hash = hash }
        end
    end
    if #queue == 0 then return end
    table.sort(queue, function(a, b) return a.cover_hash < b.cover_hash end)
    local folder = state.dir .. "covers/full/"
    util.makePath(folder)
    local partial = folder .. ".download"
    startJob(state, "full_covers_job", partial, function()
        local failed_in_a_row, refused = 0, {}
        for _, book in ipairs(queue) do
            local ok, details, failure = Transport.cover(state.settings, book, nil, partial, true)
            if ok and os.rename(partial, folder .. book.cover_hash .. "." .. details.extension) then
                failed_in_a_row = 0
            else
                if not ok and failure == "error" then refused[#refused + 1] = book.cover_hash end
                failed_in_a_row = failed_in_a_row + 1
                if failed_in_a_row >= 3 then break end
            end
        end
        return { refused = refused }
    end, nil, function(result)
        for _, hash in ipairs(result and result.refused or {}) do
            if validCoverHash(hash) then state.full_covers_refused[hash] = true end
        end
        if state.full_covers_again then startFullCovers(state) end
    end)
end

-- Remove full-size copies and markers no book on the Kobo still uses (a book
-- deleted or removed, a changed cover_hash). Only <64 hex digits>.<image
-- extension> and <64 hex digits>.want files in covers/full/ are touched, and
-- never while a fetch runs.
local function pruneFullCovers(state)
    if state.full_covers_job then return end
    local folder = state.dir .. "covers/full/"
    local stale = {}
    local wanted, image = wantedFullCovers(state, stale), {}
    for _, ext in ipairs(extensions) do image[ext] = true end
    for _, name in ipairs(fullCoverNames(state)) do
        local hash, ext = name:match("^(%x+)%.(%l+)$")
        if hash and #hash == 64 and image[ext] and not wanted[hash] then
            stale[#stale + 1] = folder .. name
        end
    end
    for i = 1, #stale do os.remove(stale[i]) end
end

-- Outside Home too (a book open for days): the current account's fetch, on
-- connected Wi-Fi only, one tick later so no caller waits.
local full_covers_tick
function requestFullCovers()
    if full_covers_tick then return end
    full_covers_tick = true
    UIManager:nextTick(function()
        full_covers_tick = nil
        if not NetworkMgr:isConnected() then return end
        local state = accountState()
        if state then startFullCovers(state) end
    end)
end
-- FernStorytellerCover calls this after it leaves a new marker.
package.loaded.storyteller_home_full_covers = requestFullCovers

local function startCovers(state)
    if state.covers_job or not NetworkMgr:isConnected() then return end
    local queue, seen = {}, {}
    local function add(book)
        local hash = book.cover_hash
        if not hash or seen[hash] then return end
        seen[hash] = true
        if not coverFile(state, hash) then queue[#queue + 1] = book end
    end
    local view = currentView(state)
    if view then for book in pairs(view.cover_on_screen) do add(book) end end
    for _, book in ipairs(state.books) do add(book) end
    if #queue == 0 then return startFullCovers(state) end
    local partial = state.dir .. "covers/.download"
    local batch = state.books
    local function repaint()
        local active = currentView(state)
        if active then active:updateVisibleCovers() end
    end
    startJob(state, "covers_job", partial, function()
        local failed_in_a_row = 0
        for _, book in ipairs(queue) do
            local ok, details = Transport.cover(state.settings, book, nil, partial)
            if ok and os.rename(partial, state.dir .. "covers/" .. book.cover_hash .. "." .. details.extension) then
                failed_in_a_row = 0
            else
                if details ~= "Storyteller returned an unsupported cover." then
                    failed_in_a_row = failed_in_a_row + 1
                end
                if failed_in_a_row >= 3 then break end
            end
        end
        return {}
    end, repaint, function()
        repaint()
        if state.books ~= batch then startCovers(state) else startFullCovers(state) end
    end)
end

-- A first network failure leaves one pending retry on the account. It runs
-- RETRY_DELAY s later if Wi-Fi is connected and Home is on screen; otherwise the
-- next refresh is the retry (Wi-Fi connecting or a wake with Home on screen, the
-- Sync popup). The first request to start uses it up, so a failure there is the
-- second and shows the badge. Success, another account and leaving Home for a
-- book end it. Nothing here turns Wi-Fi on or waits on a DNS check. The timer
-- runs as an automatic refresh, so a Wi-Fi or wake refresh under 3 s after it
-- is merged into it.
local RETRY_DELAY = 5

local function scheduleRetry(state, on_request, requested)
    local retry = { on_request = on_request, requested = requested }
    state.retry = retry
    logger.warn("Storyteller Home: catalog refresh failed on the network; retrying once")
    UIManager:scheduleIn(RETRY_DELAY, function()
        local view = active_view
        if state.retry ~= retry or state.catalog_job or not view or accountState() ~= state
                or not NetworkMgr:isConnected() or not onScreen(view) then
            return
        end
        view:refresh(false)
    end)
end

-- Leaving Home for a book: stop a catalog request still running (a stopped job
-- publishes nothing) and drop the pending retries. Covers and downloads go on.
function Home.stopCatalog()
    for job in pairs(jobs) do
        if job.kind == "catalog_job" then stopJob(job, false) end
    end
    for _, state in pairs(states) do state.retry = nil end
    -- A book opens: fetch any full-size copy it still lacks while Wi-Fi is up.
    requestFullCovers()
end

function Home:refresh(manual, reconnect, on_request, retry)
    local previous = self.state
    local state = self:useCurrentAccount()
    if previous ~= state then self:rebuild(false) end
    if not state then
        if self.catalog_changed then self.catalog_changed() end
        return
    end
    if state.catalog_job then
        if manual and state.catalog_job.receipt then state.catalog_job.receipt.requested = true end
        if on_request then on_request(state.catalog_job.receipt) end
        return
    end
    if not NetworkMgr:isConnected() then
        catalogChanged()
        if reconnect then
            NetworkMgr:willRerunWhenConnected(function()
                if self.visible() and accountState() == state then self:refresh(true, false, on_request) end
            end)
        end
        return
    end
    local pending = state.retry
    local requested = manual or pending and pending.requested
    if not manual then
        -- Coalesce duplicate Home notifications in the same navigation event. The
        -- pending retry is never merged away.
        local now = os.time()
        if not pending and state.last_access and now - state.last_access < 3 then return end
        state.last_access = now
    end
    if pending then
        state.retry, retry = nil, true
        on_request = on_request or pending.on_request
    end
    local allow_audio = self.getAudio() ~= nil
    local context = catalogConnection() and catalog_context
    local receipt = { requested = requested }
    state.catalog_receipt = nil
    local started = startJob(state, "catalog_job", nil, function()
        local raw, err, failure = Transport.catalog(state.settings)
        if not raw then return { error = err, failure = failure } end
        return { books = Model.normalize(raw, allow_audio) }
    end, nil, function(result)
        local view = currentView(state)
        if not result or not result.books then
            if result and result.error then
                logger.warn("Storyteller Home: catalog refresh failed:", tostring(result.failure), result.error)
                local failure = result.failure
                if failure == "offline" and not retry then
                    -- A network failure (no route, a time limit, a request on wake before
                    -- Wi-Fi is ready, an interrupted read) is "unreachable": the Sync popup
                    -- shows it, the Home badge doesn't. One quiet retry; a failure still
                    -- there after it is an "error", which shows the badge.
                    publishCatalogStatus(state, context, "unreachable", result.error)
                    scheduleRetry(state, on_request, receipt.requested)
                else
                    local status = (failure == "login" or failure == "setup" or failure == "signed_out")
                        and failure or "error"
                    publishCatalogStatus(state, context, status, result.error, nil, receipt.requested)
                end
            elseif on_request then
                publishCatalogStatus(state, context, "error", _("Couldn’t read the Storyteller catalog."),
                    nil, receipt.requested)
            else
                catalogChanged()
            end
            return
        end
        publishCatalogStatus(state, context, "ready", nil, receipt, receipt.requested)
        local known = {}
        for _, book in ipairs(state.books) do known[book.uuid] = book end
        for _, book in ipairs(result.books) do
            local old = known[book.uuid]
            if old and old.cover_hash ~= book.cover_hash then
                book.cached_cover = coverFile(state, old.cover_hash) or old.cached_cover
            elseif old then
                book.cached_cover = old.cached_cover
            end
        end
        -- Leave the cached grid in place when the server returns the same catalog.
        if not util.tableEquals(state.books, result.books) then
            writeJSON(state.dir .. "catalog.json", { books = result.books })
            state.books = result.books
            if view then view:rebuild(false) end
        end
        pruneFullCovers(state)
        startCovers(state)
    end)
    if started then
        started.receipt = receipt
        if on_request then on_request(receipt) end
    end
    if not started and (on_request or state.catalog_context ~= context or not state.catalog_status) then
        -- No detail: the Sync popup's label already says "Couldn’t start
        -- catalog sync".
        publishCatalogStatus(state, context, "setup", nil, nil, receipt.requested)
    else
        catalogChanged()
    end
end

function Home:recordBadge(uuid, box)
    self.badges[uuid] = box
end

function Home:downloadBadge(uuid)
    local state = self.state
    local job = state and state[downloadKey(uuid)]
    if job then return job.progress_label or true end
end

-- Resolve fresh local and catalog identities before each action. The account stamp
-- belongs to the tile's chooser, and the job object identifies one transfer.
function Home:resolveBook(uuid, account)
    local state = accountState()
    if not state or account ~= state or state ~= self.state then return end
    local transfer = state[downloadKey(uuid)]
    local record = state.downloads[uuid]
    local path = self.local_books and self.local_books[uuid]
    if not path or lfs.attributes(path, "mode") ~= "file" then path = record and record.path end
    if path and lfs.attributes(path, "mode") ~= "file" then path = nil end
    for _, book in ipairs(state.books) do
        if book.uuid == uuid then return book, path, transfer, state.download_errors and state.download_errors[uuid] end
    end
    if path and record then return record.book, path end
end

function Home:openLocal(path)
    if lfs.attributes(path, "mode") ~= "file" then return end
    if path:lower():match("%.epub$") then
        require("apps/filemanager/filemanagerutil").openFile(self.chooser.ui, path)
    else
        local audio = self.getAudio()
        if audio and audio:_audioOutputReady() then audio:_playAudioFile(path) end
    end
end

local function notifyBook(state, uuid)
    local view = currentView(state)
    if view and view.book_changed then return view.book_changed(uuid) end
end

function Home:cancelDownload(uuid, account, expected)
    local _, _, job = self:resolveBook(uuid, account)
    if not job or job ~= expected then return end
    -- When the worker wins the race, let its normal poll commit the verified file.
    if stopJob(job, true, true) then
        -- Off-page books have no badge: refresh nothing rather than the whole screen.
        if self.badges[uuid] then UIManager:setDirty(self.chooser.ui, "ui", self.badges[uuid], true) end
        notifyBook(account, uuid)
        return true
    end
end

-- Hidden partials of this book named by another account key (an earlier sign-in).
-- Nothing reads them again, and they hold disk space the free-space check counts,
-- so remove them, except the current one and any a running job owns.
local function removeStalePartials(folder, uuid, current)
    local owned = { [current] = true }
    for job in pairs(jobs) do
        if job.partial then owned[job.partial] = true end
    end
    local listed, iterate, handle = pcall(lfs.dir, folder)
    if not listed or type(iterate) ~= "function" then return end
    local prefix, stale = ".storyteller-" .. uuid .. "-", {}
    for name in iterate, handle do
        if name:sub(1, #prefix) == prefix then
            local base, suffix = name:sub(#prefix + 1):match("^([^%./]+%.part)(.*)$")
            if base and not owned[folder .. "/" .. prefix .. base]
                    and (suffix == "" or suffix == ".resume" or suffix == ".resume.tmp") then
                stale[#stale + 1] = folder .. "/" .. name
            end
        end
    end
    for i = 1, #stale do os.remove(stale[i]) end
end

function Home:startDownload(uuid, account)
    local book, path, job = self:resolveBook(uuid, account)
    if not book or path or job then return end
    local state = account
    local key = downloadKey(uuid)
    local active, reserved = 0, 0
    for job in pairs(jobs) do
        if job.is_download then
            active = active + 1
            reserved = reserved + math.max(0, job.expected_size - (lfs.attributes(job.partial, "size") or 0))
        end
    end
    if active >= max_downloads then
        announce(_("Two Storyteller downloads are already running."))
        return
    end
    if not NetworkMgr:isConnected() then
        NetworkMgr:willRerunWhenConnected(function()
            if self.visible() then self:startDownload(uuid, account) end
        end)
        return
    end
    local folder = self.chooser.path
    local partial = folder .. "/.storyteller-" .. book.uuid .. "-" .. state.key:sub(1, 12) .. ".part"
    removeStalePartials(folder, book.uuid, partial)
    local free = select(2, FFIUtil.df(folder))
    -- A checkpoint can be reused only with a saved server validator.
    local previous = lfs.attributes(partial .. ".resume", "mode") == "file"
        and (lfs.attributes(partial, "size") or 0) or 0
    local remaining = math.max(0, book.file_size - previous)
    if free and free < reserved + remaining + 24 * 1024 * 1024 then
        announce(_("There is not enough space to download this book."))
        return
    end
    local function redrawBadge()
        local view = currentView(state)
        local box = view and view.badges[book.uuid]
        -- The box sits on a cover: dither it like the cover's own refresh.
        if box then UIManager:setDirty(view.chooser.ui, "ui", box, true) end
    end
    local function progress(path)
        local downloaded = readJSON(path .. ".progress")
        if not downloaded then return end
        local value = downloaded.label
        local job = state[key]
        if job and value ~= job.progress_label then
            job.progress_label = value
            redrawBadge()
            notifyBook(state, book.uuid)
        end
    end
    state.download_errors = state.download_errors or {}
    local function reportFailure(message)
        state.download_errors[uuid] = message
        redrawBadge()
        return notifyBook(state, uuid)
    end
    local started = startJob(state, key, partial, function(path)
        local updated = 0
        local ok, extension = Transport.download(state.settings, book, partial, function(bytes, total)
            local now = os.time()
            if updated == now then return end
            updated = now
            local label = total and total > 0 and (math.min(99, math.floor(bytes * 100 / total)) .. "%")
                or (math.floor(bytes / 1048576) .. "M")
            writeJSON(path .. ".progress", { label = label })
        end)
        return ok and { extension = extension } or { error = extension }
    end, progress, function(result)
        local view = currentView(state)
        if not result or not result.extension then
            local message = result and result.error or _("Couldn’t download the book.")
            logger.warn("Storyteller Home: download failed", message)
            if not reportFailure(message) and view then announce(message) end
            return
        end
        local name = Model.filename(book.title)
        local destination = folder .. "/" .. name .. "." .. result.extension
        local index = 0
        while lfs.attributes(destination) do
            index = index + 1
            destination = folder .. "/" .. name .. " (" .. book.uuid:sub(1, 8) .. "-" .. index .. ")." .. result.extension
        end
        if not os.rename(partial, destination) then
            local message = _("Couldn’t save the downloaded book.")
            if not reportFailure(message) and view then announce(message) end
            return
        end
        os.remove(partial .. ".resume")
        os.remove(partial .. ".resume.tmp")
        state.downloads[book.uuid] = { path = destination, book = book, added_at = os.time() }
        writeJSON(state.dir .. "downloads.json", state.downloads)
        if result.extension == "epub" then
            local doc = DocSettings:open(destination)
            doc:saveSetting("storyteller_book_uuid", book.uuid)
            doc:saveSetting("storyteller_book_title", book.title)
            doc:saveSetting("storyteller_first_open", true)
            doc:flush()
        end
        if view then view:rebuild(false) end
        notifyBook(state, uuid)
        if accountState() == state then showSign("download", book.title) end
        startFullCovers(state)
    end)
    if started then
        state.download_errors[uuid] = nil
        started.expected_size = book.file_size
        redrawBadge()
        notifyBook(state, uuid)
    else
        local message = _("Couldn’t start the download.")
        if not reportFailure(message) then announce(message) end
    end
end

return Home
