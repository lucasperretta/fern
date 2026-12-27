-- The two cloud browsers keep their own settings, provider and folder pickers.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok, C = pcall(dofile, dir .. "FernCloudTransfer.lua")
if not ok or not C then return end
local loaded, F = pcall(function() return package.loaded.fern_file_actions or dofile(dir .. "FernFileActions.lua") end)
if not loaded or not (F and F.page and F.opening and F.window) then return end
local W = package.loaded.fern_window
local UI = require("ui/uimanager")
local userpatch = require("userpatch")
local lfs = require("libs/libkoreader-lfs")
local util = require("util")
local _ = require("gettext")
local T = require("ffi/util").template
local function icon(id) return dir .. "kobo-menu-icons/ink/" .. id .. ".svg" end
local function show(w) UI:show(w); return w end

local function reader(base, path, plus)
    if (plus or G_reader_settings:isTrue("show_unsupported"))
            and not require("document/documentregistry"):hasProvider(path) then return end
    return function()
        if not UI:isWidgetShown(base) then return end
        if plus then
            base:onClose()
            require("apps/filemanager/filemanagerutil").openFile(base._manager.ui, path, nil, true)
        else
            UI:broadcastEvent(require("ui/event"):new("SetupShowReader"))
            base:onClose()
            require("apps/reader/readerui"):showReader(path)
        end
    end
end

local function transfer(base, item, plus, path, name)
    local token = {}
    base._fern_request = token
    local provider, location = base.provider, base.paths[#base.paths]
    local function valid()
        return base._fern_request == token and UI:isWidgetShown(base)
            and base.paths[#base.paths] == location and provider == base.provider
            and (not plus or provider.base == base)
    end
    local function request()
        if not valid() then return end
        local canSave, old = C.unchanged(path)
        local function start()
            if not valid() then return end
            local model = { name = name, size = tonumber(item.filesize) }
            local job, window
            local function cancel() if job then job:cancel() end end
            window = C.progress(model, cancel)
            window.spec.onClose = cancel
            show(window)
            function window:onSuspend()
                if base._fern_request == token then base._fern_request = nil end
                cancel()
                self:close()
            end
            job = C.start{
                path = path, size = model.size, valid = valid, download = C.provider(base, item, plus),
                canSave = canSave, allowEmpty = plus,
                progress = function(n) model.bytes = n; window:refresh() end,
                finish = function(state)
                    window:close()
                    if valid() then
                        show(C.result(name, state, request, state == "complete" and reader(base, path, plus)))
                    end
                end,
            }
        end
        if not old then return start() end
        W.question{ title = _("Replace file?"), consequence = name, primary = W.primary(_("Replace"), start) }
    end
    request()
end

-- These values are owned by the original folder and filename callbacks.
-- Read their live values after each edit, without parsing translated titles.
local function choices(spec, base, item)
    local plus = base.provider ~= nil
    local first, last = spec.buttons[1], spec.buttons[2]
    if not (first and first[2] and last and last[2] and last[2].text == _("Download")
            and C.provider(base, item, plus)) then return end
    local function field(key) return (userpatch.getUpValue(last[2].callback, key)) end
    if not field("filename") or not field("download_dir") or not field("startDownloadFile") then return end
    local function start()
        local name = field("filename")
        if not name:match("^[^/]+$") or name == "." or name == ".." or name:find("%z") then
            return W.notice{ title = _("Invalid filename"), text = _("Choose another filename.") }
        end
        local path = util.fixUtf8(field("download_dir"):gsub("/+$", "") .. "/" .. name, "_")
        transfer(base, item, plus, path, name)
    end
    local function edit(callback)
        return function()
            F.after(callback, function()
                if UI:isWidgetShown(base) then
                    local nextWindow = choices(spec, base, item)
                    if nextWindow then
                        if not plus then base.download_dialog = nextWindow end
                        show(nextWindow)
                    end
                end
            end)
        end
    end
    local win = F.window{ title = _("Download file"),
        blocks = function()
            return {
                { text = item.filesize and util.getFriendlySize(item.filesize) or _("N/A"), size = 34, fg = "muted" },
                { row = { label = _("Filename"), value = field("filename"), icon = icon("edit"),
                    run = edit(first[2].callback) } },
                { row = { label = _("Folder"), value = field("download_dir"), icon = icon("folder"),
                    chevron = true, run = edit(first[1].callback) } },
            }
        end,
        actions = { F.cancelAction(), W.primary(_("Download"), start) } }
    function win:setTitle() self:refresh() end
    return win
end

local function sync(spec, base, item)
    local server = base.servers and base.servers[item.server_idx] or item
    local remote, dest = server.sync_source_folder, server.sync_dest_folder
    local run = base.syncCloud or base.synchronizeCloud
    return F.window{ title = _("Folder sync"), blocks = function() return {
        { row = { icon = icon("cloud"), label = _("Remote folder"), value = remote == "" and "/" or remote or _("not set"),
            chevron = true, run = spec.buttons[1][1].callback } },
        { row = { icon = icon("folder"), label = _("Folder on the Kobo"), value = dest or _("not set"),
            chevron = true, run = spec.buttons[2][1].callback } },
    } end, actions = { F.cancelAction(nil, _("Close")), W.primary(_("Sync now"), function()
        if UI:isWidgetShown(base) then run(base, item) end
    end, remote ~= nil and dest ~= nil) } }
end

local function sortChoices(spec, base)
    if type(spec.callback) ~= "function" or not spec.values then return end
    local function back() if UI:isWidgetShown(base) then base:showPlusCloudDialog() end end
    return F.window{ title = _("Sort by"), actions = { F.cancelAction(back, _("Back")) },
        blocks = function()
            local rows = {}
            for i, option in ipairs(spec.values) do
                local key = option[2]
                rows[i] = { row = { label = option[1], selected = key == spec.current_value, run = function()
                    if UI:isWidgetShown(base) and key ~= spec.current_value then spec.callback(key) end
                end } }
            end
            return rows
        end }
end

local function actions(spec, base)
    local map = {
        [_("New folder")] = { icon = icon("plus"), rank = 1 },
        [_("Upload file")] = { icon = icon("upload"), rank = 2 },
        [_("Upload selected files")] = { icon = icon("upload"), rank = 3 },
        [_("Info")] = { icon = icon("info"), rank = 5 },
        [_("Return to server list")] = { icon = icon("back"), rank = 6 },
        [_("Return to cloud storage list")] = { icon = icon("back"), rank = 6 },
    }
    if base.collate then
        local by = base.collates[base.collate].text
        local label = T(_("Sort by: %1"), by)
        for _i, line in ipairs(spec.buttons) do
            for _j, button in ipairs(line) do
                if button.text == label then
                    F.opening(button, "callback", function(options) return sortChoices(options, base) end,
                        "ui/widget/buttonselector")
                end
            end
        end
        map[label] = { icon = icon("sort"), label = _("Sort by"), value = by,
            chevron = true, rank = 4 }
    end
    local server = base.servers and base.servers[base.server_idx]
    return F.buttons(spec, { title = server and server.name or _("Cloud storage"), map = map })
end

local view = { height = 132 }
function view.head(base)
    local path = base.paths and base.paths[#base.paths]
    local server = path and base.servers and base.servers[base.server_idx]
    local head = { title = server and server.name or base.title,
        right = { { icon = icon(base.remote_selected_files and "book-check" or path and base.type == "ftp" and "back" or "plus"),
            run = function() base:onLeftButtonTap() end, hold = function()
                if base.onLeftButtonHold then base:onLeftButtonHold() end
            end }, { icon = "x", run = function() base:onClose() end } } }
    if path then
        head.sub = path.url == "" and "/" or path.url
        head.left = { icon = icon("back"), run = function() base:onReturn() end, hold = function() base:onHoldReturn() end }
    end
    return head
end
function view.row(item, base)
    local server = item.server_idx or item.editable
    local file = item.is_file or item.type == "file"
    local detail = item.mandatory and tostring(item.mandatory)
    return { label = item.text, icon = icon(server and "cloud" or file and "file" or "folder"),
        sub = server and detail and detail:gsub("^★ ", "") or nil,
        selected = server and detail and detail:match("^★ ") or file and item.dim,
        chevron = not server and not file,
        value = not server and (item.filesize and util.getFriendlySize(item.filesize) or detail) or nil,
        run = function() base:onMenuSelect(item) end, hold = function() base:onMenuHold(item) end }
end
function view.empty(base)
    if #base.item_table == 0 then
        return { icon = icon("cloud"), title = next(base.paths) and _("No files") or _("No servers") }
    end
end

function C.paused(abort, continue)
    local primary = W.primary(_("Continue"), continue)
    primary.cancel = true -- Back continues, as in the native pause question.
    return W.frame{ title = _("Downloading paused"),
        body = _("Do you want to continue or abort downloading files?"),
        actions = { { label = _("Abort"), run = abort }, primary } }
end

function C.summary(text, state, timeout)
    if state == "stopped" then
        return W.frame{ title = _("Download stopped"), body = text .. "\n" .. _("The other files were not downloaded."),
            actions = { F.cancelAction(nil, _("Close")) } }
    end
    return W.frame{ title = _("Sync finished"), body = text, timeout = timeout }
end

-- Every selected file, including a folder sync, gets its own staging
-- folder. Pause still waits for the current file. Sleep stops it at once.
local function batch(base, list, folder, selected, legacy)
    local token, window, worker = {}
    local provider, location = base.provider, base.paths[#base.paths]
    local index, saved, failed, paused = 0, 0, 0, false
    base._fern_request = token
    local function valid()
        return base._fern_request == token and UI:isWidgetShown(base)
            and base.paths[#base.paths] == location and (legacy or provider.base == base and base.provider == provider)
            and (not selected or base.remote_selected_files == selected)
    end
    local function suspend()
        if base._fern_request == token then base._fern_request = nil end
        if worker then worker:cancel() end
        window.spec.onClose = nil
        window:close()
    end
    local function finish(state)
        if not valid() then return end
        base._fern_request = nil
        if selected and saved > 0 then
            if not next(selected) then base:toggleSelectMode() end
            base:openCloudServer(location.url)
        end
        local text = T(_.ngettext("Downloaded 1 file.", "Downloaded %1 files.", saved), saved)
        if failed > 0 then
            text = text .. "\n" .. T(_.ngettext("Could not download 1 file.", "Could not download %1 files.", failed), failed)
        end
        if selected and state ~= "stopped" then W.notice{ text = text }
        else show(C.summary(text, state, legacy and 3 or nil)) end
    end
    local function advance()
        if not valid() then return end
        if index == #list then return finish("sync") end
        if paused then
            paused = false
            window = C.paused(function() finish("stopped") end, advance)
            window.onSuspend = suspend
            return show(window)
        end
        index = index + 1
        local item = list[index]
        local path = folder:gsub("/+$", "") .. "/" .. item.text
        window = C.progress({name=item.text, index=index, total=#list}, function() paused = true end)
        -- Keep a visible window for Suspend until this file finishes.
        function window:onBack() paused = true; return true end
        window.onSuspend = suspend
        window.spec.onClose = suspend
        show(window)
        local download = legacy and function(temp)
            return require("apps/cloudstorage/dropboxapi"):downloadFile(item.url, base.password, temp)
        end or C.provider(base, item, true)
        worker = C.start{ path = path, size = tonumber(item.filesize or item.size), valid = valid,
            download = download, allowEmpty = not legacy, canSave = C.unchanged(path), finish = function(result)
                worker = nil
                window.spec.onClose = nil
                window:close()
                if not valid() then return end
                if result == "complete" then
                    saved = saved + 1
                    if selected then selected[item.url] = nil end
                else failed = failed + 1 end
                advance()
            end }
    end
    advance()
end

local function safeName(name)
    return type(name) == "string" and name ~= "." and name ~= ".." and name:match("^[^/]+$") and not name:find("%z")
end

-- Keep the provider's question and Choose folder callback. Only replace
-- the transfer behind Download, using the folder shown in this question.
local function selection(spec, base)
    if spec.choice2_text ~= _("Download") then return end
    local files, folder = base.remote_selected_files, base.settings:readSetting("download_dir") or G_reader_settings:readSetting("lastdir")
    local sizes = {}
    for _i, item in ipairs(base.item_table or {}) do if item.is_file then sizes[item.url] = item.filesize end end
    spec.choice2_callback = function()
        if base.remote_selected_files ~= files or not UI:isWidgetShown(base) then return end
        local list = {}
        for url in pairs(files) do
            local name = url:match("[^/]+$")
            if not safeName(name) then return W.notice{ text = _("Invalid filename") } end
            list[#list+1] = { url = url, text = name, filesize = sizes[url] }
        end
        batch(base, list, folder, files)
    end
end

local function syncFolder(base, server, legacy)
    if not UI:isWidgetShown(base) then return end
    local folder, source = server.sync_dest_folder, server.sync_source_folder
    local wait = W.notice{ text = _("Retrieving files…"), icon = "opening-clock" }
    UI:forceRePaint()
    local ok, remote
    if legacy then
        local drop = require("apps/cloudstorage/dropbox")
        ok, remote = pcall(drop.showFiles, drop, source, base.password)
    else
        ok, remote = pcall(base.provider.listFolder, source == "/" and "" or source)
    end
    wait:close()
    if not ok or not remote then return W.notice{ text = _("Could not fetch server's content.") } end
    local list = {}
    for _i, item in ipairs(remote) do
        if not safeName(item.text) then return W.notice{ text = _("Invalid filename") } end
        local size = tonumber(item.filesize or item.size)
        if not size or size ~= lfs.attributes(folder .. "/" .. item.text, "size") then
            list[#list+1] = item
        end
    end
    if #list == 0 then return W.notice{ text = _("No files to download.") } end
    batch(base, list, folder, nil, legacy)
end

local function syncLegacy(self, item)
    local net = require("ui/network/manager")
    if net:willRerunWhenOnline(function() self:synchronizeCloud(item) end) then return end
    self.password, self.address = item.password, item.address
    if self:generateDropBoxAccessToken() then syncFolder(self, item, true) end
end

local function syncPlus(self, item)
    local server = self:initServer(item.server_idx)
    local provider = self.provider
    provider.run(function()
        if provider == self.provider and provider.base == self then syncFolder(self, server) end
    end)
end

local function install(class, plus)
    local download = plus and "showFileDownloadDialog" or "downloadFile"
    local suffix = plus and "/cloudstorage.koplugin/cloudstorage.lua" or "/apps/cloudstorage/cloudstorage.lua"
    if type(class) ~= "table" or class._fern_cloud then return end
    local methods = plus and { download, "init", "showSyncSettingsDialog", "syncCloud", "initServer", "showPlusCloudDialog",
        "showPlusRootDialog", "showSelectedFilesDownloadDialog", "toggleSelectMode", "openCloudServer" }
        or { download, "init", "synchronizeSettings", "synchronizeCloud", "generateDropBoxAccessToken", "showPlusMenu" }
    for _i, method in ipairs(methods) do
        local fn = class[method]
        if type(fn) ~= "function" or debug.getinfo(fn, "S").source:sub(-#suffix) ~= suffix then return end
    end
    class._fern_cloud = true
    local init = class.init
    function class:init(...)
        if not self._fern_view then F.page(self, view) end
        return init(self, ...)
    end
    if plus then
        class.syncCloud = syncPlus
        F.opening(class, "showSelectedFilesDownloadDialog", selection, "ui/widget/multiconfirmbox")
        F.opening(class, "showPlusRootDialog", function(spec)
            for _i, line in ipairs(spec.buttons) do
                local button = line[1]
                if button and button.text == _("Arrange servers") then
                    local native = button.callback
                    button.callback = function()
                        if F.installArrange then F.installArrange() end
                        native()
                    end
                end
            end
        end)
        local toggle = class.toggleSelectMode
        function class:toggleSelectMode()
            toggle(self)
            self:updateItems()
        end
    else
        class.synchronizeCloud = syncLegacy
    end
    F.opening(class, download, choices)
    F.opening(class, plus and "showSyncSettingsDialog" or "synchronizeSettings", sync)
    F.opening(class, plus and "showPlusCloudDialog" or "showPlusMenu", actions)
end
local legacy, old = pcall(require, "apps/cloudstorage/cloudstorage")
if legacy then install(old, false) end
userpatch.registerPatchPluginFunc("cloudstorage", function()
    local found, class = pcall(require, "cloudstorage")
    if found then install(class, true) end
end)

local Multi = require("ui/widget/multiinputdialog")
local init = Multi.init
function Multi:init(...)
    local fields = self.fields
    if fields and fields[3] and (self.title == _("Dropbox server settings") or self.title == _("Dropbox cloud storage")) then
        fields[2].text_type, fields[3].text_type = "password", "password"
        fields[2].description, fields[3].description = _("Dropbox token"), _("App key and secret")
    elseif fields and fields[4] and self.title == _("WebDAV server settings") then
        self.title = _("WebDAV server")
        fields[2].description = _("Address")
        if fields[5] then fields[5].description = _("Start folder") end
    end
    return init(self, ...)
end

F.rule("confirm", { text = _("Remove this server?") .. "\n\n%1" }, function(spec, server)
    return F.confirm(spec, { title = _("Remove server?"), blocks = { { text = server },
        { text = _("Its address and password are removed from the Kobo. The files on the server stay.") } } })
end)
local function account(spec)
    if not spec.text then return end
    local pattern = F.pattern(_("Type: %1\nName: %2\nAddress: %3"))
    local kind, name, address = spec.text:match(pattern .. "$")
    if not address then return end
    address = address:gsub("(://)[^/]*@", "%1"):gsub("%?.*", "")
    return F.window{ title = _("Account information"), blocks = function() return {
        { row = { label = _("Type"), value = kind } },
        { row = { label = _("Name"), value = name } },
        { row = { label = _("Address"), value = address } },
    } end }
end
F.rule("info", "Type: %1\nName: %2\nAddress: %3", account)
F.installRules()
C.view, C.choices, C.sync, C.actions = view, choices, sync, actions
return C
