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
Home.Search = Search -- the cover grid's Columns and Rows use its wait
local states, jobs = {}, {}
local active_view, catalog_account, catalog_connected
local catalog_context = 0
local function downloadKey(uuid)
    return "download:" .. uuid
end
-- The download queue: the tapped books in order, the running download first.
-- Downloads run one at a time; the others wait (entry.waiting) and start when
-- the one before them ends. An entry sits at state["download:<uuid>"] from the
-- tap on and becomes the running job, so a sheet that holds it keeps the same
-- handle. The queue is saved in the account's cache folder whenever it changes.
local download_queue = {}
local continueQueue, restoreQueue, saveUnsavedQueues, endOtherQueues, dropTry -- defined with the downloads below
local kept, settleKept, askIdentity, finishTakenOver -- the kept queues, below
local removeLeftovers -- defined with the partials nobody can go on from below
local refuseSignIn, acceptSignIn, replaceSignIn, noticeExpiredSignIn -- defined with the expired sign-in below
local removedBooks, removed_unreadable -- defined with Remove download below
local cache_root = DataStorage:getDataDir() .. "/cache/storyteller-home/"
local extensions = { "webp", "jpg", "png" }

-- Without Fern's own window (FernWindow.lua). Every caller reports a failure, so
-- the message stays until it is tapped.
local function announce(text)
    UIManager:show(InfoMessage:new{ text = text })
end

local function showSign(kind, detail)
    local sign = package.loaded.kobo_status_sign
    if sign and sign.show then pcall(sign.show, { kind = kind, detail = detail }) end
end

-- The sync sign turns while a Sync the reader asked for has no result yet: during its request and up to the
-- quiet retry after a network failure. turning: the account it works for.
local turning
local accountState -- defined below
local function syncWorks(state)
    return (state.catalog_job ~= nil or state.retry ~= nil and state.retry.waiting == true) and accountState() == state
end
local function turnSign(state)
    local sign = package.loaded.kobo_status_sign
    if not (sign and sign.turn) then return end
    turning = state
    pcall(sign.turn, function() return syncWorks(state) end)
end
-- quiet: Home leaves the screen, so nothing is painted for it.
local function endTurn(quiet)
    if not turning or not quiet and syncWorks(turning) then return end
    turning = nil
    pcall(package.loaded.kobo_status_sign.turn, nil, quiet)
end

-- The value; without one, whether the file was read all the same and is damaged.
local function readJSON(path)
    local file = io.open(path, "rb")
    if not file then return end
    local content = file:read("*a")
    file:close()
    local ok, value = pcall(json.decode, content)
    if ok and type(value) == "table" then return value end
    return nil, content ~= nil
end

-- The old file or the whole new one, never a part of it: a full disk or a power
-- cut leaves the old one. durable: on storage before this returns, so a power
-- cut cannot take it back.
local function writeWhole(path, content, durable)
    local file = io.open(path .. ".new", "wb")
    if not file then return end
    local wrote = file:write(content)
    if wrote and durable and FFIUtil.fsyncOpenedFile(file) == false then wrote = nil end
    local finished = file:close()
    if wrote and finished and os.rename(path .. ".new", path) then
        return not durable or FFIUtil.fsyncDirectory(path) ~= false
    end
    os.remove(path .. ".new")
end

local function writeJSON(path, value, durable)
    local ok, content = pcall(json.encode, value)
    if ok then return writeWhole(path, content, durable) end
end

-- What tells a file from another one at its path: its size and when it was
-- written. The Kobo's storage keeps that time in steps of 2 s.
local function fileMark(path)
    if lfs.attributes(path, "mode") ~= "file" then return end
    return { size = lfs.attributes(path, "size"), modified = lfs.attributes(path, "modification") }
end
local function hasMark(path, mark)
    local now = fileMark(path)
    return now and now.size == mark.size and type(mark.modified) == "number"
        and math.abs(now.modified - mark.modified) <= 2 or false
end

-- A download's worker leaves this just before it moves the finished file to its
-- place, and Home removes it once the book is recorded. In between, it is the
-- proof that the file there is the one Fern downloaded, for any sign-in.
local function finishedFile(uuid)
    return cache_root .. "finished-" .. uuid .. ".json"
end
local function finishedDownload(uuid)
    local done = readJSON(finishedFile(uuid))
    if done and type(done.path) == "string" and hasMark(done.path, done) then return done end
end

local function clearJob(job, discard_partial)
    os.remove(job.output)
    os.remove(job.output .. ".new")
    os.remove(job.output .. ".progress")
    os.remove(job.output .. ".progress.new")
    if job.is_download then
        os.remove(job.output .. ".identity-checked")
        os.remove(job.output .. ".identity-checked.new")
    end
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

-- Every Fern process inherits Fern's protected out-of-memory score, so when
-- memory ran out the kernel killed the system's display service instead of a
-- worker. A worker is always safe to kill (its job is then reported as failed),
-- so right after the fork it makes itself the kernel's first choice. A process
-- may always raise its own score.
local OOM_SCORE = "/proc/self/oom_score_adj"
local function becomeFirstToKill()
    local file = io.open(OOM_SCORE, "w")
    if file then
        local wrote = file:write("1000")
        if file:close() and wrote then return true end
    end
    -- Not raised. Only a worker that kept a protected score must not run.
    file = io.open(OOM_SCORE, "r")
    local score = file and tonumber(file:read("*l"))
    if file then file:close() end
    return score ~= nil and score >= 0
end

-- The Storage page (FernStorage.lua), while open, measures again when a download has started or ended.
local function transferChanged(job)
    local Storage = job.is_download and package.loaded.fern_storage
    if Storage and Storage.transferChanged then pcall(Storage.transferChanged) end
end

-- A download or a requested Sync takes over Wi-Fi even when a book
-- started it. Only Exit asks for the book's temporary connection to end.
local function releaseBookWifi(exiting)
    local quiet = NetworkMgr.quietWifi
    if quiet and quiet.releaseBookWifi then quiet.releaseBookWifi(exiting) end
end

-- job: a download's entry from the download queue, which becomes the running job.
local function startJob(state, kind, partial, task, progress, done, job)
    if state[kind] and state[kind] ~= job then return end
    local path = os.tmpname()
    if not path then return end
    job = job or {}
    job.output, job.partial, job.state, job.kind = path, partial, state, kind
    job.is_download, job.started = kind:sub(1, 9) == "download:", os.time()
    local parent_pid = ffi.C.getpid()
    local pid = FFIUtil.runInSubProcess(function()
        if ffi.os == "Linux" then
            if not becomeFirstToKill() then
                logger.warn("Storyteller Home:", jobLabel(kind), "worker kept a protected out-of-memory score")
                return
            end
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
    if job.is_download then releaseBookWifi() end
    transferChanged(job)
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
            -- A cover worker that done starts next uses the same staging
            -- file, so this job's files go first. A download's stay until its
            -- result is published.
            if not job.is_download then clearJob(job) end
            local ok = pcall(done, result)
            if job.is_download then clearJob(job) end
            transferChanged(job)
            if not ok then logger.warn("Storyteller Home: could not publish a background job") end
            if job.is_download then
                -- KOReader runs this timer callback unprotected: an error in the
                -- next launch, its sheet update or a failure notice must not end Fern.
                local continued, problem = pcall(continueQueue)
                if not continued then
                    logger.warn("Storyteller Home: could not continue the download queue:",
                        Transport.redact(problem, state.settings))
                end
            end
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
        if result and result.path or finishedDownload(job.book.uuid) then
            job.poll()
            return false
        end
    end
    job.state[job.kind], jobs[job] = nil, nil
    clearJob(job, discard_partial)
    transferChanged(job)
    return true
end

function Home.stopWorkers()
    releaseBookWifi(true)
    -- Fern is closing. The saved download queue stays for the next start, with
    -- the interrupted book first; nothing more starts in this process. Protected
    -- behavior (Exit): only a queue whose last save failed is written here, one
    -- small file, so a book taken out of it does not come back. And a reader who
    -- signed out in a book and never came back to Home: that queue ends here, or
    -- its partials would stay on the Kobo unseen (one of a refused sign-in is kept).
    if download_queue[1] then pcall(endOtherQueues) end
    pcall(saveUnsavedQueues)
    pcall(finishTakenOver)
    -- The queue is emptied below: a later event must not save that.
    for _, state in pairs(states) do state.queue_unsaved = nil end
    dropTry()
    for index = #download_queue, 1, -1 do
        local entry = download_queue[index]
        if entry.waiting and entry.state[entry.kind] == entry then entry.state[entry.kind] = nil end
        download_queue[index] = nil
    end
    for job in pairs(jobs) do stopJob(job, false) end
    endTurn(true)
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

-- Transport.identity already includes the server. Publish the association
-- once for all reading positions and links, even in books that are closed.
local function rememberAccount(key, identity)
    if type(identity) ~= "string" or identity == "" then return end
    local known = G_reader_settings:readSetting("storyteller_verified_accounts") or {}
    if known[key] then return end
    known[key] = identity
    G_reader_settings:saveSetting("storyteller_verified_accounts", known)
    if G_reader_settings.flush then pcall(G_reader_settings.flush, G_reader_settings) end
end

function accountState()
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
            identity = (G_reader_settings:readSetting("storyteller_verified_accounts") or {})[key],
            books = saved.books or {},
            downloads = readJSON(dir .. "downloads.json") or {},
        }
        restoreQueue(states[key])
    elseif states[key].kept_queue then
        restoreQueue(states[key]) -- the address was changed and changed back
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
        folder_books = not self.folder_reading and self.folder_books or nil,
    }
end

function Home:dispose()
    if self.search_refresh then self.search_refresh.cancel(self.chooser) end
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
    self:forgetFolders()
    if self.state and self.state.view == self then self.state.view = nil end
    if active_view == self then active_view = nil end
end

function Home:useCurrentAccount()
    -- Signed out or another account: the earlier sign-in's download queue leaves.
    -- Also when this Home never saw that sign-in (signed out in a book).
    local state = endOtherQueues()
    for job in pairs(jobs) do -- and Sync saves no more places with it
        if job.kind == "positions_job" and job.state ~= state then stopJob(job, false) end
    end
    if state == self.state then return state end
    if self.state then self.state.save_after_identity = nil end
    continueQueue()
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
    if not view or not view.visible() then return end
    if view.catalog_changed then view.catalog_changed() end
    if view.sync_popup then view.sync_popup:refreshSoon() end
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

local requestFullCovers, wantLinkedCover -- defined with the full-size covers below

-- The download queue goes on by itself at these moments: Fern opened, Wi-Fi
-- connected, the Kobo woke. Only on connected Wi-Fi. The one timer is the
-- spaced try after a lost connection (see "Trying again" below).
local queue_tick_pending
local function continueQueueAfterEvent()
    queue_tick_pending = false
    if NetworkMgr:isConnected() then return continueQueue(true) end
    -- Nothing can start. The queue of a sign-in that is gone still leaves, and one
    -- that could not be saved is saved.
    local current = endOtherQueues()
    saveUnsavedQueues()
    settleKept(current)
    removeLeftovers(current)
end

local function watchNetworkEvent(name, invalidate, refresh)
    local original = NetworkListener[name]
    NetworkListener[name] = function(self, ...)
        if invalidate then
            if name ~= "onNetworkConnecting" then releaseBookWifi() end
            catalog_context = catalog_context + 1
            catalog_connected = false
            -- Wi-Fi is going away or the Kobo sleeps: a download that waits to
            -- be tried again waits for the next connection event instead. This
            -- only cancels Home's own timer; Wi-Fi and sleep are not touched.
            dropTry()
        end
        if active_view and not radio_update_pending then
            radio_update_pending = true
            UIManager:nextTick(updateCatalogConnection)
        end
        if name == "onNetworkConnected" then requestFullCovers() end
        -- Wi-Fi connected or the Kobo woke: the download queue goes on, on Home or not.
        if refresh and not queue_tick_pending then
            queue_tick_pending = true
            UIManager:nextTick(continueQueueAfterEvent)
        end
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
        local field = Search.new(self, width, height, Search.HOME_DELAY)
        self.search = field
        local show_keyboard = self.show_search_keyboard ~= false
        self.show_search_keyboard = nil
        UIManager:nextTick(function()
            if self.search ~= field or not self.visible() then return end
            if show_keyboard then Search.showKeyboard(field) end
            self:readFolders()
        end)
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
    if not self.search_open then
        if self.search_refresh then self.search_refresh.cancel(self.chooser) end
        self.search, self.query = nil, ""
        self:forgetFolders()
    end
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
    if not self.search then return end
    local covers = self.search.covers_changed
    if query == self.query and not self.folders_moved and not covers then return end
    local reset = query ~= self.query
    self.query, self.folders_moved = query, nil
    -- The grid patch reads this to repaint search results without a flash.
    self.search_update = true
    self:rebuild(reset)
    self.search_update = nil
    if covers then
        self.search.covers_changed = nil
        if self.book_popup then self.book_popup:refreshSoon() end
    end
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
        info and info.title, info and info.authors, info and info.series, info and info.series_index, info ~= nil
end

-- ── Search in the folders below Home ───────────────────────────────────
-- folder_books: an entry for each book there, with what Search knows of it in
-- item.search. Made when Search opens and thrown away when it closes, so nobody
-- pays for it who doesn't search. Whatever makes Home list its folder again (a
-- book moved, renamed or deleted) has it read anew; the earlier one serves
-- meanwhile. Fern's own rebuilds (a cover, a finished download) don't.
-- When Cover browser last started to read books it had no record of, or nil while it reads.
local function lastExtraction(bookinfo)
    if not bookinfo or not bookinfo.isExtractingInBackground then return 0 end
    if not bookinfo:isExtractingInBackground() then return bookinfo.subprocesses_last_added_time or 0 end
end

-- known: Cover browser has its record of the book, with or without a title in it.
-- asked: what lastExtraction said then.
local function searchInfo(item, bookinfo)
    local asked = lastExtraction(bookinfo)
    local uuid, title, author, series, series_index, known = readIdentity(item, bookinfo)
    return { uuid = uuid, title = title, author = author, series = series, series_index = tonumber(series_index),
        text = Model.searchText(item.text, title, author, series), known = known, asked = asked }
end

function Home:forgetFolders()
    if self.folder_reading then self.folder_reading.stop() end
    self.folder_reading, self.folder_books, self.folder_links = nil, nil, nil
    self.folder_found, self.folders_moved = nil, nil
end

function Home:readFolders()
    if self.folder_reading then self.folder_reading.stop() end
    self.folder_reading = nil
    if self.chooser.show_flat_view then -- Home lists the folders' books itself
        self.folder_books = nil
        return
    end
    local books = {}
    self.folder_books = self.folder_books or books
    self.folder_reading = Search.readFolders(self.chooser, books, function(item)
        item.search = searchInfo(item, self.listed and self.listed.bookinfo)
    end, function(complete)
        self.folder_reading = nil
        if complete then self.folder_books = books end
        if self.query == "" or not self:folderResultsMoved() then return end
        self.folders_moved = true
        -- Text that waits for the pause in typing brings these results along.
        if not (self.search.pending or self.search.closing) then self:setQuery(self.query) end
    end)
end

-- Downloaded elsewhere, also when that file is gone, removed, or in the queue.
local function takenElsewhere(state, uuid, path)
    local download = state.downloads[uuid]
    return type(download) == "table" and download.path ~= path or state[downloadKey(uuid)]
        or removedBooks()[uuid] or removed_unreadable
end

-- Tells which folder book is which Storyteller book. matched: the copies in the
-- Home folder, which keep their Storyteller books.
function Home:linkFolderBooks(matched)
    local state, items = self.state, self.folder_books
    local books = state and state.books or {}
    local bookinfo = self.listed and self.listed.bookinfo
    -- Which copy is which Storyteller book changes with the lists, not with the text.
    local known = self.folder_links
    local compared = known and self.search_update and known.items == items and known.count == #items
        and known.books == books
    local extraction = lastExtraction(bookinfo)
    for _, item in ipairs(items) do
        local info = item.search
        -- Its cover was on the page (idx), so Cover browser may have read the book since.
        if item.idx and not info.known and (not info.asked or info.asked ~= extraction) then
            item.search = searchInfo(item, bookinfo)
            if item.search.known then compared = false end
        end
    end
    if compared then return end
    self.folder_links = { items = items, count = #items, books = books }
    -- Only a linked copy, or one with an edition's size, can be one.
    local sizes, copies = {}, {}
    for _, book in ipairs(books) do
        sizes[book.file_size or 0], sizes[book.readaloud_size or 0], sizes[book.ebook_size or 0] = true, true, true
    end
    for _, item in ipairs(items) do
        item.storyteller_uuid = nil
        if item.search.uuid or sizes[item.attr.size] then copies[#copies + 1] = item end
    end
    if copies[1] then
        Model.matchLocal(copies, books, function(item)
            return item.search.uuid, item.search.title, item.search.author
        end, function(uuid, path) return matched[uuid] or takenElsewhere(state, uuid, path) end)
    end
end

-- The folder books the text finds.
function Home:folderResults(matched, by_uuid)
    local results, items = {}, self.query ~= "" and self.folder_books
    if not items then return results end
    self:linkFolderBooks(matched)
    local finds = Model.finder(self.query)
    for _, item in ipairs(items) do
        local info, book = item.search, by_uuid[item.storyteller_uuid]
        if book and info.book ~= book then
            info.book, info.book_text = book, Model.searchText(book.title, book.author, book.series)
        end
        if finds(info.text, book and info.book_text) and lfs.attributes(item.path, "mode") == "file" then
            results[#results + 1] = item
        end
    end
    return results
end

local function isFile(path)
    return type(path) == "string" and lfs.attributes(path, "mode") == "file"
end

-- What the orders of Home compare.
local function sortFields(item, info, book)
    return {
        title = info.title or (book and book.title) or item.text,
        author = info.author or (book and book.author),
        series = info.series or (book and book.series),
        series_index = info.series_index or (book and book.series_index),
        added_at = item.attr.change or item.attr.modification or 0,
        last_read = item.attr.access or 0,
    }
end

-- Of several copies of one Storyteller book, the one read last. By its id.
local function lastReadCopies(items)
    local copies = {}
    for _, item in ipairs(items) do
        local uuid = item.storyteller_uuid
        local other = uuid and copies[uuid]
        if uuid and (not other or (item.attr.access or 0) > (other.attr.access or 0)) then copies[uuid] = item end
    end
    return copies
end

-- Adds them to Home's own results, whose first `count` are the books in the Home
-- folder: both are in the grid's order, and so is the whole. A Storyteller book
-- shows once: not again as a copy in a folder, and of several such copies only
-- the one read last. shown: what is there, by Storyteller id, and downloads by path.
function Home:addFolderResults(results, count, found, shown, matched, by_uuid)
    local copies, selection = lastReadCopies(found), self.chooser.ui and self.chooser.ui.selected_files
    local chooser, all, next_result = self.chooser, {}, 1
    local before = chooser:getSortingFunction(chooser:getCollate(), G_reader_settings:isTrue("reverse_collate"))
    for _, item in ipairs(found) do
        local uuid, info = item.storyteller_uuid, item.search
        if not shown[item.path] and not (uuid and (shown[uuid] or copies[uuid] ~= item)) then
            while next_result <= count and not before(item, results[next_result]) do
                all[#all + 1], next_result = results[next_result], next_result + 1
            end
            item.dim = selection and selection[item.path]
            item.storyteller_cover_book = by_uuid[info.uuid]
            item.storyteller_sort = sortFields(item, info, by_uuid[uuid])
            all[#all + 1] = item
        end
        if uuid and copies[uuid] == item and not shown[uuid] and not matched[uuid] then matched[uuid] = item.path end
    end
    for index = next_result, #results do all[#all + 1] = results[index] end
    return all
end

-- Whether the folders now have other results than Home shows.
function Home:folderResultsMoved()
    local shown, count = self.folder_found or {}, 0
    for _, item in ipairs(self:folderResults(self.listed.matched, self.listed.by_uuid)) do
        local before, now = shown[item.path], item.search
        if not before or before.text ~= now.text or before.uuid ~= now.uuid then return true end
        count = count + 1
    end
    for _ in pairs(shown) do count = count - 1 end
    return count ~= 0
end

-- The Kobo's own times for the Last read order, only once the server's times count
-- too. The Kobo's storage keeps the day of a file's access time but not the hour, so
-- after a restart a book read here today would fall behind one read elsewhere this
-- morning; Recently opened has the exact time. A removed download has it in its note.
local function openedTimes(books)
    local times, compared = {}, false
    for _, book in ipairs(books) do
        if book.read_at then
            compared = true
            local note = book.reading and removedBooks()[book.uuid]
            times[book.uuid] = note and tonumber(note.opened) or nil
        end
    end
    if not compared then return times end
    local ok, ReadHistory = pcall(require, "readhistory")
    for _, item in ipairs(ok and type(ReadHistory) == "table" and ReadHistory.hist or {}) do
        if item.file then times[item.file] = tonumber(item.time) end
    end
    return times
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
    if self.search and not self.rebuilding then self:readFolders() end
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
    local matched = Model.matchLocal(items, books, readItem, function(uuid, path)
        return takenElsewhere(state, uuid, path)
    end)
    self.local_books = matched
    local by_uuid = {}
    for _, book in ipairs(books) do by_uuid[book.uuid] = book end
    -- What this list was made from, whatever Search or Cloud leave out of it:
    -- More in this series picks from it at a tap, with nothing left to read.
    -- Copied, because the loop below adds the downloads in other folders to matched.
    local listed = {}
    for uuid, path in pairs(matched) do listed[uuid] = path end
    self.listed = { items = items, identity = identity, by_uuid = by_uuid, matched = listed, bookinfo = bookinfo }
    local folder_results, in_folder, shown = self:folderResults(matched, by_uuid), {}, {}
    for _, item in ipairs(folder_results) do in_folder[item.path] = item.search end
    self.folder_found, self.folders_moved = in_folder, nil
    for _, item in ipairs(items) do
        local book = by_uuid[item.storyteller_uuid]
        local info = identity[item] or {}
        -- The cover goes by the copy's own link, as on every other screen, also when
        -- the catalog lost that book and matchLocal found it under another id.
        local id = info.uuid or item.storyteller_uuid
        local cover_book, download = by_uuid[id], state and state.downloads[id]
        if type(download) == "table" and download.path == item.path then
            item.storyteller_cover_book = cover_book or download.book
        elseif info.uuid then
            item.storyteller_cover_book = cover_book
            -- On the Kobo with no download record: ask for its full-size copy.
            if cover_book and item.is_file then wantLinkedCover(state, cover_book, item.path) end
        else
            item.storyteller_cover_book = nil
        end
        if item.is_file and Model.matchText(self.query, item.text, info.title, info.author, info.series,
                book and book.title, book and book.author, book and book.series) then
            item.storyteller_sort = sortFields(item, info, book)
            local_items[#local_items + 1] = item
            if item.storyteller_uuid then shown[item.storyteller_uuid] = true end
        elseif not item.is_file and self.query == "" then
            other[#other + 1] = item
        end
    end
    local home_count = #local_items
    if state then
        for uuid, download in pairs(state.downloads) do
            if not matched[uuid] and type(download) == "table" and type(download.path) == "string"
                    and lfs.attributes(download.path, "mode") == "file" then
                local book = by_uuid[uuid] or download.book
                if book and (in_folder[download.path]
                        or Model.matchText(self.query, book.title, book.author, book.series)) then
                    shown[uuid], shown[download.path] = true, true
                    local entry = virtualEntry(state, book, download.path, download.added_at)
                    entry.dim = selection and selection[entry.path]
                    local_items[#local_items + 1] = entry
                end
                matched[uuid] = download.path
            end
        end
    end
    if folder_results[1] then
        -- While a book downloads or waits, its server tile stands for it: that has
        -- the progress and Cancel download. The download ends in the Home folder.
        for _, item in ipairs(show_remote and folder_results or {}) do
            local book = by_uuid[item.storyteller_uuid]
            if book and state[downloadKey(book.uuid)] and not matched[book.uuid]
                    and Model.matchText(self.query, book.title, book.author, book.series) then
                shown[book.uuid] = true
            end
        end
        local_items = self:addFolderResults(local_items, home_count, folder_results, shown, matched, by_uuid)
    end
    if state then
        if show_remote then
            for _, book in ipairs(books) do
                if not matched[book.uuid] and Model.matchText(self.query, book.title, book.author, book.series) then
                    remote_items[#remote_items + 1] = virtualEntry(state, book)
                end
            end
        end
    end
    local mode = self:sortMode()
    self.last_read = nil
    if mode == "last_read" then
        -- last_read is the access time KOReader's own last-read sort uses.
        local lists = { here = local_items, server = remote_items, by_uuid = by_uuid }
        local_items = Model.byLastRead(lists.here, lists.server, by_uuid, openedTimes(books))
        lists.shown = {}
        for index, item in ipairs(local_items) do lists.shown[index] = item end
        self.last_read = lists
    else
        Model.sort(local_items, mode)
        Model.sort(remote_items, mode)
        for _, item in ipairs(remote_items) do local_items[#local_items + 1] = item end
    end
    for _, item in ipairs(other) do local_items[#local_items + 1] = item end
    return local_items
end

-- Whether the times the catalog's books have now put Home in another order than the
-- one it shows. Without this, each new Reading position would repaint Home for nothing.
function Home:lastReadMoved()
    local lists = self.last_read
    if not lists then return false end
    local now = Model.byLastRead(lists.here, lists.server, lists.by_uuid, openedTimes(self.state.books))
    for index, item in ipairs(now) do
        if item ~= lists.shown[index] then return true end
    end
    return false
end

-- More in this series: the other books of one book's series, in series order,
-- as entries for a cover grid. They come from the Home list, Home's downloads in
-- other folders, the open Home folder view (its books, when given), the folder
-- books while Search is open and the catalog, also with Cloud off. Every entry is new, so Home's own
-- list, its order and its page stay as they are. A book that Storyteller has in
-- several series counts for its first one only.
-- uuid: the book's Storyteller id, if known. path: its file, if it is here.
-- An availability check uses known volumes and only looks up folder metadata
-- if it still needs to find one. Linked copies are resolved when the row is tapped.
function Home:seriesBooks(uuid, path, name, folder_items, availability_only)
    local listed, state = self.listed, self.state
    if not listed then return end
    local folder_books = self.folder_books or {}
    if not availability_only and folder_books[1] then self:linkFolderBooks(listed.matched) end
    local own
    for _, items in ipairs(path and { listed.items, folder_books } or {}) do
        for _, item in ipairs(items) do
            if item.path == path then own = item; break end
        end
    end
    local own_info = own and (listed.identity[own] or own.search) or {}
    uuid = uuid or own and own.storyteller_uuid
    -- Held in the Home folder view: its sidecar or its download record names it.
    if path and not uuid then
        uuid = readIdentity({ path = path })
        for id, download in pairs(not uuid and state and state.downloads or {}) do
            if type(download) == "table" and download.path == path then uuid = id end
        end
    end
    local own_book = listed.by_uuid[uuid]
    local title = own_info.series or own_book and own_book.first_series or name or own_book and own_book.series
    local keys = {}
    for _, candidate in pairs({ title or false, own_book and Model.firstSeries(own_book) or false }) do
        local key = candidate and Model.seriesKey(candidate)
        if key and key ~= "" then keys[key] = true end
    end
    if not next(keys) then return end
    local own_uuid = own_book and own_book.uuid or uuid

    local found, here, paths = {}, {}, {}
    local function add(entry, fields)
        found[#found + 1] = { path = entry.path, entry = entry, storyteller_sort = fields }
    end
    -- Whether the file's own metadata or its catalog book names the series, and its place there.
    local function place(info, book)
        if info.series and keys[Model.seriesKey(info.series)] then
            return true, tonumber(info.series_index) or book and book.series_index
        end
        local series = book and Model.firstSeries(book)
        if series and keys[Model.seriesKey(series)] then return true, book.series_index end
    end
    local function addFile(item, info, book)
        if paths[item.path] or item.path == path then return end
        local member, index = place(info, book)
        if not member or lfs.attributes(item.path, "mode") ~= "file" then return end
        paths[item.path] = true
        add({
            text = info.title or book and book.title or item.text, path = item.path, is_file = true,
            storyteller_uuid = item.storyteller_uuid, storyteller_cover_book = item.storyteller_cover_book,
            storyteller_sort = item.storyteller_sort,
        }, { title = info.title or book and book.title or item.text, series_index = index })
        return true
    end
    for _, item in ipairs(listed.items) do
        if item.is_file then
            addFile(item, listed.identity[item] or {}, listed.by_uuid[item.storyteller_uuid])
        end
    end
    -- A Storyteller book is listed once, as in Search: a copy on Home comes first, then
    -- a download, then the copy read last.
    local copies = {}
    for _, item in ipairs(folder_books) do
        if place(item.search, listed.by_uuid[item.storyteller_uuid]) and isFile(item.path) then
            copies[#copies + 1] = item
        end
    end
    local last_read = lastReadCopies(copies)
    for _, item in ipairs(copies) do
        local info, id = item.search, item.storyteller_uuid
        local download = id and state and state.downloads[id]
        if id and (id == own_uuid or last_read[id] ~= item or isFile(listed.matched[id])
                or type(download) == "table" and download.path ~= item.path and isFile(download.path)) then
            paths[item.path] = true
        elseif addFile({
            -- No id: Home's lists don't know this copy, and its sheet goes by the file.
            text = item.text, path = item.path,
            storyteller_cover_book = listed.by_uuid[info.uuid],
            storyteller_sort = sortFields(item, info, listed.by_uuid[id]),
        }, info, listed.by_uuid[id]) and id then
            here[id] = true
        end
    end
    local function addFolderBooks()
        for _, item in ipairs(folder_items or {}) do
            if item.is_file and listed.bookinfo and item.path ~= path and not paths[item.path] then
                local ok, info = pcall(listed.bookinfo.getBookInfo, listed.bookinfo, item.path, false)
                if ok and info and addFile(item, info) then
                    if availability_only then return true end
                    local read, linked = pcall(readIdentity, item)
                    if read and linked then here[linked] = true end
                end
            end
        end
    end
    if not availability_only then addFolderBooks() end
    if state then
        for id, matched in pairs(listed.matched) do
            if lfs.attributes(matched, "mode") == "file" then here[id] = true end
        end
        if own_uuid then here[own_uuid] = true end
        for id, download in pairs(state.downloads) do
            local book = type(download) == "table" and (listed.by_uuid[id] or download.book)
            if not here[id] and type(book) == "table" and type(download.path) == "string"
                    and lfs.attributes(download.path, "mode") == "file" then
                here[id] = true
                local member, index = place({}, book)
                if member and download.path ~= path and not paths[download.path] then
                    add(virtualEntry(state, book, download.path, download.added_at),
                        { title = book.title, series_index = index })
                end
            end
        end
        if not availability_only and folder_items and folder_items[1] then
            local missing = {}
            for _, book in ipairs(state.books) do
                if not here[book.uuid] and place({}, book) then missing[book.uuid] = book end
            end
            if next(missing) then
                -- A linked file can stand for a volume even without local series metadata.
                local linked_files = {}
                for _, item in ipairs(folder_items) do
                    if item.is_file and item.path ~= path and not paths[item.path] then
                        -- A settings file can disappear while DocSettings is opening it.
                        local ok, id = pcall(readIdentity, item)
                        local attr = ok and missing[id] and lfs.attributes(item.path)
                        if attr and attr.mode == "file" then
                            linked_files[#linked_files + 1] = { path = item.path, text = item.text,
                                attr = item.attr or attr, storyteller_uuid = id,
                                storyteller_cover_book = item.storyteller_cover_book or missing[id] }
                        end
                    end
                end
                for id, item in pairs(lastReadCopies(linked_files)) do
                    local ok, info
                    if listed.bookinfo then
                        ok, info = pcall(listed.bookinfo.getBookInfo, listed.bookinfo, item.path, false)
                    end
                    -- Open and hold this entry by its local path, as with other folder copies.
                    item.storyteller_uuid = nil
                    if addFile(item, ok and info or {}, missing[id]) then here[id] = true end
                end
            end
        end
        for _, book in ipairs(state.books) do
            local member, index = place({}, book)
            if member and not here[book.uuid] then
                add(virtualEntry(state, book), { title = book.title, series_index = index })
            end
        end
    end
    if availability_only then return found[1] ~= nil or addFolderBooks() end
    if #found == 0 then return end
    Model.sort(found, "series")
    local entries = {}
    for index, item in ipairs(found) do entries[index] = item.entry end
    return entries, title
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
            if self.search and (self.search.pending or self.search.closing) then
                self.search.covers_changed = true
                return
            end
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
-- file is here) and the books linked by their sidecar, which have a marker:
-- covers/full/<cover_hash>.want holding the book's path. Home leaves it when
-- it lists the book (wantLinkedCover), and FernStorytellerCover when a screen
-- outside Home draws it. Copies are fetched in the background after the small
-- covers, when a download finishes, when Wi-Fi connects, when a book opens and
-- when a new marker appears, only on Wi-Fi already connected. The refresh
-- removes copies and markers no book still uses.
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
    -- A changed cover that is not here yet: the copy of the one before it stays.
    if stale then
        for _, book in ipairs(state.books) do
            if type(book) == "table" and type(book.cached_cover) == "string" and not coverFile(state, book.cover_hash) then
                wanted[book.cached_cover:match("^%x*")] = true
            end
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

-- A cover the server answered for with something unusable (too large, not an
-- image, an HTTP error) is refused. A server that was restarting answers again
-- later, so a refusal is not kept for the session: the cover may be asked again
-- REFUSED_WAIT seconds later, or at once when the reader taps Sync. Until then
-- it is left out, and afterwards it goes last in its batch, the cover refused
-- longest ago first. So covers the server keeps refusing never hold up the
-- others, however often the reader taps Sync. Three failures in a row end a
-- batch, small or full-size.
local REFUSED_WAIT = 3600
-- cover_hash → { at = when, turn = its place in the order of refusals,
-- ask = Sync was tapped since }. kind: "covers_refused" (small) or
-- "full_covers_refused".
local refusals = 0
local function refusedMemo(state, kind)
    state[kind] = state[kind] or {}
    return state[kind]
end

local function noteRefused(state, kind, result)
    local memo = refusedMemo(state, kind)
    for _, hash in ipairs(type(result) == "table" and type(result.refused) == "table" and result.refused or {}) do
        if validCoverHash(hash) then
            refusals = refusals + 1
            memo[hash] = { at = os.time(), turn = refusals }
        end
    end
end

local function askRefusedAgain(state)
    for _, kind in ipairs({ "covers_refused", "full_covers_refused" }) do
        for _, refusal in pairs(refusedMemo(state, kind)) do refusal.ask = true end
    end
end

local function refusedLately(refusal)
    local age = os.time() - refusal.at
    return not refusal.ask and age >= 0 and age < REFUSED_WAIT
end

-- The covers still to fetch, in order: the ones never refused, then the
-- refused ones that may be asked again.
local function coverQueue(memo, candidates)
    local queue, again = {}, {}
    for _, book in ipairs(candidates) do
        local refusal = memo[book.cover_hash]
        if not refusal then
            queue[#queue + 1] = book
        elseif not refusedLately(refusal) then
            again[#again + 1] = book
        end
    end
    table.sort(again, function(a, b) return memo[a.cover_hash].turn < memo[b.cover_hash].turn end)
    for _, book in ipairs(again) do queue[#queue + 1] = book end
    return queue
end

-- One cover worker at a time, small or full-size, for any account: each is one
-- more copy of Fern in memory. A start that finds one running leaves
-- covers_waiting or full_covers_waiting on its account, and the end of that
-- worker starts it. Without Wi-Fi by then, the mark stays for the next start.
local function coverWorker()
    for job in pairs(jobs) do
        if job.kind == "covers_job" or job.kind == "full_covers_job" then return job end
    end
end

local startCovers, startFullCovers

-- A cover worker ended. Only the signed-in account's waiting covers start:
-- an account that signed out keeps its marks for its next sign-in, and
-- nothing is asked with its login.
local function continueCovers()
    local current = accountState()
    if current and (current.covers_waiting or current.full_covers_waiting) then startFullCovers(current) end
end

-- Account also calls this outside Home, where no controller can stop the batch.
package.loaded.storyteller_home_stop_old_covers = function()
    local job = coverWorker()
    if not job or job.state == accountState() then return end
    job.state[job.kind == "covers_job" and "covers_waiting" or "full_covers_waiting"] = true
    stopJob(job, false)
    continueCovers()
end

function startFullCovers(state)
    if coverWorker() then
        state.full_covers_waiting = true
        return
    end
    if not NetworkMgr:isConnected() then return end
    -- The small covers go first, and start this again when they end.
    if state.covers_waiting then return startCovers(state) end
    state.full_covers_waiting = nil
    local missing = {}
    for hash in pairs(wantedFullCovers(state)) do
        if not fullCoverFile(state, hash) then missing[#missing + 1] = { cover_hash = hash } end
    end
    table.sort(missing, function(a, b) return a.cover_hash < b.cover_hash end)
    local queue = coverQueue(refusedMemo(state, "full_covers_refused"), missing)
    if #queue == 0 then return end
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
        noteRefused(state, "full_covers_refused", result)
        continueCovers()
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

-- A cover that changed on the server has arrived: the small cover before it goes, with
-- the thumbnails FernStorytellerCover made of it, unless another book has that cover.
-- The book's download record takes the new cover, for the day the catalog no longer lists
-- the book. A refresh that changed no cover only runs through the list. True when any went.
local function dropOldCovers(state)
    local changed
    for _, book in ipairs(state.books) do
        if type(book) == "table" and type(book.cached_cover) == "string" and coverFile(state, book.cover_hash) then
            changed = changed or {}
            changed[book] = book.cached_cover:match("^(%x+)%.[a-z]+$") or ""
        end
    end
    if not changed then return end
    local used, records, listed = {}, false, {}
    for _, book in ipairs(state.books) do
        if type(book) == "table" then
            if book.uuid then listed[book.uuid] = book end
            if book.cover_hash then used[book.cover_hash] = true end
            if book.cached_cover and not changed[book] then used[book.cached_cover:match("^%x*")] = true end
        end
    end
    for uuid, download in pairs(state.downloads) do
        local record = type(download) == "table" and download.book
        if type(record) == "table" then
            if changed[listed[uuid]] then
                download.book, records = {}, true
                for key, value in pairs(record) do download.book[key] = value end
                download.book.cover_hash, download.book.cached_cover = listed[uuid].cover_hash, nil
            elseif not listed[uuid] and record.cover_hash then
                used[record.cover_hash] = true
            end
        end
    end
    if records then writeJSON(state.dir .. "downloads.json", state.downloads, true) end
    local gone = {}
    for book, hash in pairs(changed) do
        if #hash == 64 and not used[hash] then
            gone[hash] = true
            local name = coverFile(state, hash)
            if name then os.remove(state.dir .. "covers/" .. name) end
        end
        book.cached_cover = nil
    end
    local thumbs = state.dir .. "covers/thumbs/"
    local ok, iterate, handle = pcall(lfs.dir, thumbs)
    local names = {}
    if ok and type(iterate) == "function" then
        for name in iterate, handle do names[#names + 1] = name end
    end
    for _, name in ipairs(names) do
        if gone[name:match("^(%x+)%-%d+x%d+%.png$") or ""] then os.remove(thumbs .. name) end
    end
    writeJSON(state.dir .. "catalog.json", { books = state.books })
    return true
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
-- FernSleepCovers prepares nothing while a download or the catalog is at work.
package.loaded.storyteller_home_working = function() return next(jobs) ~= nil end

-- A book linked by its sidecar has no download record (copied over USB and
-- linked, or downloaded under an earlier sign-in): only a marker makes its
-- full-size copy wanted. Home leaves the marker as soon as it lists the book,
-- so the copy is asked for before a large screen draws it. Listing costs one
-- file check per linked book; the markers are written one tick later, once
-- each, and the fetch is asked for when one was written.
local pending_markers, markers_tick = {}, nil
local function writeMarkers()
    markers_tick = nil
    local markers, wrote = pending_markers, false
    pending_markers = {}
    for marker, book_path in pairs(markers) do
        if lfs.attributes(marker, "mode") ~= "file" then
            util.makePath(marker:match("^(.*)/"))
            local file = io.open(marker .. ".new", "wb")
            if file then
                local written = file:write(book_path)
                local closed = file:close()
                if written and closed and os.rename(marker .. ".new", marker) then
                    wrote = true
                else
                    os.remove(marker .. ".new")
                end
            end
        end
    end
    if wrote then requestFullCovers() end
end

function wantLinkedCover(state, book, book_path)
    local hash = validCoverHash(book.cover_hash)
    if not hash or type(book_path) ~= "string" then return end
    local marker = state.dir .. "covers/full/" .. hash .. ".want"
    if pending_markers[marker] or lfs.attributes(marker, "mode") == "file" then return end
    pending_markers[marker] = book_path
    if not markers_tick then
        markers_tick = true
        UIManager:nextTick(writeMarkers)
    end
end

-- requested: the reader tapped Sync. A small batch already running left out the
-- covers refused before it, so the next one follows it; without Sync that batch
-- is enough, unless the catalog changed.
function startCovers(state, requested)
    local running = coverWorker()
    if running then
        if requested or running ~= state.covers_job then state.covers_waiting = true end
        return
    end
    if not NetworkMgr:isConnected() then return end
    state.covers_waiting = nil
    local missing, seen = {}, {}
    local function add(book)
        local hash = book.cover_hash
        if not hash or seen[hash] then return end
        seen[hash] = true
        if not coverFile(state, hash) then missing[#missing + 1] = book end
    end
    local view = currentView(state)
    if view then for book in pairs(view.cover_on_screen) do add(book) end end
    for _, book in ipairs(state.books) do add(book) end
    local queue = coverQueue(refusedMemo(state, "covers_refused"), missing)
    if #queue == 0 then return startFullCovers(state) end
    local partial = state.dir .. "covers/.download"
    local batch = state.books
    local function repaint()
        local active = currentView(state)
        if active then active:updateVisibleCovers() end
    end
    startJob(state, "covers_job", partial, function()
        local failed_in_a_row, refused = 0, {}
        for _, book in ipairs(queue) do
            local ok, details, failure = Transport.cover(state.settings, book, nil, partial)
            if ok and os.rename(partial, state.dir .. "covers/" .. book.cover_hash .. "." .. details.extension) then
                failed_in_a_row = 0
            else
                if not ok and failure == "error" then refused[#refused + 1] = book.cover_hash end
                if details ~= "Storyteller returned an unsupported cover." then
                    failed_in_a_row = failed_in_a_row + 1
                end
                if failed_in_a_row >= 3 then break end
            end
        end
        return { refused = refused }
    end, repaint, function(result)
        noteRefused(state, "covers_refused", result)
        repaint()
        if dropOldCovers(state) then pruneFullCovers(state) end
        if state.books ~= batch then state.covers_waiting = true end
        state.full_covers_waiting = true
        continueCovers()
    end)
end

-- A first network failure leaves one pending retry on the account. It runs
-- RETRY_DELAY s later if Wi-Fi is connected and Home is on screen; otherwise the
-- next refresh is the retry (Wi-Fi connecting or a wake with Home on screen, the
-- window of Sync). The first request to start uses it up, so a failure there is the
-- second and shows the badge. Success, another account and leaving Home for a
-- book end it. Nothing here turns Wi-Fi on or waits on a DNS check. The timer
-- runs as an automatic refresh, so a Wi-Fi or wake refresh under 3 s after it
-- is merged into it.
local RETRY_DELAY = 5

local function scheduleRetry(state, on_request, requested)
    local retry = { on_request = on_request, requested = requested, waiting = true }
    state.retry = retry
    logger.warn("Storyteller Home: catalog refresh failed on the network; retrying once")
    UIManager:scheduleIn(RETRY_DELAY, function()
        local view = active_view
        retry.waiting = nil
        if state.retry ~= retry or state.catalog_job or not view or accountState() ~= state
                or not NetworkMgr:isConnected() or not onScreen(view) then
            return endTurn()
        end
        view:refresh(false)
    end)
end

-- Leaving Home for a book: stop a catalog request still running (a stopped job
-- publishes nothing) and drop the pending retries. Covers and downloads go on.
-- Reading positions still being saved stop too: the open book checks its own.
function Home.stopCatalog()
    for job in pairs(jobs) do
        if job.kind == "catalog_job" or job.kind == "positions_job" then stopJob(job, false) end
    end
    for _, state in pairs(states) do
        state.retry = nil
        state.save_after_identity = nil
    end
    endTurn(true)
    -- A book opens: fetch any full-size copy it still lacks while Wi-Fi is up.
    requestFullCovers()
end

-- The reader tapped Sync: places that closing books could not save go to
-- Storyteller now. Storyteller Sync knows which ones, whether the reader's
-- choices save them, and how (StorytellerBookSync.lua); without it nothing is
-- sent. In the background, and only what was not sent stays waiting.
local function savePositions(state, open_uuid, open_path, finished)
    local ok, BookSync = pcall(require, "StorytellerBookSync")
    if not ok or type(BookSync) ~= "table" or not BookSync.waitingPlaces then return end
    local view = state.view
    local places = BookSync.waitingPlaces(G_reader_settings:readSetting("storyteller_sync"), function(uuid, path)
        local note = removedBooks()[uuid]
        if removed_unreadable or note and note.path == path then return nil, true end
        local download = state.downloads[uuid]
        return view and view.local_books and view.local_books[uuid] or type(download) == "table" and download.path
    end, open_uuid, open_path)
    if not places[1] then return end
    local job = startJob(state, "positions_job", nil, function()
        return { places = BookSync.savePlaces(state.settings, places) }
    end, nil, function(result)
        if finished then finished() end
        if not result or not result.places then return end
        BookSync.placesSaved(result.places)
        -- The catalog was fetched before: its time for these books is the new one.
        local saved, changed = {}, false
        for _, place in ipairs(result.places) do saved[place.uuid] = place.saved end
        for _, book in ipairs(state.books) do
            local read_at = saved[book.uuid] and math.floor(saved[book.uuid] / 1000)
            if read_at and read_at > (book.read_at or 0) then book.read_at, changed = read_at, true end
        end
        if not changed then return end
        writeJSON(state.dir .. "catalog.json", { books = state.books })
        local current = currentView(state)
        if current and current:lastReadMoved() then current:rebuild(false) end
    end)
    if job and finished then
        return function()
            if jobs[job] then stopJob(job, false) end
            finished()
        end
    end
end

-- A download asks in its own worker. A catalog that overlaps that check
-- counts it, even when the reply comes before the catalog does.
local function checkingIdentity(state)
    if state.identity_job then return true end
    for job in pairs(jobs) do
        if job.state == state and job.asks_identity then return true end
    end
end

function Home:refresh(manual, reconnect, on_request, retry)
    local previous = self.state
    local state = self:useCurrentAccount()
    if previous ~= state then self:rebuild(false) end
    if not state then return catalogChanged() end
    if manual then releaseBookWifi() end
    noticeExpiredSignIn(state)
    if state.catalog_job then
        if manual and state.catalog_job.receipt then state.catalog_job.receipt.requested = true end
        if on_request then on_request(state.catalog_job.receipt) end
        if manual then turnSign(state) end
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
    if manual then turnSign(state) end -- first: starting the worker holds up the screen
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
    local stopped, refusal = state.sign_in_expired, state.refused
    if not state.identity and not checkingIdentity(state) then state.identity_asked = nil end
    local started = startJob(state, "catalog_job", nil, function()
        local raw, err, failure = Transport.catalog(state.settings)
        if not raw then return { error = err, failure = failure } end
        -- on_server: every book it named, also one Home can't offer now.
        local on_server = {}
        for _, book in ipairs(raw) do
            if type(book) == "table" and type(book.uuid) == "string" then on_server[book.uuid] = true end
        end
        return { books = Model.normalize(raw, allow_audio), on_server = on_server }
    end, nil, function(result)
        local view = currentView(state)
        if not result or not result.books then
            if result and result.error then
                logger.warn("Storyteller Home: catalog refresh failed:", tostring(result.failure), result.error)
                local failure = result.failure
                if failure == "login" then refuseSignIn(state) end
                if failure == "offline" and not retry then
                    -- A network failure (no route, a time limit, a request on wake before
                    -- Wi-Fi is ready, an interrupted read) is "unreachable": the window
                    -- of Sync shows it, the Home badge doesn't. One quiet retry; a failure still
                    -- there after it is an "error", which shows the badge.
                    publishCatalogStatus(state, context, "unreachable", result.error)
                    scheduleRetry(state, on_request, receipt.requested)
                else
                    local status = (failure == "login" or failure == "setup" or failure == "signed_out")
                        and failure or "error"
                    publishCatalogStatus(state, context, status, result.error, nil, receipt.requested)
                end
            elseif receipt.requested or on_request then
                publishCatalogStatus(state, context, "error", _("Couldn’t read the Storyteller catalog."),
                    nil, receipt.requested)
            else
                catalogChanged()
            end
            return endTurn()
        end
        publishCatalogStatus(state, context, "ready", nil, receipt, receipt.requested)
        endTurn()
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
            if Model.takeReading(state.books, result.books) then
                if view and view:lastReadMoved() then view:rebuild(false) end
            else
                state.books = result.books
                if view then view:rebuild(false) end
            end
        end
        -- The reader tapped Sync: covers the server refused are asked again now.
        if receipt.requested then askRefusedAgain(state) end
        dropOldCovers(state)
        pruneFullCovers(state)
        -- The server accepts the sign-in: a download queue it stopped goes on.
        -- Only when this request was sent after that stop: an older one may
        -- have been answered before the sign-in expired.
        acceptSignIn(state, refusal)
        if accountState() ~= state then return end
        startCovers(state, receipt.requested)
        if stopped and state.sign_in_expired == stopped then
            state.sign_in_expired = nil
            continueQueue()
        end
        -- A sign-in made in a book is new to Home only here.
        settleKept(state)
        removeLeftovers(state, result.on_server)
        askIdentity(state, false, true)
        if receipt.requested then
            -- Let a check already in flight settle before choosing the places.
            if not state.identity and checkingIdentity(state) then
                state.save_after_identity = true
            else
                savePositions(state)
            end
        end
    end)
    if started then
        started.receipt = receipt
        if on_request then on_request(receipt) end
    end
    if not started and (receipt.requested or on_request
            or state.catalog_context ~= context or not state.catalog_status) then
        -- No detail: the window of Sync already says "Couldn’t start catalog
        -- sync."
        publishCatalogStatus(state, context, "setup", nil, nil, receipt.requested)
    else
        catalogChanged()
    end
    endTurn()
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

local function redrawBadge(state, uuid)
    local view = currentView(state)
    local box = view and view.badges[uuid]
    -- The box sits on a cover: dither it like the cover's own refresh.
    if box and onScreen(view) then UIManager:setDirty(view.chooser.ui, "ui", box, true) end
end

local function reportDownloadFailure(state, uuid, message)
    state.download_errors = state.download_errors or {}
    state.download_errors[uuid] = message
    redrawBadge(state, uuid)
    return notifyBook(state, uuid)
end

-- ── The windows for problems ────────────────────────────────────────────
-- A failed download names its book, the cause and what to do next. The window
-- of Sync ("Storyteller Sync") shows the catalog's state. Both use Fern's shared
-- window; without it the cause alone is shown, as a plain message.
do
    local T = FFIUtil.template
    local AGAIN = _("It left the download queue. Choose Retry to put it back.")

    -- By the message of the failure: what to do next, the main button, and the
    -- cause when it reads differently on the screen. Any other message: Retry.
    local failures = {
        ["The Storyteller download is incomplete. Tap the book to retry."] = {
            AGAIN, "retry", _("The Storyteller download is incomplete.") },
        ["Storyteller returned an invalid file checksum."] = {
            _("The problem is in Storyteller. Upload the book there again. Then download it again.") },
        ["Storyteller returned an unsupported audiobook format."] = {
            _("In Storyteller, replace the audio with an M4B, MP3, OGG, FLAC or WAV file. Then download it again.") },
        ["Storyteller returned a multi-track audiobook archive."] = {
            _("In Storyteller, replace it with a single audio file. Then download it again.") },
        ["The downloaded file does not contain a readable EPUB."] = {
            _("In Storyteller, replace the EPUB. Then download it again."), copies = true },
        ["Storyteller did not return an EPUB."] = {
            _("In Storyteller, add the EPUB of this book. Then download it again.") },
        ["This Storyteller edition cannot be downloaded."] = {
            _("The catalog on Home may be old. Choose Sync now, then tap the book again."), "sync" },
        ["This book is too large for the Kobo storage format."] = {
            _("The limit is 4 GB per file. In Storyteller, replace it with a smaller one. Then download it again.") },
        -- An expired sign-in stops the queue instead, so here it is the access.
        ["Storyteller sign-in expired or this account lacks access."] = {
            _("Sign in with an account that can open this book."), "signin",
            _("This account lacks permission to access this resource.") },
        [_("There is not enough space to download this book.")] = {
            _("Delete a book you’ve finished: hold it and choose More actions › Files & folders › Delete local book. Then tap this one again.") },
    }

    -- The cause in words for the reader, what to do next and the main button.
    function Home.downloadFailure(message)
        local known = failures[message]
        if known then return known[3] or _(message), known[1], known[2], known.copies end
        local code = message:match("^Storyteller returned HTTP (%d+)%.$")
        if code == "404" or code == "410" then -- the server no longer has it
            local gone = failures["This Storyteller edition cannot be downloaded."]
            return message, gone[1], gone[2]
        elseif code then
            return message, _("Wait a few minutes, then choose Retry."), "retry"
        end
        return _(message), AGAIN, "retry"
    end

    local function windows()
        local ok, W = pcall(function()
            return package.loaded.fern_window or dofile(module_dir .. "/../FernWindow.lua")
        end)
        if ok and type(W) == "table" and W.frame and W.primary and W.metrics then return W end
        logger.warn("Storyteller Home: Fern's window is unavailable:", W)
    end

    local function menuIcon(name) return module_dir .. "/../kobo-menu-icons/ink/" .. name .. ".svg" end

    -- The lines of a window's body, from the top. A line: text, bold, muted, small, icon.
    local function drawLines(win, lines, x, y, inner, m, room)
        local used = m.top
        for index, line in ipairs(lines) do
            local size = math.floor(m.text * (line.bold and 0.92 or 0.8))
            local left = line.icon and size + m.gap or 0
            local box = win:box(line.text, size, inner - left, { bold = line.bold, fg = line.muted and "muted" or "ink" })
            -- A long title scrolls in its place: the cause and the next step stay in view.
            local limit = room - used - (#lines - index) * 3 * size
            if line.title then limit = math.min(limit, 6 * size) end
            box = win:limitText(box, math.max(limit, 2 * size))
            if line.icon then win:icon(line.icon, size, x, y + used + math.floor(size * 0.2)) end
            win:place(box, x + left, y + used)
            used = used + box:getSize().h + (index < #lines and math.floor(m.gap * 0.4) or 0)
        end
        return used
    end

    local CLOSE = _("Close")
    local function closing(run) return { label = CLOSE, cancel = true, id = "cancel", run = run } end
    local function main(W, id, label, run)
        local action = W.primary(label, run)
        action.id = id
        return action
    end

    -- Storyteller Sync's own sign-in or Server URL dialog, on the stand-in the
    -- panel uses on Home. Nil when the plugin isn't there: no button then.
    -- A sign-in from here takes the place of the one in use, without Logout, and a
    -- corrected address takes the one in use to another server. Once either is stored, and
    -- before Home sees it, the download queue is set aside for the same account at
    -- the same address (replaceSignIn): an address changed back has it again at
    -- once. A dialog that is closed or refused changes nothing.
    local function accountDialog(home, kind)
        local ok, open = pcall(function()
            local Account = package.loaded.fern_storyteller_account or dofile(module_dir .. "/../FernStorytellerAccount.lua")
            local Class = Account.pluginClass()
            if not Class or kind == "server" and not Class.showServerUrlDialog then return end
            return function()
                local account = Account.standIn(Class, home.chooser.ui)
                Account.adopt(account, Class)
                local state = home.state
                if state then
                    askIdentity(state, true) -- while the sign-in in use can still answer
                    local changed = account.accountChanged
                    function account:accountChanged(...)
                        local stored = G_reader_settings:readSetting("storyteller_sync") or {}
                        local old, token = state.settings, stored.auth_token
                        -- Without a sign-in this is Logout, which ends the queue.
                        if token and token ~= "" and (token == old.auth_token or stored.server_url == old.server_url)
                                and accountState() ~= state then
                            replaceSignIn(state)
                        end
                        return changed(self, ...)
                    end
                end
                if kind == "server" then return account:showServerUrlDialog() end
                require("StorytellerAuth").startLogin(account)
            end
        end)
        if not ok or not open then return end
        return function()
            if not home.visible() then return end
            local opened, problem = pcall(open)
            if not opened then logger.warn("Storyteller Home: the account dialog did not open:", problem) end
        end
    end

    -- Sync now and Retry of these windows. The footer can put its own Sync here
    -- (start_sync), which gets the same on_request as Home:refresh.
    function Home:syncNow(on_request)
        if not self.visible() then return end
        if self.start_sync then return self.start_sync(on_request) end
        return self:refresh(true, true, on_request)
    end

    -- The other books of the catalog with this title and author.
    local function otherCopies(state, book)
        local found, key = {}, Model.seriesKey(book.title)
        if (book.author or "") == "" then return found end
        for _, other in ipairs(state.books) do
            if other.uuid ~= book.uuid and Model.seriesKey(other.title) == key
                    and Model.seriesKey(other.author or "") == Model.seriesKey(book.author) then
                found[#found + 1] = other
            end
        end
        return found
    end

    local EDITION = { readaloud = _("With narration"), ebook = _("Text only"), audiobook = _("Audiobook") }
    local function editionDetail(book)
        local size = tonumber(book.file_size)
        return table.concat({ book.author, EDITION[book.format],
            size and T(_("%1 MB"), math.max(1, math.floor(size / 1000000 + 0.5))) or nil }, " · ")
    end

    -- Choose another edition: a tap opens that book's Home book sheet.
    function Home:showEditions(failed)
        local state, W = self.state, windows()
        if not W or currentView(state) ~= self then return end
        local list = { failed }
        for _, book in ipairs(otherCopies(state, failed)) do list[#list + 1] = book end
        local win
        win = W.frame{ title = _("Choose another edition"), icon = menuIcon("copy"), kind = "status",
            width = W.metrics("battery").width,
            buildBody = function(canvas, x, y, inner, m, room)
                local used = 0
                for index, book in ipairs(list) do
                    local lines = { { text = book.title, bold = true, title = true },
                        { text = editionDetail(book), muted = true } }
                    if index == 1 then
                        lines[3] = { text = _("This one failed"), bold = true, icon = "book-action-warning" }
                    end
                    if index > 1 and used + 6 * m.text > room then break end
                    if index > 1 then canvas:rect(x, y + used, inner, m.line, "rule") end
                    local height = drawLines(canvas, lines, x, y + used, inner, m, room - used) + m.top
                    if index > 1 then
                        canvas:target("edition" .. index, x, y + used, inner, height, function()
                            win:close("edition")
                            local home = currentView(state)
                            if home then home:openBookSheet(book.uuid, state) end
                        end)
                    end
                    used = used + height
                end
                return used
            end }
        UIManager:show(win)
    end

    function Home:openBookSheet(uuid, account)
        local Actions = package.loaded.fern_storyteller_book_actions
        if not Actions or currentView(account) ~= self then return end
        local book, path = self:resolveBook(uuid, account)
        if book then Actions.open(self.chooser, virtualEntry(account, book, path), self) end
    end

    -- Every button acts on this account's Home on screen at the tap: Home may have
    -- been laid out again since the window opened.
    function Home:noticeDownload(book, message)
        local state = self.state
        local cause, step, action, copies = Home.downloadFailure(message)
        local W = windows()
        if not W then return announce(cause) end
        if copies and otherCopies(state, book)[1] then
            step, action = _("Your catalog has another copy of this book."), "edition"
        end
        local label, run
        if action == "retry" then
            label, run = _("Retry"), function(home) home:startDownload(book.uuid, state, true) end
        elseif action == "sync" then
            label, run = _("Sync now"), function(home) home:syncNow() end
        elseif action == "edition" then
            label, run = _("Choose another edition"), function(home) home:showEditions(book) end
        elseif action == "signin" then
            label, run = _("Sign in"), accountDialog(self, "signin") and function(home)
                local open = accountDialog(home, "signin")
                if open then open() end
            end
        end
        local actions = { closing() }
        if run then
            actions[2] = main(W, action, label, function()
                local home = currentView(state)
                if home then run(home) end
            end)
        end
        local lines = { { text = book.title, muted = true, title = true }, { text = cause, bold = true }, { text = step } }
        UIManager:show(W.frame{ title = _("Download failed"), icon = "book-action-warning", kind = "status",
            actions = actions, buildBody = function(win, ...) return drawLines(win, lines, ...) end })
    end

    local READ_ON = _("You can still read the books on your Kobo.")
    local OFFLINE = _("You can still read the books on your Kobo. Downloads continue when Wi-Fi is back.")

    -- What the window of Sync says for a status of Home:catalogStatus, or for a
    -- view of its own: "connecting", "wifi_failed" and "how". Returns the header
    -- icon, the lines and the buttons by name, the main one last.
    local function catalogView(status, message)
        local WARNING, SYNC, PERSON = "book-action-warning", "book-action-sync", menuIcon("account")
        local function say(text, more, address)
            local lines = { { text = text, bold = true } }
            if more then lines[2] = { text = more } end
            if address then lines[#lines + 1] = { text = address, muted = true } end
            return lines
        end
        local stored = G_reader_settings:readSetting("storyteller_sync")
        local address = type(stored) == "table" and type(stored.server_url) == "string" and stored.server_url or nil
        if status == "refreshing" then return SYNC, say(_("Refreshing the catalog…")), {} end
        if status == "ready" then return SYNC, say(_("Your catalog is up to date.")), { "again" } end
        if status == "offline" then
            local off = message == _("Wi-Fi is off.")
            return SYNC, say(off and message or _("There is no Wi-Fi connection."), OFFLINE), { "sync" }
        elseif status == "connecting" then
            local lines = say(_("Connecting to Wi-Fi…"),
                _("The catalog refreshes when it connects. If you cancel, Wi-Fi stays off."))
            lines[1].icon = "opening-clock"
            return SYNC, lines, { "cancel" }
        elseif status == "wifi_failed" then
            return WARNING, say(_("Couldn’t connect to Wi-Fi."), OFFLINE), { "close", "retry" }
        elseif status == "signed_out" then
            return PERSON, say(_("Sign in to see your Storyteller books.")), { "how", "signin" }
        elseif status == "login" then
            return WARNING, say(_("Sign-in required."), _("Storyteller rejected the saved sign-in.")), { "how", "signin" }
        elseif status == "how" then
            return PERSON, say(_("Sign in from the panel."), _("Open the panel and choose Accounts › Storyteller.")), { "signin" }
        elseif status == "unreachable" then
            return WARNING, say(_("Couldn’t reach Storyteller."), _("No answer from this address:"), address),
                { "server", "close", "retry" }
        elseif status == "setup" then
            if not message then return WARNING, say(_("Couldn’t start catalog sync."), READ_ON), { "close", "retry" } end
            local secure = address and address:lower():match("^https:")
            return WARNING, say(_("Couldn’t start catalog sync."), secure
                    and _("Home can’t use this address. Sign-in and reading position work with it:")
                    or _("Home needs an address with HTTPS. Sign-in and reading position work with this one:"), address),
                { "close", "server" }
        elseif status == "error" then
            local more, last = _("Storyteller didn’t answer. You can still read the books on your Kobo."), "retry"
            if message == "This account lacks permission to access this resource." then
                more, last = _("This account lacks permission to access this resource. Sign in with another one."), "signin"
            elseif message and message:find("^Storyteller returned HTTP ") then
                more = message .. " " .. READ_ON
            elseif message and message ~= "Storyteller network request failed." then
                more = _("Couldn’t read the Storyteller catalog. Home keeps showing the last good one.")
            end
            return WARNING, say(_("Catalog sync failed."), more), { "close", last }
        end
        return SYNC, say(_("The catalog hasn’t been checked yet.")), { "sync" }
    end

    -- How to sign in stays while the catalog still asks for a sign-in or hasn't answered.
    local NO_ANSWER = { login = true, signed_out = true, refreshing = true, offline = true, unknown = true }

    -- The window of Sync. It follows the catalog while it is open, and closes by
    -- itself after a Sync from it that worked. options, all optional:
    --   view    a view of its own instead of the catalog's state, until a button
    --           asks for a Sync: "connecting", "wifi_failed" or "login". "login" also
    --           ends when the server accepts the sign-in again
    --   cancel  what Cancel of "connecting" does
    -- With the window open, only what it shows changes. Returns the window, or nil
    -- without Fern's window.
    function Home:showCatalog(options)
        local pinned = options or {}
        if self.sync_popup and self.sync_popup.setView then
            self.sync_popup:setView(pinned)
            return self.sync_popup
        end
        local W = windows()
        if not W then
            local status, message = self:catalogStatus()
            local _icon, lines = catalogView(pinned.view or status, message)
            announce(lines[2] and lines[1].text .. "\n" .. lines[2].text or lines[1].text)
            return
        end
        if self.sync_popup then self.sync_popup:close() end
        local win, shown, lines, stacked, watched, close_due, queued
        local spec = { title = _("Storyteller Sync"), kind = "status" }
        local function keepOpen()
            if close_due then UIManager:unschedule(close_due); close_due = nil end
        end
        local update
        local function sync()
            keepOpen()
            pinned, watched = {}, nil
            self:syncNow(win.follow)
            update()
        end
        local make = {
            close = function() return closing() end,
            cancel = function()
                -- Asked at the tap: a second call can bring a newer one.
                return { label = _("Cancel"), cancel = true, id = "cancel", run = function()
                    if pinned.cancel then pinned.cancel() end
                end }
            end,
            how = function() return { label = _("How to sign in"), id = "how", run = function()
                pinned = { view = "how", refused = self.state and self.state.refused ~= nil }
                update()
            end } end,
            sync = function() return main(W, "sync", _("Sync now"), sync) end,
            again = function() return main(W, "sync", _("Sync again"), sync) end,
            retry = function() return main(W, "sync", _("Retry"), sync) end,
            signin = function()
                local run = accountDialog(self, "signin")
                return run and main(W, "signin", _("Sign in"), run)
            end,
            server = function(alone)
                local run = accountDialog(self, "server")
                if not run then return end
                if alone then return main(W, "server", _("Server URL"), run) end
                return { label = _("Server URL"), id = "server", run = run }
            end,
        }
        local function fill(status, message)
            local icon, text, buttons = catalogView(status, message)
            spec.icon, lines, stacked, spec.actions = icon, text, nil, {}
            for index, name in ipairs(buttons) do
                -- Three buttons: the first has its own row above the other two.
                local action = make[name](index == #buttons)
                if #buttons == 3 and index == 1 then stacked = action
                elseif action then table.insert(spec.actions, action) end
            end
        end
        function spec.buildBody(canvas, x, y, inner, m, room)
            local below = stacked and m.height + m.top or 0
            local used = drawLines(canvas, lines, x, y, inner, m, room - below)
            if stacked then
                local top = y + used + m.top
                local label = canvas:box(stacked.label, m.button, inner - 36, { align = "center" })
                canvas:rect(x, top, inner, m.height, "outline", m.corner, m.line)
                canvas:place(label, x + 18, top + (m.height - label:getSize().h) / 2)
                canvas:target(stacked.id, x, top, inner, m.height, function()
                    win:close(stacked.id)
                    stacked.run()
                end)
                -- The shared window leaves its own space above the two buttons.
                return used + m.top + m.height - (m.top - m.gap)
            end
            return #spec.actions == 0 and used + m.top or used
        end
        local function now()
            local status, message, completed = self:catalogStatus()
            if pinned.view == "login" or pinned.refused then
                if not (self.state and self.state.refused) then pinned = {} end -- the refusal was taken back
            elseif pinned.view == "how" and not NO_ANSWER[status] then
                pinned = {} -- the catalog says something else now
            end
            if pinned.view then return pinned.view end
            return status, message, completed
        end
        function update()
            if win.closed then return end
            local status, message, completed = now()
            if status == "ready" and watched and watched == completed then
                if not close_due then
                    close_due = function()
                        close_due = nil
                        local latest, _message, request = now()
                        if latest == "ready" and request == completed then win:close("done") end
                    end
                    UIManager:scheduleIn(0.7, close_due)
                end
            else
                keepOpen()
            end
            local key = status .. "\n" .. tostring(message)
            if key == shown then return end -- nothing new to draw
            shown, win.cancel = key, nil
            fill(status, message)
            win:refresh()
        end
        function spec.onClose()
            keepOpen()
            if self.sync_popup == win then self.sync_popup = nil end
        end
        local status, message = now()
        shown = status .. "\n" .. tostring(message)
        fill(status, message)
        win = W.frame(spec)
        -- Sync, Retry and How to sign in change what this window shows; the shared
        -- window closes first for every other button.
        local close = win.close
        function win:close(reason)
            if reason == "sync" or reason == "how" then return true end
            return close(self, reason)
        end
        -- Closes the window when the Sync of this request works.
        function win.follow(request) watched = request end
        function win:setView(view)
            pinned, watched = view, view.view == nil and watched or nil
            update()
        end
        function win:refreshSoon()
            if queued or self.closed then return end
            queued = true
            UIManager:nextTick(function()
                queued = nil
                update()
            end)
        end
        self.sync_popup = win
        UIManager:show(win)
        return win
    end
end

-- A failed download is kept for its tile and its Home book sheet. Home also
-- shows the message, but once for a run of the download queue: while the queue
-- goes on by itself, later failures show no further notice. A tap that acts on
-- the queue (a download, Download next, Remove from queue, Cancel download)
-- begins a new run.
local failure_noticed = false
local function newRun()
    failure_noticed = false
end

local function noticeFailure(state, book, message)
    local view = currentView(state)
    if reportDownloadFailure(state, book.uuid, (Home.downloadFailure(message))) or not view or failure_noticed then
        return
    end
    failure_noticed = true
    view:noticeDownload(book, message)
end

local function removePartial(partial)
    os.remove(partial)
    os.remove(partial .. ".resume")
    os.remove(partial .. ".resume.tmp")
end

local function downloadRunning()
    for job in pairs(jobs) do
        if job.is_download then return true end
    end
    return false
end

-- Opening a linked book needs no catalog refresh. Its own edition is
-- checked in the book. Close and sleep can stop this worker independently.
package.loaded.storyteller_home_save_positions = function(uuid, path, finished)
    if downloadRunning() then releaseBookWifi() end
    if not G_reader_settings:readSetting("storyteller_waiting") then return end
    local state = accountState()
    if state then return savePositions(state, uuid, path, finished) end
end

-- ── Awake while a download runs ─────────────────────────────────────────
-- Protected behavior (sleep): the owner asked for the download queue to keep
-- the Kobo awake, so a long queue finishes in one go. Only KOReader's automatic
-- sleep timer is held off, and only while a download worker runs; the power
-- button and the sleep cover still put the Kobo to sleep at once. It is the
-- scoped pause SSH access uses (2-local-ssh.lua): the flag the stock timer
-- already honors is set for the length of the timer's own check and then put
-- back. Nothing is switched on or off, so there is no hold to release: the
-- moment no download runs (the queue is empty, waits for Wi-Fi or waits
-- between two tries of a download, a download failed, the reader signed out)
-- the timer runs as stock.
local function holdSleepTimer(plugin)
    local has_share, PluginShare = pcall(require, "pluginshare")
    if not has_share or type(PluginShare) ~= "table" or type(plugin) ~= "table"
            or type(rawget(plugin, "_schedule")) ~= "function" or rawget(plugin, "_fern_download_hold") then
        return
    end
    plugin._fern_download_hold = true
    local schedule = plugin._schedule
    function plugin:_schedule(...)
        if not downloadRunning() then return schedule(self, ...) end
        local previous = PluginShare.pause_auto_suspend
        PluginShare.pause_auto_suspend = true
        local ok, err = pcall(schedule, self, ...)
        PluginShare.pause_auto_suspend = previous
        if not ok then error(err, 0) end
    end
end
do
    local ok, userpatch = pcall(require, "userpatch")
    if ok and type(userpatch) == "table" and userpatch.registerPatchPluginFunc then
        userpatch.registerPatchPluginFunc("autosuspend", holdSleepTimer)
    end
end
-- The timer that was created before this module loaded.
local function holdRunningSleepTimer()
    local ok, PluginLoader = pcall(require, "pluginloader")
    local timer = ok and type(PluginLoader) == "table" and PluginLoader.getPluginInstance
        and PluginLoader:getPluginInstance("autosuspend")
    if timer then holdSleepTimer(getmetatable(timer)) end
end

-- ── Remove download ─────────────────────────────────────────────────────
-- Removes the book file alone and keeps everything the reader made with it. The
-- sidecar (Reading position, annotations, highlights, bookmarks, Reading status,
-- custom cover) stays where it is, so nothing here opens it for writing, moves or
-- purges it: KOReader's own delete does, and is not used. KOReader leaves a book
-- without a file out of the collections, and can take it out of Recently opened,
-- so both are noted first in one small file, outside the cache and for every
-- sign-in. The next download goes to the noted path, where the sidecar is, and
-- puts them back.
--
-- A file at the noted path counts as the book in two cases only. It is the file
-- that never went: the note still has its mark, because the removal was
-- interrupted. Or Fern downloaded it (finishedDownload). Any other file is the
-- reader's own: it is left alone, and the note waits for the book. While a book is
-- away, or the note file can't be read, nothing is removed.
local removed_file = DataStorage:getDataDir() .. "/settings/fern-removed-downloads.json"
-- uuid → { path, real, link, collections = { name → order }, opened, hash_dir,
-- file = the mark of the book file, until it is gone }
local removed_books

local function readRemovedBooks()
    local mode, _, errno = lfs.attributes(removed_file, "mode")
    if not mode and errno == 2 then return {} end -- ENOENT
    local saved = readJSON(removed_file)
    if not saved or type(saved.books) ~= "table" then return end
    for uuid, record in pairs(saved.books) do
        if type(uuid) ~= "string" or type(record) ~= "table" or type(record.path) ~= "string"
                or type(record.collections) ~= "table" then
            return
        end
    end
    return saved.books
end

function removedBooks()
    if not removed_books then
        removed_books = readRemovedBooks()
        removed_unreadable = not removed_books
        if removed_unreadable then
            -- It stays as it is: never written over, never removed.
            logger.warn("Storyteller Home: the note of the removed downloads can't be read; it is left alone")
            removed_books = {}
        end
    end
    return removed_books
end

local function saveRemovedBooks()
    if removed_unreadable then return false end
    if next(removed_books) then return writeJSON(removed_file, { books = removed_books }, true) end
    local removed, _, errno = os.remove(removed_file)
    if removed then FFIUtil.fsyncDirectory(DataStorage:getDataDir() .. "/settings") end
    return removed or errno == 2 -- ENOENT
end

-- A collection renamed or deleted while a book is away: its note follows.
local function followCollections()
    local ReadCollection = require("readcollection")
    if ReadCollection._fern_removed_downloads then return end
    ReadCollection._fern_removed_downloads = true
    local function follow(name, new_name)
        local changed = false
        for _, record in pairs(removedBooks()) do
            local noted = record.collections
            if noted[name] ~= nil then
                if new_name then noted[new_name] = noted[name] end
                noted[name], changed = nil, true
            end
        end
        if changed then saveRemovedBooks() end
    end
    local rename, remove = ReadCollection.renameCollection, ReadCollection.removeCollection
    function ReadCollection:renameCollection(name, new_name, ...)
        local result = rename(self, name, new_name, ...)
        if name ~= new_name then follow(name, new_name) end
        return result
    end
    function ReadCollection:removeCollection(name, ...)
        local result = remove(self, name, ...)
        follow(name)
        return result
    end
end

local function isFolder(path)
    return lfs.attributes(path, "mode") == "directory"
end

local function parentFolder(path)
    return path:match("^(.+)/[^/]+$")
end

-- Whether nothing is at path. Only "there is no such file" says so: any other
-- failed lookup is an error, or a file could be written over.
local function isFree(path)
    local mode, _, errno = lfs.attributes(path, "mode")
    assert(mode or errno == 2, "the storage did not answer") -- ENOENT
    return not mode
end

local function copyFile(from, to)
    local file = assert((io.open(from, "rb")), "could not read a file")
    local content = file:read("*a")
    file:close()
    assert(content and writeWhole(to, content, true), "could not copy a file")
    -- KOReader takes the newest of several sidecars: the copies keep their times.
    lfs.touch(to, lfs.attributes(from, "access"), lfs.attributes(from, "modification"))
end

-- KOReader writes these two lists in place and doesn't tell when that failed, so
-- a power cut or a full disk at that moment could cost all of Recently opened or
-- every collection. A whole copy is kept beside the collections, where KOReader
-- looks for one, and put back when the write failed; the history is swapped in.
-- file: a book that has to be in the named collections afterwards.
local function saveCollections(names, file)
    local path = DataStorage:getDataDir() .. "/settings/collection.lua"
    local function load(from)
        local ok, saved = pcall(dofile, from)
        return ok and type(saved) == "table" and saved or nil
    end
    local before = load(path)
    if before then
        copyFile(path, path .. ".old")
    else
        -- A power cut left a part of the list, or none: KOReader reads the copy then, so
        -- the copy must not be lost. It goes back first, and stays whole beside it.
        before = load(path .. ".old")
        if before then copyFile(path .. ".old", path) end
    end
    require("readcollection"):write(names)
    local saved = load(path)
    local ok = saved ~= nil
    for name in pairs(ok and names or {}) do
        local listed = false
        for _, item in ipairs(saved[name] or {}) do listed = listed or item.file == file end
        ok = ok and listed
    end
    -- What reads back may not be on storage yet: KOReader doesn't tell when a flush
    -- was refused, and a second flush of the same file can then succeed without
    -- having written it. So the list is written once more, whole, and swapped in.
    ok = ok and pcall(copyFile, path, path)
    if ok then return end
    if before then os.rename(path .. ".old", path) end
    error("could not save the collections", 0)
end
local function saveHistory()
    local ReadHistory = require("readhistory")
    local path, content = DataStorage:getDataDir() .. "/history.lua", {}
    for index, item in ipairs(ReadHistory.hist) do content[index] = { time = item.time, file = item.file } end
    assert(writeWhole(path, "return " .. require("dump")(content) .. "\n", true), "could not save Recently opened")
    ReadHistory:ensureLastFile()
end

-- KOReader remembers for the whole session what a path held, for the sidecars it
-- keeps by file content.
local function forgetContent(path)
    local index, name, value = 1, debug.getupvalue(DocSettings.getSidecarDir, 1)
    while name do
        if name == "doc_hash_cache" and type(value) == "table" then value[path] = nil end
        index = index + 1
        name, value = debug.getupvalue(DocSettings.getSidecarDir, index)
    end
end

-- name: the sidecar's settings file. Where both folders have one, the newer
-- counts, as in KOReader: this copy from an interrupted download, for example, or
-- marks made since in the same file. An older one is set aside, never deleted.
local function copySidecar(old, new, name)
    if old == new or not isFolder(old) then return end
    if isFolder(new) then
        local mine = lfs.attributes(old .. "/" .. name, "modification")
        local other = lfs.attributes(new .. "/" .. name, "modification")
        if not mine or other and other >= mine then return end
    end
    local staged = new .. ".new"
    util.makePath(staged)
    for file in lfs.dir(old) do
        if lfs.attributes(old .. "/" .. file, "mode") == "file" then
            copyFile(old .. "/" .. file, staged .. "/" .. file)
        end
    end
    local renamed = (not isFolder(new) or os.rename(new, new .. "." .. os.time())) and os.rename(staged, new)
    assert(renamed, "could not copy a sidecar")
    FFIUtil.fsyncDirectory(parentFolder(new))
end

-- In the worker, before a removed book's new file goes to its place: a sidecar
-- that would not be found from there is copied, never moved. An error ends the
-- download, so the book is never on the Kobo without its sidecar.
local function bringSidecar(record, partial, path)
    local name = DocSettings.getSidecarFilename(record.path)
    if type(record.hash_dir) == "string" then
        -- Sidecars by file content: the server may have a new edition.
        copySidecar(record.hash_dir, DocSettings:getSidecarDir(partial, "hash"), name)
    end
    -- Its old name is taken. Only while the sidecar there is still this book's.
    if path == record.path or not DocSettings:hasSidecarFile(record.path)
            or DocSettings:open(record.path):readSetting("storyteller_book_uuid") ~= record.link then
        return
    end
    for _, location in ipairs({ "doc", "dir" }) do
        copySidecar(DocSettings:getSidecarDir(record.path, location), DocSettings:getSidecarDir(path, location), name)
    end
    for _, suffix in ipairs({ "", ".old" }) do -- KOReader's old history folder
        local old = DocSettings:getHistoryPath(record.path) .. suffix
        if lfs.attributes(old, "mode") == "file" then copyFile(old, DocSettings:getHistoryPath(path) .. suffix) end
    end
end

-- The book is on the Kobo again, at path: back to its collections, in its place
-- there, and to Recently opened. The note goes last, after all of it is saved. An
-- error leaves the note for the next start, and running it again is safe: what an
-- earlier try left in memory only is written again.
local function restoreRemoved(uuid, path)
    local record = removedBooks()[uuid]
    if not record then return end
    local ReadCollection, ReadHistory = require("readcollection"), require("readhistory")
    local real = FFIUtil.realpath(path) or path
    local changed = {}
    for name, order in pairs(record.collections) do
        local collection = ReadCollection.coll[name]
        if collection then changed[name] = true end
        if collection and not collection[real] then
            ReadCollection:addItem(real, name)
            local item = collection[real]
            if item and item.order and type(order) == "number" then
                local taken = false
                for _, other in pairs(collection) do taken = taken or other ~= item and other.order == order end
                for _, other in pairs(collection) do
                    if taken and other ~= item and other.order and other.order >= order then
                        other.order = other.order + 1
                    end
                end
                item.order = order
            end
        end
    end
    if next(changed) then saveCollections(changed, real) end
    local index = ReadHistory:getIndexByFile(real)
    local moved = not index and ReadHistory:getIndexByFile(record.real)
    -- An entry with another time is that of a file the reader put there since.
    if moved and ReadHistory.hist[moved].time == record.opened then
        ReadHistory.hist[moved].file, ReadHistory.hist[moved].text = real, real:gsub(".*/", "")
        index = moved
    end
    if index then
        local item = ReadHistory.hist[index]
        item.dim, item.select_enabled = false, true
        saveHistory()
    elseif record.opened then
        -- addItem also sets the file's access time, Home's Last read order: keep it.
        local access, modified = lfs.attributes(real, "access"), lfs.attributes(real, "modification")
        assert(ReadHistory:addItem(real, record.opened, true), "could not list the book in Recently opened")
        saveHistory()
        if access then lfs.touch(real, access, modified) end
    end
    require("ui/widget/booklist").resetBookInfoCache(path)
    -- A different book can now own the old path and its sidecar.
    if path ~= record.path then
        local waiting = G_reader_settings:readSetting("storyteller_waiting")
        if waiting and waiting[uuid] == record.path then
            waiting[uuid] = path
            G_reader_settings:saveSetting("storyteller_waiting", waiting)
        end
    end
    removedBooks()[uuid] = nil
    if not saveRemovedBooks() then
        removedBooks()[uuid] = record
        error("could not remove the note of a removed download", 0)
    end
end

-- Fern opened: a removal or a return that was interrupted is brought to its end.
local function settleRemoved()
    if not next(removedBooks()) then return end
    followCollections()
    accountState() -- its download queue finishes a download first
    local here, gone = {}, false
    for uuid, record in pairs(removedBooks()) do
        local done = finishedDownload(uuid)
        if done then
            here[uuid] = done.path
        elseif record.file and hasMark(record.path, record.file) then
            here[uuid] = record.path
        elseif record.file then
            record.file, gone = nil, true
        end
    end
    if gone then saveRemovedBooks() end
    for uuid, path in pairs(here) do
        local ok, problem = pcall(restoreRemoved, uuid, path)
        if ok then
            os.remove(finishedFile(uuid))
        else
            logger.warn("Storyteller Home: could not settle a removed download:", problem)
        end
    end
end

-- The folder and the path a removed book had, for its next download.
local function removedFolder(uuid)
    local record = removedBooks()[uuid]
    local folder = record and parentFolder(record.path)
    return folder and isFolder(folder) and folder or nil
end
local function removedPath(uuid, extension)
    local record = removedBooks()[uuid]
    if record and record.path:lower():sub(-#extension - 1) == "." .. extension
            and not isFree(parentFolder(record.path)) and removedFolder(uuid) and isFree(record.path) then
        return record.path
    end
end

-- Whether a download can't have this name: a file has it, or another removed book
-- returns to it and has its sidecar there. A sidecar's name leaves out the file's
-- extension, and the Kobo's storage takes capitals and small letters for the same.
-- For the worker, which reads the note again: the reader may have removed another
-- book since it started. The file is looked up first, because a note is saved
-- before its file goes.
local function nameTaken(uuid, path)
    if not isFree(path) then return true end
    removed_books = nil
    local name = path:lower():match("^(.*)%.[^./]+$")
    for other, record in pairs(removedBooks()) do
        if other ~= uuid and record.path:lower():match("^(.*)%.[^./]+$") == name then return true end
    end
    if removed_unreadable and DocSettings:hasSidecarFile(path) then
        local linked = DocSettings:open(path):readSetting("storyteller_book_uuid")
        return linked ~= nil and linked ~= uuid
    end
    return false
end

-- The last step of a download, in its worker: the checked file goes to storage and
-- then to its place, a removed book's to its own path. After a power cut the book
-- is whole there, or still the partial with its checkpoint.
local function placeFile(book, folder, partial, extension)
    local uuid = book.uuid
    -- No message here names the book: it goes to the log.
    local file = assert((io.open(partial, "rb")), "could not read the file")
    local synced = FFIUtil.fsyncOpenedFile(file, true)
    file:close()
    assert(synced ~= false, "the file did not reach the storage")
    removed_books = nil
    local base, index = folder .. "/" .. Model.filename(book.title), 0
    local path, done = removedPath(uuid, extension) or base .. "." .. extension, nil
    -- A removed book under another name gets a copy of its sidecar: not over one there.
    local function occupied()
        local record = removedBooks()[uuid]
        return record and path ~= record.path and DocSettings:hasSidecarFile(path)
    end
    repeat
        while nameTaken(uuid, path) or occupied() do
            index = index + 1
            path = base .. " (" .. uuid:sub(1, 8) .. "-" .. index .. ")." .. extension
        end
        local record = removedBooks()[uuid]
        if record then bringSidecar(record, partial, path) end
        done = fileMark(partial)
        done.path, done.returned = path, record ~= nil
        -- Any other book is saved without the proof as well, as when the queue can't be.
        assert(writeJSON(finishedFile(uuid), done, true) or not record, "could not note the finished download")
    until not nameTaken(uuid, path)
    assert((os.rename(partial, path)), "could not move the file")
    removePartial(partial) -- its checkpoint
    done.flushed = FFIUtil.fsyncDirectory(path) ~= false
    return done
end

-- The finished file is in its place: record it, put back what a removed book had
-- and link its sidecar. Runs again after an interruption, from the worker's note.
local function finishDownload(state, book, done)
    local uuid, path = book.uuid, done.path
    state.downloads[uuid] = { path = path, book = book, added_at = os.time(),
        size = done.size, modified = done.modified }
    local settled = writeJSON(state.dir .. "downloads.json", state.downloads, true)
    if removedBooks()[uuid] then
        forgetContent(path)
        -- A problem here leaves both notes, and the next start tries again.
        local restored, problem = false, "the folder did not reach the storage"
        if done.flushed or FFIUtil.fsyncDirectory(path) ~= false then
            restored, problem = pcall(restoreRemoved, uuid, path)
        end
        if not restored then
            settled = false
            logger.warn("Storyteller Home: could not restore a removed download:", problem)
        end
    end
    if path:sub(-5) == ".epub" then
        local doc = DocSettings:open(path)
        -- The sidecar of a removed download is as the reader left it: nothing to
        -- write. Without a readable note, any sidecar of this book may be one.
        local returned = done.returned or removed_unreadable
        if not (returned and doc:readSetting("storyteller_book_uuid") == uuid) then
            doc:saveSetting("storyteller_book_uuid", uuid)
            doc:saveSetting("storyteller_book_owner", state.key)
            doc:saveSetting("storyteller_book_title", book.title)
            if not (returned and doc.source_candidate) then doc:saveSetting("storyteller_first_open", true) end
            doc:flush()
        end
    end
    if settled then os.remove(finishedFile(uuid)) end
end

local function removeFile(uuid, path, link)
    local ReadCollection, ReadHistory = require("readcollection"), require("readhistory")
    followCollections()
    -- The note of a refused removal may know more than the lists do: they are brought
    -- back from it before a new one takes its place. An error leaves it all there.
    restoreRemoved(uuid, path)
    local real = FFIUtil.realpath(path) or path
    local record = { path = path, real = real, link = link, collections = {}, file = fileMark(path) }
    for name in pairs(ReadCollection:getCollectionsWithFile(real)) do
        record.collections[name] = tonumber(ReadCollection.coll[name][real].order) or false
    end
    local index = ReadHistory:getIndexByFile(real)
    record.opened = index and ReadHistory.hist[index].time or nil
    if DocSettings.isHashLocationEnabled() then
        local folder = DocSettings:getSidecarDir(path, "hash")
        if folder ~= DocSettings:getSidecarDir(path, "doc") and isFolder(folder) then record.hash_dir = folder end
    end
    os.remove(finishedFile(uuid))
    removedBooks()[uuid] = record
    if not saveRemovedBooks() then
        removed_books[uuid] = nil
        saveRemovedBooks() -- the refused note may be there all the same
        return false
    end
    -- KOReader deletes a missing book's sidecar with its entry in Recently opened:
    -- the one in its old history folder when the entry is cleared (by the reader or
    -- by its auto-remove setting, now or later), the ones in its own folders when
    -- the reader deletes the book's folder. So the entry stays, dimmed, only for a
    -- sidecar beside the book. Else it leaves here and waits in the note.
    local listed = true
    local _, location = DocSettings:findSidecarFile(path, true)
    if index and (location and location ~= "doc"
            or lfs.attributes(DocSettings:getHistoryPath(path), "mode") == "file"
            or G_reader_settings:isTrue("autoremove_deleted_items_from_history")) then
        local entry = table.remove(ReadHistory.hist, index)
        listed = pcall(saveHistory)
        if not listed then table.insert(ReadHistory.hist, index, entry) end
    end
    -- Without a saved list the book stays. The refused one may be on storage all the
    -- same, so the note goes only once the list is saved with the entry in it.
    if listed then os.remove(path) end
    if lfs.attributes(path, "mode") == "file" then
        restoreRemoved(uuid, path)
        return false
    end
    -- Gone for good: from here on, a file at this path is another one.
    if FFIUtil.fsyncDirectory(parentFolder(path)) ~= false then
        record.file = nil
        saveRemovedBooks()
    end
    require("ui/widget/booklist").resetBookInfoCache(path)
    index = ReadHistory:getIndexByFile(real)
    if index then
        local item = ReadHistory.hist[index]
        item.dim, item.select_enabled = true, false
        ReadHistory:ensureLastFile()
    end
    if ReadCollection:removeItem(real, nil, true) then saveCollections() end
    return true
end

-- Whether the file at path is the one this record's download put there. Records of
-- earlier versions have no mark: their file has the edition's size and was written
-- in the minutes before the download was recorded.
local function unchangedDownload(record, path)
    if type(record) ~= "table" or record.path ~= path then return false end
    if record.modified then return hasMark(path, record) end
    local now, size = fileMark(path), type(record.book) == "table" and record.book.file_size
    local age = now and type(record.added_at) == "number" and record.added_at - now.modified
    return age and size == now.size and age >= -2 and age <= 600 or false
end

-- Each sign-in has its own records: those of an earlier one say as well that Fern
-- downloaded a file. read: keeps those records by folder, for many books in a row.
local function downloadedEarlier(state, uuid, path, read)
    local listed, iterate, handle = pcall(lfs.dir, cache_root)
    if not listed or type(iterate) ~= "function" then return false end
    for name in iterate, handle do
        local records = read and read[name]
        if records == nil then
            records = name:sub(1, 1) ~= "." and cache_root .. name .. "/" ~= state.dir
                and readJSON(cache_root .. name .. "/downloads.json") or false
            if read then read[name] = records end
        end
        if records and unchangedDownload(records[uuid], path) then return true end
    end
    return false
end

-- The Storyteller book this file is the unchanged download of, if the catalog
-- still has it: only then can it be downloaded again. Only a record of the
-- download says so; a Book link or an equal size does not. An EPUB that is only a
-- recording on the server today, or the reverse, can't come back as it was. The
-- second value is the sidecar's link. read: see downloadedEarlier; without it all is read afresh.
function Home:downloadedBook(path, read, index)
    local state = accountState()
    if not state or state ~= self.state then return end
    local noted = removedBooks()
    if removed_unreadable then return end
    -- A note whose book is still here is that of a refused removal: it can be tried again.
    local function away(uuid)
        local note = noted[uuid]
        return note and not (note.path == path and note.file and hasMark(path, note.file))
    end
    local linked = readIdentity({ path = path })
    local recording = path:lower():sub(-5) ~= ".epub"
    local books = state.books
    if index and index.books == books then
        if linked then books = index.links[linked] else books = index.paths[path] end
    end
    for _, book in ipairs(books or {}) do
        local uuid = book.uuid
        if not away(uuid) and (not linked or linked == uuid) and (book.format == "audiobook") == recording then
            local record = state.downloads[uuid]
            if unchangedDownload(record, path)
                    or not record and linked and downloadedEarlier(state, uuid, path, read) then
                return book, linked
            end
        end
    end
    -- Storage may reuse a missing link too, except when readIdentity
    -- could have used live settings instead of the sidecar.
    if index then
        local reader = package.loaded["apps/reader/readerui"]
        return nil, linked, not (type(reader) == "table" and reader.instance)
    end
end

-- Why a download cannot be removed now: "open", "playing", "downloading" or nil.
function Home:removalBlocked(path, uuid)
    local reader = package.loaded["apps/reader/readerui"]
    local ui = type(reader) == "table" and reader.instance
    if ui and ui.document and (ui.document.file or ui.document.file_path) == path then return "open" end
    local audio = self.getAudio()
    local player = audio and audio.media_sync
    if player and player.state and player.state ~= "stopped" then
        local engine = audio.media_engine
        local playing = audio._smil_doc_path == path or engine and engine.current_path == path
        for _, track in ipairs(player.playlist_files or {}) do playing = playing or track.path == path end
        if playing then return "playing" end
    end
    if self.state[downloadKey(uuid)] then return "downloading" end
end

-- Removes the download at path, once every condition holds now: a question may
-- have stayed open. Returns true, or nil and the reason: one of those above,
-- "changed" (no longer the unchanged download) or "failed".
function Home:takeDownload(path)
    local book, link = self:downloadedBook(path)
    if not book then return nil, "changed" end
    local why = self:removalBlocked(path, book.uuid)
    if why then return nil, why end
    local ok, removed = pcall(removeFile, book.uuid, path, link)
    if not ok then
        logger.warn("Storyteller Home: could not finish removing a download:", removed)
        removed = lfs.attributes(path, "mode") ~= "file"
    end
    if not removed then return nil, "failed" end
    return true
end

-- The question and its notices are those of the Storage page (FernStorage.lua).
function Home:removeDownload(path, title)
    if not self.visible() or not self:downloadedBook(path) then return end
    local loaded, Storage = pcall(function()
        return package.loaded.fern_storage or dofile(module_dir .. "/../FernStorage.lua")
    end)
    if loaded then return Storage.ask(self, path, title) end
    logger.warn("Storyteller Home: no question for removing a download:", Storage)
    announce(_("Couldn’t remove the download."))
end

-- Storage also opens in a folder, where Home has no controller.
package.loaded.fern_storyteller_storage = function(chooser, audio)
    return setmetatable({ chooser = chooser, getAudio = audio, state = accountState(),
        visible = function() return true end }, Home)
end

-- ── The download queue ──────────────────────────────────────────────────
local function queueFile(state)
    return state.dir .. "queue.json"
end

local function queueIndex(entry)
    for index, queued in ipairs(download_queue) do
        if queued == entry then return index end
    end
end

local function partialPath(folder, uuid, key)
    return folder .. "/.storyteller-" .. uuid .. "-" .. key:sub(1, 12) .. ".part"
end

local function newEntry(state, book, folder)
    return {
        state = state, kind = downloadKey(book.uuid), book = book, folder = folder,
        partial = partialPath(folder, book.uuid, state.key),
        expected_size = book.file_size, waiting = true,
    }
end

local function hasQueue(state)
    for _, entry in ipairs(download_queue) do
        if entry.state == state then return true end
    end
    return false
end

-- What queue.json holds. account: the fingerprint of the account the server
-- named for this sign-in (Transport.identity), once known. refused: the server
-- refused this sign-in, so a sign-out may only be the way to sign in again;
-- always written, because a file of an earlier version has no such field.
-- notice: the message about it, for the next time Home is on screen. When Home
-- is, it shows the message right after this save, so the file doesn't need it.
local function queueRecord(state)
    local books = {}
    for _, entry in ipairs(download_queue) do
        if entry.state == state then
            books[#books + 1] = { uuid = entry.book.uuid, folder = entry.folder, book = entry.book }
        end
    end
    return { books = books, account = state.identity, refused = state.refused ~= nil,
        notice = not currentView(state) and state.sign_in_notice or nil }
end

-- Save the account's queue, the running download first. A save that fails (a full
-- disk, for example) leaves the last good file, and the queue goes on in memory.
-- It is tried again at the next safe point: a change of the queue, the end of a
-- download, a connection event or a wake, and Fern closing. Never on a timer.
-- durable: as in writeWhole.
local function saveQueue(state, durable)
    local path = queueFile(state)
    local record = state.kept_queue and state.kept_queue.saved or queueRecord(state)
    if #record.books == 0 then
        -- Gone only when the removal worked or the system says there is no such
        -- file. After any other error it may still be there.
        local removed, _, errno = os.remove(path)
        state.queue_unsaved = not removed and errno ~= 2 or nil -- 2: ENOENT
    else
        state.queue_unsaved = not writeJSON(path, record, durable) or nil
    end
    state.queue_durable = durable and not state.queue_unsaved
    if not state.queue_unsaved then state.notice_saved = record.notice ~= nil end
    if state.queue_unsaved then
        logger.warn("Storyteller Home: could not save the download queue; the last saved one stays until the next try")
    end
end

function saveUnsavedQueues()
    for _, state in pairs(states) do
        if state.queue_unsaved then saveQueue(state) end
    end
end

-- Save the account's queue and tell an open Home book sheet of each waiting
-- book from `from` on that its place changed. The file is written first, so a
-- sheet update that raises cannot skip the save.
local function queueChanged(state, from)
    saveQueue(state)
    local moved = {}
    for index, entry in ipairs(download_queue) do
        if entry.state == state and entry.waiting and index >= from then moved[#moved + 1] = entry.book.uuid end
    end
    for _, uuid in ipairs(moved) do notifyBook(state, uuid) end
end

local function listedBooks(state)
    local listed = {}
    for _, book in ipairs(state.books) do
        if type(book) == "table" and book.uuid then listed[book.uuid] = book end
    end
    return listed
end

-- The book of one item of a saved queue, if the item is usable: the catalog's
-- record when it still lists the book, else the saved one.
local function savedBook(item, listed)
    local book = type(item) == "table" and (listed[item.uuid] or item.book)
    if type(book) == "table" and type(book.uuid) == "string" and book.uuid == item.uuid
            and book.uuid:match("^[%x%-]+$") and type(book.title) == "string"
            and type(book.file_size) == "number" and type(item.folder) == "string"
            and item.folder:sub(1, 1) == "/" then
        return book
    end
end

-- Fern opened on this sign-in: the saved queue is back, in its order, with the
-- book that was downloading first. A book that is on the Kobo by now is left out.
function restoreQueue(state)
    local saved = state.kept_queue and state.kept_queue.saved or readJSON(queueFile(state))
    state.kept_queue = nil
    for index = #(kept or {}), 1, -1 do
        -- The very sign-in it was kept for is back: it is no longer an earlier one.
        if kept[index].key == state.key then table.remove(kept, index) end
    end
    if not saved or type(saved.books) ~= "table" then return end
    if type(saved.account) == "string" then
        state.identity = saved.account
        rememberAccount(state.key, state.identity)
    end
    if saved.refused == true then state.refused = {} end
    if type(saved.notice) == "string" then state.sign_in_notice, state.notice_saved = saved.notice, true end
    local listed = listedBooks(state)
    local restored = 0
    for _, item in ipairs(saved.books) do
        local book = savedBook(item, listed)
        if book and not state[downloadKey(book.uuid)] then
            local record, done = state.downloads[book.uuid], finishedDownload(book.uuid)
            if done then
                -- Interrupted after the file was in its place: only its record is missing.
                local ok, problem = pcall(finishDownload, state, book, done)
                if not ok then logger.warn("Storyteller Home: could not finish a download:", problem) end
            elseif removedBooks()[book.uuid] or not (type(record) == "table" and type(record.path) == "string"
                    and lfs.attributes(record.path, "mode") == "file") then
                local entry = newEntry(state, book, item.folder)
                state[entry.kind] = entry
                download_queue[#download_queue + 1] = entry
                restored = restored + 1
            end
        end
    end
    if restored ~= #saved.books then queueChanged(state, math.huge) end
end

-- ── Trying again after a lost connection ────────────────────────────────
-- A server or a proxy can close a download while Wi-Fi stays connected, and
-- then no connection event ever comes. So a download that lost its connection
-- on connected Wi-Fi is tried again by itself, from its resume checkpoint:
-- TRY_DELAYS seconds after each loss, at most #TRY_DELAYS tries in a row that
-- add nothing to the checkpoint. A try that took the checkpoint further than
-- it ever was starts the count over, so a large book that is cut several times
-- still finishes. A short server fault (HTTP 503, for example) and the time limit
-- of one request, with a checkpoint, count as such a loss. After the last try the
-- book goes behind the other waiting books (entry.spent), so it no longer holds
-- them back. It gets a new count from a connection event, a tap or another book
-- that finishes, never by itself: each new count needs one of these, so the tries
-- stay limited however many books fail.
-- - One try is pending at most, for the first book in the queue, and only
--   while no download runs. It is one UIManager timer of at least 5 s, never a
--   loop.
-- - It is dropped when its book starts or leaves the queue, when another book
--   is put ahead of it, when the reader signs out, when Wi-Fi goes away, when
--   the Kobo sleeps and when Fern closes.
-- - It never turns Wi-Fi on: when it is due and Wi-Fi is not connected, nothing
--   starts and the book waits for the next connection event.
-- - Protected behavior (sleep): no worker runs between two tries, so the
--   automatic sleep timer is not held off then. The hold above is unchanged.
local TRY_DELAYS = { 5, 20, 60 }
local pending_try

-- Drop the pending try: the given book's, or whichever is pending.
function dropTry(entry)
    local pending = pending_try
    if not pending or (entry and pending.entry ~= entry) then return end
    pending_try = nil
    UIManager:unschedule(pending.run)
end

-- The bytes a resume checkpoint holds. A partial counts only with a saved
-- server validator: without one the next request starts from the beginning.
local function checkpointBytes(partial)
    return lfs.attributes(partial .. ".resume", "mode") == "file"
        and (lfs.attributes(partial, "size") or 0) or 0
end

-- The books whose tries are used up get a new count.
local function renewSpent()
    for _, entry in ipairs(download_queue) do
        if entry.spent then entry.spent, entry.lost_connection = nil, nil end
    end
end

-- The first book's download just lost its connection, with no connection event
-- since it started: plan the next try, unless Wi-Fi is not connected. When its
-- tries are used up, it goes behind the other waiting books.
local function tryAgainLater(entry)
    dropTry()
    -- Progress is a checkpoint past the furthest one this book ever reached. A
    -- server that ignores the resume request and sends the start again, more
    -- one time and less the next, adds nothing and uses up its tries.
    local reached = checkpointBytes(entry.partial)
    if reached > (entry.furthest or 0) then entry.tries, entry.furthest = 0, reached end
    if not NetworkMgr:isConnected() then return end
    local made = entry.tries or 0
    local delay = TRY_DELAYS[made + 1]
    if not delay then
        logger.warn("Storyteller Home: the download was tried again", made,
            "times without new data; the other waiting books go first")
        entry.spent = true
        table.remove(download_queue, queueIndex(entry))
        download_queue[#download_queue + 1] = entry
        queueChanged(entry.state, 1)
        return
    end
    local pending = { entry = entry }
    pending.run = function()
        if pending_try ~= pending then return end
        pending_try = nil
        -- KOReader runs this timer callback unprotected, as it does the poll.
        local ok, problem = pcall(function()
            if download_queue[1] == entry and entry.lost_connection then continueQueue(true, entry) end
        end)
        if not ok then
            logger.warn("Storyteller Home: could not try the download again:",
                Transport.redact(problem, entry.state.settings))
        end
    end
    pending_try = pending
    logger.info("Storyteller Home: the download is tried again in", delay, "s, try", made + 1, "of", #TRY_DELAYS)
    UIManager:scheduleIn(delay, pending.run)
end

local function leaveQueue(entry)
    dropTry(entry)
    local index = queueIndex(entry)
    if index then table.remove(download_queue, index) end
    if entry.waiting and entry.state[entry.kind] == entry then entry.state[entry.kind] = nil end
    return index
end

-- ── An expired sign-in ──────────────────────────────────────────────────
-- The server refused the sign-in (state.refused, saved with the queue). Every
-- refusal is a mark of its own, so an answer to an earlier request can't take
-- back a later one. Its message waits in state.sign_in_notice, saved as well,
-- until Home of this account is on screen: at once, or when the reader comes
-- back from a book, also without Wi-Fi and after a restart.
-- message: the refusal stopped the download queue. The catalog's refusal has its
-- own sign on Home and leaves the queue to its next request.
function refuseSignIn(state, message)
    if not hasQueue(state) then return end
    local new = not state.refused
    state.refused = {}
    if message and not state.sign_in_expired then
        state.sign_in_expired, state.sign_in_notice, new = {}, message, true
    end
    -- On storage before the reader can sign out: a power cut after that would
    -- otherwise leave the queue of a sign-out that ends it.
    if new then saveQueue(state, true) end
end

-- The server accepted a request that was sent after this refusal: a catalog
-- refresh, or a download that receives data. A sign-out then ends the queue again.
function acceptSignIn(state, refusal)
    -- Sign out in the file browser can leave a reply waiting for its poll
    -- before Home has put the refused queue aside.
    if not refusal or state.refused ~= refusal or accountState() ~= state then return end
    state.refused, state.sign_in_notice = nil, nil
    if hasQueue(state) then saveQueue(state) end
    local view = currentView(state)
    if view and view.sync_popup then view.sync_popup:refreshSoon() end
end

-- A sign-in from one of Home's windows was approved, or an address corrected there:
-- the queue of the earlier one is kept as after a refusal, on storage before the new one is.
function replaceSignIn(state)
    if state.refused or not hasQueue(state) then return end
    state.refused = {}
    saveQueue(state, true)
end

-- The page in a book can replace a sign-in before Home sees a refusal.
-- Use the same identity check and storage as Home's sign-in window.
package.loaded.storyteller_home_replace_sign_in = function(settings)
    local state = accountState()
    if state and state.settings.server_url == settings.server_url and state.settings.auth_token == settings.auth_token then
        askIdentity(state, true)
        replaceSignIn(state)
    end
end

function noticeExpiredSignIn(state)
    local view = currentView(state)
    if not state.sign_in_notice or not hasQueue(state) or not view then return end
    state.sign_in_notice = nil
    view:showCatalog{ view = "login" }
    -- As safe as the save of the refusal, which this one replaces.
    if state.notice_saved then saveQueue(state, true) end
end

local function isMissing(path)
    local mode, _, errno = lfs.attributes(path, "mode")
    return not mode and errno == 2 -- ENOENT
end

-- The queue files on storage, of every sign-in: { key, path, saved = the content }.
-- Then the short keys of those that are there but could not be read, or nothing
-- when the folder itself could not be listed.
local function storedQueues()
    local stored, unread = {}, {}
    local listed, iterate, handle = pcall(lfs.dir, cache_root)
    if not listed or type(iterate) ~= "function" then return stored, isMissing(cache_root) and unread or nil end
    for key in iterate, handle do
        if key:match("^[%w%-]+$") then
            local path = cache_root .. key .. "/queue.json"
            local saved, damaged = readJSON(path)
            if saved and type(saved.books) == "table" then
                stored[#stored + 1] = { key = key, path = path, saved = saved }
            elseif not saved and not damaged and not isMissing(path) then
                unread[key:sub(1, 12)] = true
            end
        end
    end
    return stored, unread
end

-- ── Kept queues ─────────────────────────────────────────────────────────
-- In the panel, Storyteller Sync offers Login only after Logout, so with an expired
-- sign-in the reader may sign out to sign in again. What tells that from a sign-out
-- that ends the queue is the server's refusal: a refused sign-in's queue leaves the
-- memory but its file and partials stay. So does the queue of a sign-in that a
-- new one or a corrected address from Home's windows replaced (replaceSignIn).
-- Nothing shows, counts or runs it, and no message or log line tells of it, until
-- the server has named the account of a later sign-in:
-- - the same account on the same server (one fingerprint, Transport.identity):
--   its books join that sign-in's queue, with their partials (takeOver);
-- - another one: the queue ends, partials included;
-- - no answer, or a queue saved without a fingerprint: it stays as it is.
-- A new address, a name or the sign-in itself proves nothing. A queue whose
-- sign-in was not refused was left by a sign-out that Fern could not finish (a
-- crash): it ends as soon as it is seen.
-- kept: as storedQueues gives them, key being the earlier sign-in's folder, with
-- taken = its books are in the new queue, only the file is left; nothing until
-- the first look.
local function keptQueues()
    if kept then return kept end
    kept = {}
    for _, item in ipairs(storedQueues()) do
        -- A sign-in this Fern has seen has its queue in memory.
        if not states[item.key] then kept[#kept + 1] = item end
    end
    return kept
end

local function removeKeptFile(item)
    local removed, _, errno = os.remove(item.path)
    return removed or errno == 2 -- ENOENT
end

local function endKept(item)
    for _, queued in ipairs(item.saved.books) do
        local book = savedBook(queued, {})
        if book then removePartial(partialPath(queued.folder, book.uuid, item.key)) end
    end
    return removeKeptFile(item)
end

-- A partial gets the new sign-in's name, its checkpoint first: a partial without
-- one is downloaded from the start, never resumed. Whatever can't be moved goes.
-- Safe to run again after a crash at any point.
local function movePartial(old, new)
    if lfs.attributes(new, "mode") ~= "file" and lfs.attributes(old, "mode") == "file"
            and (lfs.attributes(old .. ".resume", "mode") ~= "file" or os.rename(old .. ".resume", new .. ".resume")) then
        os.rename(old, new)
    end
    removePartial(old)
end

-- The books of a kept queue join the verified account's queue, last and in their
-- order. The new queue is on storage before a partial moves, and the old file goes
-- last: after a crash in between, the next start does the rest from the old file.
-- Returns whether the old file is gone.
local function takeOver(state, item)
    local listed, added, partials = listedBooks(state), {}, {}
    local earlier = readJSON(cache_root .. item.key .. "/downloads.json") or {}
    local function onKobo(record)
        return type(record) == "table" and type(record.path) == "string"
            and lfs.attributes(record.path, "mode") == "file"
    end
    for _, queued in ipairs(item.saved.books) do
        local book = savedBook(queued, listed)
        if book then
            local uuid = book.uuid
            local entry, done = state[downloadKey(uuid)], finishedDownload(uuid)
            if not entry and done then
                -- Interrupted after the file was in its place, as in restoreQueue.
                local ok, problem = pcall(finishDownload, state, book, done)
                if not ok then logger.warn("Storyteller Home: could not finish a download:", problem) end
            elseif not entry and (removedBooks()[uuid]
                    or not onKobo(state.downloads[uuid]) and not onKobo(earlier[uuid])) then
                entry = newEntry(state, book, queued.folder)
                state[entry.kind] = entry
                download_queue[#download_queue + 1] = entry
                added[#added + 1] = entry
            end
            partials[#partials + 1] = { old = partialPath(queued.folder, uuid, item.key), entry = entry, folder = queued.folder }
        end
    end
    if added[1] then
        saveQueue(state, true)
        if state.queue_unsaved then
            -- Not now: the old file still has them, for the next safe point.
            for _, entry in ipairs(added) do leaveQueue(entry) end
            return false
        end
    end
    item.taken = true
    for _, partial in ipairs(partials) do
        local entry = partial.entry
        if entry and entry.waiting and entry.folder == partial.folder then
            movePartial(partial.old, entry.partial)
        else
            removePartial(partial.old)
        end
    end
    local gone = removeKeptFile(item)
    logger.info("Storyteller Home: the same account signed in again; the download queue goes on")
    for _, entry in ipairs(added) do
        redrawBadge(state, entry.book.uuid)
        notifyBook(state, entry.book.uuid)
    end
    return gone
end

-- current: the signed-in account, or nothing. Runs at the queue's safe points.
function settleKept(current)
    local list = keptQueues()
    for index = #list, 1, -1 do
        local item = list[index]
        local account, known = item.saved.account, current and current.identity
        local gone = false
        if item.taken then
            gone = removeKeptFile(item)
        elseif item.saved.refused == false or known and type(account) == "string" and account ~= known then
            gone = endKept(item)
        elseif known and account == known then
            -- A restart may have left only the old queue as proof.
            rememberAccount(item.key, account)
            gone = takeOver(current, item)
        end
        if gone or item.taken then
            local state = states[item.key]
            if state and state.kept_queue == item then state.kept_queue, state.queue_unsaved = nil, nil end
        end
        if gone then table.remove(list, index) end
    end
end

-- Fern closes. A taken over queue whose old file could not be removed: once more,
-- or a book taken out of the new queue since could come back. Nothing is settled
-- after this, because the queue in memory is emptied.
function finishTakenOver()
    for _, item in ipairs(kept or {}) do
        if item.taken then removeKeptFile(item) end
    end
    kept = {}
end

-- The server named the account of this sign-in: saved with its queue, also with one
-- that is kept by now.
local function learnIdentity(state, account)
    if state.identity or type(account) ~= "string" then return end
    state.identity = account
    rememberAccount(state.key, account)
    local item = state.kept_queue
    if item then item.saved.account = account end
    if item or hasQueue(state) then saveQueue(state, item ~= nil) end
end

-- The first report from the worker settles the check. A later download
-- result must not repeat the save, even if the first save has already ended.
local function resumePositionSave(state, entry)
    if entry then
        if not entry.asks_identity then return end
        entry.asks_identity = nil
    end
    if not state.save_after_identity then return end
    state.save_after_identity = nil
    if accountState() == state and not pcall(savePositions, state) then
        logger.warn("Storyteller Home: could not start saving waiting positions")
    end
end

-- A kept queue may be this account's: ask the server, in a worker, so nobody
-- waits. A download asks by itself (launchDownload). Only on connected Wi-Fi, and
-- once for a connection or a catalog refresh. An answer that arrives after another
-- sign-in names the earlier one: it settles only that one's kept queue.
-- own: another sign-in is about to replace this one, whose queue needs its name.
-- A successful catalog is a contact even when there are no downloads.
function askIdentity(state, own, contact)
    if state.identity or state.sign_in_expired or not own and state.identity_asked == catalog_context
            or checkingIdentity(state) or not Transport.identity
            or not NetworkMgr:isConnected() then
        return
    end
    local wanted = contact or own and hasQueue(state)
    for _, item in ipairs(keptQueues()) do wanted = wanted or not item.taken and type(item.saved.account) == "string" end
    if not wanted then return end
    state.identity_asked = catalog_context
    startJob(state, "identity_job", nil, function()
        return { account = (Transport.identity(state.settings)) }
    end, nil, function(result)
        learnIdentity(state, result and result.account)
        if state.identity and (state.kept_queue or accountState() == state) then continueQueue() end
        resumePositionSave(state)
    end)
end

-- The download queue belongs to one sign-in: signing out, or signing in as
-- someone else, ends it, saved copy and running download included. Its partials
-- and resume checkpoints are discarded, the waiting books' and the running
-- download's: another sign-in names its partials differently, so nothing would
-- resume them or count them. The running one goes only after its worker has
-- stopped, and never a file a live worker still writes. The queue of a sign-in
-- the server refused, or one of Home's windows replaced, is kept instead (above).
function endOtherQueues()
    local current = accountState()
    local ended, partials = {}, {}
    for _, entry in ipairs(download_queue) do
        local state = entry.state
        if state ~= current and state.refused and not state.kept_queue then
            local item = { key = state.key, path = queueFile(state), saved = queueRecord(state) }
            table.insert(keptQueues(), item)
            state.kept_queue = item
            -- The queue changed after the refusal, with an ordinary save.
            if not state.queue_durable then saveQueue(state, true) end
        end
    end
    for index = #download_queue, 1, -1 do
        local entry = download_queue[index]
        if entry.state ~= current then
            local keep = entry.state.kept_queue
            dropTry(entry)
            table.remove(download_queue, index)
            if entry.waiting then
                if entry.state[entry.kind] == entry then entry.state[entry.kind] = nil end
                if not keep then partials[#partials + 1] = entry.partial end
            else
                -- Stops and reaps the worker, then removes its partial.
                stopJob(entry, not keep)
            end
            if keep then entry.state.sign_in_expired = nil else ended[entry.state] = true end
        end
    end
    for _, partial in ipairs(partials) do
        local owned = false
        for job in pairs(jobs) do owned = owned or job.partial == partial end
        if not owned then removePartial(partial) end
    end
    for state in pairs(ended) do
        state.sign_in_expired, state.sign_in_notice = nil, nil
        saveQueue(state) -- no book is left: the saved copy goes
    end
    return current
end

-- What a download has left to fetch. A checkpoint can be reused only with a
-- saved server validator.
local function remainingBytes(partial, size)
    return math.max(0, size - checkpointBytes(partial))
end

-- A finished worker's result is published once. Whatever the publish step did,
-- even when it raised an error (the sidecar could not be written, for example),
-- a book that is still in the queue and does not wait for its connection leaves
-- it, saved copy included, as a failed download. Otherwise it would stay first
-- and be downloaded again, round after round, with sleep held off. A file that
-- was already moved into Home stays, and Home is drawn again to show it.
local function publishOnce(entry, publish)
    return function(result)
        local ok, err = pcall(publish, result)
        if queueIndex(entry) and not entry.waiting then
            local state, uuid = entry.state, entry.book.uuid
            leaveQueue(entry)
            queueChanged(state, math.huge) -- saved before any sheet is told
            pcall(function()
                queueChanged(state, 1)
                noticeFailure(state, entry.book, _("Couldn’t save the downloaded book."))
                local record, view = state.downloads[uuid], currentView(state)
                if view and record and lfs.attributes(record.path, "mode") == "file" then view:rebuild(false) end
            end)
        end
        -- Let the download finish recording the book and restoring its
        -- settings before the independent Sync reads any waiting positions.
        resumePositionSave(entry.state, entry)
        if not ok then error(err, 0) end
    end
end

-- Start the worker for the first book in the queue: its entry becomes the
-- running job. again: this start is the spaced try after a lost connection,
-- which counts; every other start (an event, a tap, the queue moving on) begins
-- a new count.
local function launchDownload(entry, again)
    local state, book, folder, partial = entry.state, entry.book, entry.folder, entry.partial
    local uuid, key = book.uuid, entry.kind
    local refusal = state.refused
    -- Whose queue this is, asked once for a connection or a catalog refresh until
    -- the server names the account, as askIdentity does: a server that doesn't
    -- answer must not hold up every start and every try.
    local ask = not state.identity and not state.identity_job and state.identity_asked ~= catalog_context
    entry.asks_identity = ask
    if ask then state.identity_asked = catalog_context end
    dropTry()
    entry.tries = again and (entry.tries or 0) + 1 or 0
    entry.furthest = math.max(entry.furthest or 0, checkpointBytes(partial))
    entry.waiting, entry.lost_connection, entry.spent, entry.context = nil, nil, nil, catalog_context
    os.remove(finishedFile(uuid)) -- left by an earlier download of this book
    holdRunningSleepTimer()
    local function progress(path)
        -- Signed out while it runs: the queue ends within a poll.
        if accountState() ~= state then
            endOtherQueues()
            return
        end
        local downloaded = readJSON(path .. ".progress")
        if not downloaded then
            if entry.asks_identity and lfs.attributes(path .. ".identity-checked", "mode") == "file" then
                resumePositionSave(state, entry)
            end
            return
        end
        if downloaded.account and not state.identity then
            learnIdentity(state, downloaded.account)
            settleKept(state)
        end
        resumePositionSave(state, entry)
        if downloaded.accepted then acceptSignIn(state, refusal) end
        local value = downloaded.label
        local job = state[key]
        if job and value ~= job.progress_label then
            job.progress_label = value
            redrawBadge(state, uuid)
            notifyBook(state, uuid)
        end
    end
    local started = startJob(state, key, partial, function(path)
        -- accepted: this download received data, so the server takes the sign-in.
        local account, label, accepted, sent
        local function report()
            -- Save battery on slow transfers. A failed write must still retry.
            if sent and sent.label == label and sent.account == account and sent.accepted == accepted then return end
            local update = { label = label, account = account, accepted = accepted }
            if writeJSON(path .. ".progress", update) then sent = update end
        end
        if ask then
            -- No answer, or an error here, changes nothing for the download.
            local asked, named = pcall(Transport.identity, state.settings)
            account = asked and named or nil
            if account then
                report()
            else
                -- Sync can save places from this sign-in even without a name.
                writeWhole(path .. ".identity-checked", "checked")
            end
        end
        local updated = 0
        local ok, extension, failure = Transport.download(state.settings, book, partial, function(bytes, total)
            local now = os.time()
            if updated == now then return end
            updated = now
            label = total and total > 0 and (math.min(99, math.floor(bytes * 100 / total)) .. "%")
                or (math.floor(bytes / 1048576) .. "M")
            report()
        end, function()
            accepted = true
            report()
        end)
        if ok then
            local placed, done = pcall(placeFile, book, folder, partial, extension)
            if placed then
                done.account, done.accepted = account, accepted
                return done
            end
            logger.warn("Storyteller Home: could not save a finished download:", Transport.redact(done, state.settings))
            return { error = _("Couldn’t save the downloaded book."), account = account, accepted = accepted }
        end
        -- No reply from the server ("offline", or "retry" after the one quiet
        -- retry) is a lost connection. An unusable sign-in is the queue's matter.
        -- Anything else is the download's own failure.
        return { error = extension, account = account, accepted = accepted,
            connection = failure == "offline" or failure == "retry",
            sign_in = failure == "login" or failure == "signed_out" }
    end, progress, publishOnce(entry, function(result)
        -- A worker that was stopped just after it moved the file has no result.
        local done = result and result.path and result or not result and finishedDownload(uuid) or nil
        if not done and accountState() ~= state then
            -- Queue cleanup will keep or discard it according to the sign-in
            -- that ended. A late failure must not change that decision.
            entry.waiting = true
            return
        end
        local view = currentView(state)
        learnIdentity(state, result and result.account)
        if result and result.accepted then acceptSignIn(state, refusal) end
        if result and result.connection then
            -- The connection was lost: the book stays first in the queue and is
            -- tried again on the next connection event. An event that came
            -- while this worker still ran counts (a wake that reconnects before
            -- the worker notices its dead connection): the queue then starts it
            -- again right after this. With no such event, Wi-Fi may never have
            -- gone away, so it is also tried again after a pause.
            local shown = entry.progress_label
            entry.waiting, entry.progress_label = true, nil
            entry.lost_connection = entry.context == catalog_context
            state[key] = entry
            logger.warn("Storyteller Home: download lost its connection; it stays first in the download queue")
            if entry.lost_connection then tryAgainLater(entry) end
            if shown then redrawBadge(state, uuid) end
            notifyBook(state, uuid)
            return
        end
        if result and result.sign_in then
            -- The sign-in expired, so every waiting book would be refused too.
            -- The queue stops with all of them, saved, until the server accepts
            -- the sign-in again (a catalog refresh) or a tap asks once more.
            local shown = entry.progress_label
            entry.waiting, entry.progress_label = true, nil
            state[key] = entry
            refuseSignIn(state, result.error)
            logger.warn("Storyteller Home: the sign-in expired; the download queue stops and is kept")
            if shown then redrawBadge(state, uuid) end
            notifyBook(state, uuid)
            noticeExpiredSignIn(state)
            return
        end
        if not done then
            -- Any other failure leaves the queue and is not tried again by itself.
            -- No result: the worker crashed or the kernel killed it. The partial
            -- and its resume checkpoint stay for the next tap.
            leaveQueue(entry)
            queueChanged(state, 1)
            local message = result and result.error or _("Couldn’t download the book.")
            logger.warn("Storyteller Home: download failed", message)
            noticeFailure(state, book, message)
            return
        end
        finishDownload(state, book, done)
        -- Saved after the book is recorded: a restart in between finds the book
        -- on the Kobo and leaves it out of the restored queue.
        leaveQueue(entry)
        -- The server answers: a book whose tries were used up may try again,
        -- after the others.
        renewSpent()
        queueChanged(state, 1)
        if view then view:rebuild(false) end
        notifyBook(state, uuid)
        if accountState() == state then
            showSign("download", book.title)
            startFullCovers(state)
        end
    end), entry)
    if started then
        notifyBook(state, uuid)
        return true
    end
    entry.waiting = true
    leaveQueue(entry)
    queueChanged(state, 1)
    noticeFailure(state, book, _("Couldn’t start the download."))
end

-- Start the first book in the queue when nothing runs: after a download ends,
-- after a tap, and (retry) on a connection event, when Fern opens or when the
-- spaced try of the book `again` is due. A book that lost its connection waits
-- for retry. One that cannot start is reported as failed and the queue moves
-- on. Nothing starts signed out, with an expired sign-in or without Wi-Fi.
function continueQueue(retry, again)
    local current = endOtherQueues()
    saveUnsavedQueues()
    settleKept(current)
    removeLeftovers(current)
    if not current or current.sign_in_expired then return end
    askIdentity(current)
    -- A connection event or a tap: every book has a new count.
    if retry and not again then renewSpent() end
    while not downloadRunning() do
        local entry = download_queue[1]
        if not entry or (entry.lost_connection and not retry) or not NetworkMgr:isConnected() then return end
        if launchDownload(entry, entry == again) then return end
    end
end

function Home:cancelDownload(uuid, account, expected)
    -- Sync can drop the edition while its Cancel download row is still open.
    if not account or account ~= self.state or account ~= accountState() then return end
    local job = account[downloadKey(uuid)]
    if not job or job ~= expected then return end
    newRun()
    if job.waiting then
        -- The connection was lost just before the tap, so the book waits for
        -- a new try. Canceling discards the partial download, as Remove from
        -- queue does.
        leaveQueue(job)
        removePartial(job.partial)
    elseif stopJob(job, true, true) then
        leaveQueue(job)
        -- Cancel download did not cancel Sync. Release the interrupted
        -- check for the catalog reply, or take it over if it already arrived.
        local catalog = account.catalog_job
        if job.asks_identity and (account.save_after_identity or catalog and catalog.receipt.requested) then
            account.identity_asked = nil
            if account.save_after_identity then
                askIdentity(account, false, true)
                if not checkingIdentity(account) then resumePositionSave(account) end
            end
        end
    else
        -- The worker won the race: its normal poll committed the verified file.
        return
    end
    queueChanged(account, 1)
    -- Off-page books have no badge: refresh nothing rather than the whole screen.
    if self.badges[uuid] and onScreen(self) then UIManager:setDirty(self.chooser.ui, "ui", self.badges[uuid], true) end
    notifyBook(account, uuid)
    continueQueue()
    return true
end

-- For the Home book sheet of a waiting book: how many books download before it
-- (the running one included), and whether it is already the next one.
function Home:queuePlace(entry)
    local index = queueIndex(entry)
    if not index or not entry.waiting then return end
    return index - 1, index <= (downloadRunning() and 2 or 1)
end

-- Remove from queue: the waiting book leaves the queue and its saved copy at
-- once. An earlier partial and its resume checkpoint are discarded, as Cancel
-- download does, unless a running job owns them.
function Home:removeFromQueue(uuid, account)
    local _, _, entry = self:resolveBook(uuid, account)
    if not entry or not entry.waiting then return end
    newRun()
    local index = leaveQueue(entry)
    local owned = false
    for job in pairs(jobs) do owned = owned or job.partial == entry.partial end
    if not owned then removePartial(entry.partial) end
    queueChanged(account, index or 1)
    if self.badges[uuid] and onScreen(self) then UIManager:setDirty(self.chooser.ui, "ui", self.badges[uuid], true) end
    notifyBook(account, uuid)
    continueQueue()
    return true
end

-- Download next: the waiting book moves ahead of the other waiting books. The
-- running download is not interrupted. A book it passes no longer waits for a
-- connection event: it would be first again after the moved book with nothing
-- to start it, although that download showed the connection is back.
function Home:downloadNext(uuid, account)
    local _, _, entry = self:resolveBook(uuid, account)
    if not entry or not entry.waiting then return end
    local index, front = queueIndex(entry), downloadRunning() and 2 or 1
    if not index or index <= front then return end
    newRun()
    account.sign_in_expired = nil -- ask once more
    table.remove(download_queue, index)
    table.insert(download_queue, front, entry)
    renewSpent()
    for passed = front + 1, index do
        download_queue[passed].lost_connection = nil
        dropTry(download_queue[passed])
    end
    queueChanged(account, front)
    continueQueue()
    return true
end

-- ── Partials nobody can go on from ──────────────────────────────────────
local function fileName(path)
    return path:match("[^/]*$")
end

-- The name partialPath gives: a book id (a UUID) and 12 digits of a SHA-256. Any
-- other name is the reader's own file.
local PARTIAL_NAME = ("^(%.storyteller%-(H8%-H4%-H4%-H4%-H12)%-(K12)%.part)(.*)$"):gsub("([HK])(%d+)", function(kind, count)
    return (kind == "H" and "%x" or "[%da-f]"):rep(tonumber(count))
end)

-- The hidden partials in a folder, name → { uuid, key }, also one that has only
-- its checkpoint left.
local function partialsIn(folder)
    local found = {}
    local listed, iterate, handle = pcall(lfs.dir, folder)
    if not listed or type(iterate) ~= "function" then return found end
    for name in iterate, handle do
        local partial, uuid, key, suffix = name:match(PARTIAL_NAME)
        if partial and (suffix == "" or suffix == ".resume" or suffix == ".resume.tmp") then
            found[partial] = { uuid = uuid, key = key }
        end
    end
    return found
end

-- The names of the partials a running or waiting download owns. By name, so two
-- spellings of one folder can't make an owned partial look like a leftover.
local function ownedPartials()
    local owned = {}
    for job in pairs(jobs) do
        if job.partial then owned[fileName(job.partial)] = true end
    end
    for _, queued in ipairs(download_queue) do owned[fileName(queued.partial)] = true end
    return owned
end

-- A tapped book downloads under the current sign-in's name, so its partials of an
-- earlier sign-in go before the free space is counted, a kept queue's included.
local function removeStalePartials(folder, uuid, current)
    local owned = ownedPartials()
    owned[fileName(current)] = true
    for name, partial in pairs(partialsIn(folder)) do
        if partial.uuid == uuid and not owned[name] then removePartial(folder .. "/" .. name) end
    end
end

-- A download that failed leaves the queue, and its partial waits for the next tap.
-- That tap may never come, or can't go on from it any more: after another sign-in,
-- which names its partials differently, when the book reached the Kobo another way or
-- left the server, or when a crash took the checkpoint. Nothing on screen tells of
-- such a hidden file, and it can be as large as the book, so it goes. What stays:
-- - a partial that a running or waiting download or a saved queue owns, and every one
--   of a sign-in whose queue file can't be read now: its queue may be back later;
-- - one of the current sign-in with a checkpoint: a tap on its book goes on from it.
-- Looked for once for each sign-in Fern sees, signed out included, so also when Fern
-- opens, and after a catalog refresh. on_server: the books that refresh named; only
-- it can tell that a book is gone, never an empty answer. Never as Fern closes.
local leftovers_account

local function findLeftovers(current, on_server)
    local owned = ownedPartials()
    local stored, unread = storedQueues()
    if not unread then return {} end
    -- Kept queues, and whatever any queue file on storage names at this moment.
    for _, queues in ipairs({ keptQueues(), stored }) do
        for _, item in ipairs(queues) do
            for _, queued in ipairs(item.saved.books) do
                if type(queued) == "table" and type(queued.uuid) == "string" then
                    owned[fileName(partialPath("", queued.uuid, item.key))] = true
                end
            end
        end
    end
    -- Where downloads go: Home, the folder a removed book had, and the folders of
    -- the books downloaded so far, for a Home folder that was changed since.
    local folders = {}
    local function add(folder)
        if type(folder) == "string" and folder ~= "" then folders[folder:gsub("(.)/+$", "%1")] = true end
    end
    add(require("apps/filemanager/filemanagerutil").getHomeFolder())
    for _, record in pairs(removedBooks()) do add(parentFolder(record.path)) end
    for _, record in pairs(current and current.downloads or {}) do
        if type(record) == "table" and type(record.path) == "string" then add(parentFolder(record.path)) end
    end
    local view = current and currentView(current)
    local function wanted(uuid)
        if on_server and next(on_server) and not on_server[uuid] then return false end
        -- As a tap sees it: no download starts for a book that is on the Kobo.
        local record = current.downloads[uuid]
        local path = view and select(2, view:resolveBook(uuid, current)) or type(record) == "table" and record.path
        return not path or lfs.attributes(path, "mode") ~= "file"
    end
    local leftovers = {}
    for folder in pairs(folders) do
        for name, partial in pairs(partialsIn(folder)) do
            local path = folder .. "/" .. name
            if not owned[name] and not unread[partial.key] and not (current and partial.key == current.key:sub(1, 12)
                    and Transport.canResume(path) and wanted(partial.uuid)) then
                leftovers[#leftovers + 1] = path
            end
        end
    end
    return leftovers
end

function removeLeftovers(current, on_server)
    local account = current and current.key or ""
    if leftovers_account == account and not on_server then return end
    leftovers_account = account
    local ok, leftovers = pcall(findLeftovers, current, on_server)
    if not ok then
        logger.warn("Storyteller Home: could not look for old partial downloads:", leftovers)
        return
    end
    for _, partial in ipairs(leftovers) do removePartial(partial) end
    if leftovers[1] then logger.info("Storyteller Home: removed partials nothing can go on from:", #leftovers) end
end

-- queue_first: Retry of "Download failed". Without a connection the book is queued
-- all the same and waits there, whatever becomes of the connection asked for.
function Home:startDownload(uuid, account, queue_first)
    local book, path, job = self:resolveBook(uuid, account)
    if not book or path or job then return end
    local state = account
    local connected = NetworkMgr:isConnected()
    if not connected and not queue_first then
        NetworkMgr:willRerunWhenConnected(function()
            if self.visible() then self:startDownload(uuid, account) end
        end)
        return
    end
    local entry = newEntry(state, book, removedFolder(uuid) or self.chooser.path)
    removeLeftovers(state) -- after a sign-in made in a book, this tap can come first
    removeStalePartials(entry.folder, book.uuid, entry.partial)
    local free = select(2, FFIUtil.df(entry.folder))
    -- Space the running download and the waiting books still need.
    local reserved = 0
    for _, queued in ipairs(download_queue) do
        if queued.waiting then
            reserved = reserved + remainingBytes(queued.partial, queued.expected_size)
        else
            reserved = reserved + math.max(0, queued.expected_size - (lfs.attributes(queued.partial, "size") or 0))
        end
    end
    if free and free < reserved + remainingBytes(entry.partial, book.file_size) + 24 * 1024 * 1024 then
        self:noticeDownload(book, _("There is not enough space to download this book."))
        return
    end
    newRun()
    state.sign_in_expired = nil -- ask once more
    state[entry.kind] = entry
    -- Last, but before the books whose tries are used up.
    local place = #download_queue + 1
    while place > 1 and download_queue[place - 1].spent do place = place - 1 end
    table.insert(download_queue, place, entry)
    if state.download_errors then state.download_errors[uuid] = nil end
    queueChanged(state, place)
    redrawBadge(state, uuid)
    -- A tap also retries a first book that waits for its connection.
    continueQueue(true)
    -- The connection event starts the queue, so there is nothing to run again.
    if not connected then NetworkMgr:willRerunWhenConnected(function() end) end
end

-- Fern opened: an interrupted Remove download is settled, then the saved download
-- queue goes on if Wi-Fi is already connected.
queue_tick_pending = true
UIManager:nextTick(function()
    local ok, problem = pcall(settleRemoved)
    if not ok then logger.warn("Storyteller Home: could not settle the removed downloads:", problem) end
    continueQueueAfterEvent()
end)

-- The lists on Home's shelves (2-fern-collections.lua) take a book that is away out of its note.
Home.removedBooks, Home.saveRemovedBooks = removedBooks, saveRemovedBooks
return Home
