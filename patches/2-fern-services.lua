-- Service-specific pages. The common dialogs own keyboard layout, messages,
-- filters, choices and text viewers. Keep the native editors and callbacks.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local function load(name, file)
    local ok, module = pcall(function() return package.loaded[name] or dofile(dir .. file .. ".lua") end)
    if ok then return module end
end
local H = load("fern_plugin", "FernPlugin")
local C = load("fern_catalog_windows", "FernCatalogWindows")
local F = load("fern_file_actions", "FernFileActions")
local W = package.loaded.fern_window
if not (C and W and F and F.page and F.opening and F.listing) then return end
local Wait = load("fern_wait", "FernWait")
local Transfer = load("fern_cloud_transfer", "FernCloudTransfer")
local UI = require("ui/uimanager")
local patch = require("userpatch")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")
local T = require("ffi/util").template

local function stock(fn, path)
    return type(fn) == "function" and debug.getinfo(fn, "S").source:sub(-#path) == path
end

-- Do not let a delayed response from a previous book, server or request
-- create a question, or move the book by the automatic sync strategy.
local active
local function usable(Client)
    return type(Client) == "table" and type(Client.get_progress) == "function"
end
local function prepareClient()
    local ok, Client = pcall(require, "KOSyncClient")
    if not ok or not usable(Client) then return end
    if not Client._fern_positions then
        Client._fern_positions = true
        local get = Client.get_progress
        function Client:get_progress(user, key, digest, callback)
            if not active then return get(self, user, key, digest, callback) end
            local req = C.request(active)
            return get(self, user, key, digest, function(success, body)
                if req.replied or not req:valid() then return end
                req.replied = true
                return callback(success, body)
            end)
        end
    end
    return true
end

patch.registerPatchPluginFunc("kosync", function(plugin)
    local close = H and H.get(plugin, "onCloseWidget")
    if not close or type(plugin.getLastProgress) ~= "function" or not stock(plugin.getProgress, "/kosync.koplugin/main.lua") then return end
    if package.loaded.KOSyncClient and not usable(package.loaded.KOSyncClient) then return end
    plugin.title = _("Progress sync")
    local pull = plugin.getProgress
    function plugin:getProgress(...)
        if not self.settings.username or not self.settings.userkey then return pull(self, ...) end
        if not prepareClient() then return end
        local previous = active
        active = self
        local success, value = pcall(pull, self, ...)
        active = previous
        if not success then error(value, 0) end
        return value
    end
    H.replace(plugin, "onCloseWidget", function(self, ...)
        self._fern_pull = nil
        return close(self, ...)
    end)
end)
local function position(spec)
    if not stock(spec.ok_callback, "/kosync.koplugin/main.lua") then return end
    local owner = patch.getUpValue(spec.ok_callback, "self")
    local body = patch.getUpValue(spec.ok_callback, "body")
    local req = owner and owner._fern_pull
    if not (req and body and body.percentage and req:valid()) then return end
    local round = require("optmath").round
    return C.position(round(owner:getLastPercent()*100), round(body.percentage*100), function()
        req:accept(spec.ok_callback)
    end)
end
F.rule("confirm", "Sync to latest location %1% from device '%2'?", position)
F.rule("confirm", "Sync to previous location %1% from device '%2'?", position)

local function validBrowser(base)
    return base._manager and base._manager.opds_browser == base and UI:isWidgetShown(base)
end
local function changedFile()
    W.notice{ text = _("The file changed. It was not replaced.") }
end
local function run(base, list, single, sync)
    local request, current, redirect, changed = {}, nil, false, false
    local validItem = single and list[1].valid
    local queue = not single and not sync and base.download_list
    base._fern_run = request
    local function valid()
        return base._fern_run == request and validBrowser(base) and (not validItem or validItem())
            and (not queue or queue == base.download_list and UI:isWidgetShown(queue))
    end
    local job = { valid = valid, kind = single and "opdsdown" or "opdssync",
        title = _("Downloading…"), detail = single and list[1].file:match("[^/]+$") or nil }
    local done, failed, index, stop = {}, {}, 0, false
    local function finish()
        Wait.show(job, "closed")
        if not single then
            local count = C.removeCompleted(sync and base.pending_syncs or base.downloads, done)
            if count > 0 then
                base._manager.updated = true
                if not sync then
                    base.download_list_updated = true
                    if valid() then base:updateDownloadListItemTable() end
                end
                if not stop and valid() and #failed == 0 then
                    W.notice{ title = _("Download complete"),
                        text = T(_.ngettext("1 book downloaded", "%1 books downloaded", count), count) }
                end
            end
        end
        if not valid() or stop then return end
        if single and changed then return changedFile() end
        if #failed > 0 then
            local report = C.failure(single, failed[1].file, redirect)
            report.valid = valid
            Wait.show(report, "failed", function(id)
                if id == "retry" and valid() then
                    if single then
                        local item = failed[1]
                        base:checkDownloadFile(item.file, item.url, item.username, item.password, item.callback)
                    elseif sync then
                        base:downloadPendingSyncs()
                    else
                        base:confirmDownloadDownloadList()
                    end
                end
            end)
        elseif single and done[list[1]] and list[1].callback then
            list[1].callback(list[1].file)
        end
    end
    local function stopTransfer()
        stop = true
        if current then current:cancel() end
    end
    local function nextFile()
        index = index + 1
        local item = list[index]
        if not item or stop or not valid() then return finish() end
        if not single then
            job.current, job.total = index-1, #list
            Wait.show(job, "running", function(id)
                if id == "cancel" then stopTransfer() end
            end)
        else
            Wait.show(job, "running")
        end
        -- A transfer must not hold off sleep. Invalidate before stopping
        -- the worker so a queued next file or result stays silent on wake.
        local window = job.window
        if window then
            -- FernWait clears job.window before retiring its own window.
            window.spec.onClose = function()
                if job.window == window then
                    job.window = nil
                    stopTransfer()
                end
            end
            function window:onSuspend()
                if base._fern_run ~= request then return end
                base._fern_run = nil
                stopTransfer()
                Wait.show(job, "closed")
            end
        end
        current = Transfer.start{
            path = item.file, valid = function() return not stop and valid() end,
            size = tonumber(item.filesize or item.size),
            canSave = single and item.canSave or Transfer.unchanged(item.file),
            download = function(path)
                -- Native error dialogs must never touch the display from the worker.
                UI.show = function() end
                if base:downloadFile(path, item.url, item.username, item.password) then return 200 end
            end,
            finish = function(state, reason)
                if reason == "redirect" then redirect = true end
                if reason == "changed" then changed = true end
                current = nil
                if state == "complete" then done[item] = true
                elseif state == "failed" then failed[#failed+1] = item end
                if stop or not valid() or index == #list then finish() else UI:nextTick(nextFile) end
            end,
        }
    end
    nextFile()
end

-- Keep the native pending list, the selected servers and all three
-- duplicate choices. A partial file is never evidence of completion.
local function pending(base)
    if not validBrowser(base) then return end
    local batch, duplicates, paths = {}, {}, { _("These files are already on the device:") }
    local chosen = base.sync_server_list or {}
    for _i, item in ipairs(base.pending_syncs) do
        if chosen[item.catalog] then
            if not base.sync_force and lfs.attributes(item.file) then
                duplicates[#duplicates+1] = item
                paths[#paths+1] = item.file
            else
                batch[#batch+1] = item
            end
        end
    end
    local function start()
        if #batch > 0 then run(base, batch, false, true) end
    end
    if #duplicates == 0 then return start() end
    local viewer
    local function answer(choice)
        return function()
            if not validBrowser(base) or not UI:isWidgetShown(viewer) then return end
            viewer:onClose()
            local ignored = {}
            for _i, item in ipairs(duplicates) do
                if choice == "skip" then
                    ignored[item] = true
                else
                    if choice == "copy" then
                        local util = require("util")
                        local folder, name = util.splitFilePathName(item.file)
                        util.makePath(folder .. "copies/")
                        item.file = folder .. "copies/" .. name
                    end
                    batch[#batch+1] = item
                end
            end
            C.removeCompleted(base.pending_syncs, ignored)
            base._manager.updated = true
            start()
        end
    end
    viewer = require("ui/widget/textviewer"):new{
        title = _("Duplicate files"), text = table.concat(paths, "\n"),
        buttons_table = { {
            { text = _("Do nothing"), callback = answer("skip") },
            { text = _("Overwrite"), callback = answer("replace") },
            { text = _("Download copies"), callback = answer("copy") },
        } },
    }
    UI:show(viewer)
end

local function transfers(B)
    if not (Wait and Transfer and stock(B.checkDownloadFile, "/opds.koplugin/opdsbrowser.lua")
            and stock(B.downloadDownloadList, "/opds.koplugin/opdsbrowser.lua")) then return end
    if stock(B.downloadPendingSyncs, "/opds.koplugin/opdsbrowser.lua") then B.downloadPendingSyncs = pending end
    function B:checkDownloadFile(path, url, username, password, callback)
        if not validBrowser(self) then return end
        local validItem
        if type(callback) == "function" then
            local remove = patch.getUpValue(callback, "remove_item")
            if remove then
                local viewer = patch.getUpValue(remove, "textviewer")
                local row = patch.getUpValue(remove, "item")
                local queue = patch.getUpValue(remove, "self")
                validItem = function()
                    return queue and queue == self.download_list and row and queue.item_table[row.idx] == row
                        and viewer and UI:isWidgetShown(viewer)
                end
            end
        end
        local canSave, old = Transfer.unchanged(path)
        local function start()
            if validBrowser(self) and (not validItem or validItem()) then
                if not canSave() then return changedFile() end
                run(self, { { file = path, url = url, username = username, password = password,
                    callback = callback, valid = validItem, canSave = canSave } }, true)
            end
        end
        if not old then return start() end
        W.question{ title = _("Replace file?"), consequence = path:match("[^/]+$"),
            primary = W.primary(_("Replace"), start) }
    end
    function B:downloadDownloadList()
        if not validBrowser(self) or not self.download_list or not UI:isWidgetShown(self.download_list) then return end
        local list = {}
        for i, item in ipairs(self.downloads) do list[i] = item end
        run(self, list)
    end
    -- A delayed join cannot authorize a list that replaced the one shown.
    if stock(B.confirmDownloadDownloadList, "/opds.koplugin/opdsbrowser.lua") then
        function B:confirmDownloadDownloadList()
            local queue, snapshot = self.download_list, {}
            for i, item in ipairs(self.downloads) do snapshot[i] = item end
            local function start()
                if not validBrowser(self) or queue ~= self.download_list or #snapshot ~= #self.downloads then return end
                for i, item in ipairs(snapshot) do if self.downloads[i] ~= item then return end end
                self:downloadDownloadList()
            end
            W.question{ title = _("Download all books?"), consequence = _("Existing files will be overwritten."),
                primary = W.primary(_("Download"), function()
                    require("ui/network/manager"):runWhenConnected(start)
                end) }
        end
    end
    if not stock(B.checkSyncDownload, "/opds.koplugin/opdsbrowser.lua") then return end
    local original, parse = B.checkSyncDownload, B.parseFeed
    function B:parseFeed(...)
        local value = parse(self, ...)
        if self.sync and not value then self._fern_list_failed = true end
        return value
    end
    function B:checkSyncDownload(idx)
        if not self.settings.sync_dir then return original(self, idx) end
        local server = idx and self.servers[idx-1]
        if idx and not server then return end
        local job = { kind = "opdslists", title = _("Synchronizing lists…"),
            valid = function() return validBrowser(self) and (not idx or self.servers[idx-1] == server) end }
        Wait.show(job, "running")
        UI:forceRePaint()
        self.sync, self._fern_list_failed = true, false
        self.sync_server_list = {} -- pending entries for other catalogs stay queued
        local ok = pcall(function()
            if server then return self:fillPendingSyncs(server) end
            for _i, entry in ipairs(self.servers) do
                if entry.sync then self:fillPendingSyncs(entry) end
            end
        end)
        self.sync = false
        if not ok or self._fern_list_failed then
            job.failure, job.retry = _("Couldn’t sync the lists."), true
            job.help = _("Check Wi-Fi, then tap Retry.")
            Wait.show(job, "failed", function(id)
                if id == "retry" then
                    require("ui/network/manager"):runWhenConnected(function()
                        if job.valid() then self:checkSyncDownload(idx) end
                    end)
                end
            end)
            return
        end
        Wait.show(job, "closed")
        if #self.pending_syncs > 0 then self:downloadPendingSyncs()
        else W.notice{ text = _("Up to date!") } end
    end
end

patch.registerPatchPluginFunc("opds", function(plugin)
    local launch = H and H.get(plugin, "onShowOPDSCatalog")
    if not launch then return end
    local B = patch.getUpValue(launch, "OPDSBrowser")
    if type(B) ~= "table" or B._fern_services or not stock(B.init, "/opds.koplugin/opdsbrowser.lua") then return end
    for _i, name in ipairs{ "showOPDSMenu", "showCatalogMenu", "showDownloads", "showDownloadList",
            "showFacetLinkList", "searchCatalog", "updateCatalog", "checkSyncDownload", "parseFeed",
            "fillPendingSyncs", "downloadPendingSyncs", "downloadFile", "onNextPage" } do
        if type(B[name]) ~= "function" then return end
    end
    B._fern_services = true
    local init = B.init
    function B:init(...)
        if not self._fern_view then
            local view = C.view("opds")
            -- Keys and swipes already fetch through the native handler.
            -- Route only the pager's forward tap through it too.
            function view.pager_go(to)
                if to == self.page + 1 then return self:onNextPage() end
                return self:onGotoPage(to)
            end
            F.page(self, view)
        end
        return init(self, ...)
    end
    -- The old anchors belonged to a title bar that is no longer painted.
    for _method, method in ipairs{ "showOPDSMenu", "showCatalogMenu" } do
        F.opening(B, method, function(spec, base)
            local map = {}
            for _line, line in ipairs(spec.buttons) do
                for _button, button in ipairs(line) do
                    local text = button.text
                    local label = text:gsub("^[\239][\128-\191][\128-\191] ", "")
                    local glyph = label == _("Add catalog") and "plus" or label == _("Search") and "search" or "list"
                    map[text] = { label = label, icon = dir .. "kobo-menu-icons/ink/" .. glyph .. ".svg" }
                end
            end
            return F.buttons(spec, { title = base.catalog_title or base.title, map = map })
        end)
    end
    F.opening(B, "showDownloads", C.book)
    F.listing(B, "showDownloadList", "ui/widget/menu", function() return C.view("downloads") end)
    F.listing(B, "showFacetLinkList", "ui/widget/menu", function() return C.view("filters") end)
    transfers(B)
    -- A delayed network join must not reopen a closed catalog.
    for _method, method in ipairs{ "searchCatalog", "updateCatalog", "checkSyncDownload" } do
        local native = B[method]
        B[method] = function(self, ...)
            if validBrowser(self) then return native(self, ...) end
        end
    end
end)

patch.registerPatchPluginFunc("calibre", function(plugin)
    local launch = H and H.get(plugin, "onCalibreSearch")
    if not launch then return end
    local search = patch.getUpValue(launch, "CalibreSearch")
    if type(search) ~= "table" or search._fern_services or type(search.switchResults) ~= "function" or not stock(search.browse, "/calibre.koplugin/search.lua") then return end
    search._fern_services = true
    F.listing(search, "browse", "ui/widget/booklist", function() return C.view("calibre") end)
    local switch = search.switchResults
    function search:switchResults(items, title, ...)
        self.search_menu._fern_title = title or _("Search results")
        return switch(self, items, title, ...)
    end
end)

local KV = require("ui/widget/keyvaluepage")
local new = KV.new
function KV:new(spec)
    if self == KV and spec and (spec.title == _("RSS/Atom feeds") or spec.title == _("Edit Feed"))
            and stock(spec.callback_return, "/newsdownloader.koplugin/main.lua") then
        local menu = C.feeds(spec)
        if menu then return menu end
    end
    return new(self, spec)
end

local Multi = require("ui/widget/multiinputdialog")
local init = Multi.init
function Multi:init(...)
    if self.fields and self.title == _("Wallabag settings") and self.fields[5] then
        self.fields[3].text_type = "password"
    elseif self.fields and self.fields[4] and (self.title == _("Add OPDS catalog") or self.title == _("Edit OPDS catalog")) then
        self.title = self.title == _("Add OPDS catalog") and _("Add catalog") or _("Edit catalog")
        self.fields[1].description, self.fields[2].description = _("Name"), _("Address")
    end
    return init(self, ...)
end
F.rule("input", "Set a password for calibre wireless server", function() return { text_type = "password" } end)
F.rule("input", "HTTP auth password", function() return { text_type = "password" } end)
F.rule("input", "Search OPDS catalog", function() return { title = _("Search catalog") } end)
F.rule("info", { text = _("Registered to KOReader server.") }, function(spec)
    return F.notice(spec, { title = _("Progress sync account created") })
end)
F.rule("info", { text = _("Logged in to KOReader server.") }, function(spec)
    return F.notice(spec, { title = _("Signed in to Progress sync") })
end)
-- Keep native alerts and their actions. Remove credentials from addresses before
-- the shared dialog lays out the text, including both redirect endpoints.
F.rule("confirm", [[Could not process some feeds.
Unsupported format in: %1. Please
review your feed configuration file.]], function(spec) spec.text = C.publicText(spec.text) end)
for _i, message in ipairs{
    "The catalog has been permanently moved. Please update catalog URL to '%1'.",
    "Cannot get catalog info from %1",
    "Cannot get catalog. Server response status: %1.",
    "Insecure HTTPS → HTTP downgrade attempted by redirect from:\n\n'%1'\n\nto\n\n'%2'.\n\nPlease inform the server administrator that many clients disallow this because it could be a downgrade attack.",
} do
    F.rule("info", message, function(spec) spec.text = C.publicText(spec.text) end)
end
F.installRules()
return C
