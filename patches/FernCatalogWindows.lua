-- Service pages keep the original menu and the callbacks of its items.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local UI = require("ui/uimanager")
local _ = require("gettext")
local T = require("ffi/util").template
local C = {}
local function icon(id) return dir .. "kobo-menu-icons/ink/" .. id .. ".svg" end
local function files() return package.loaded.fern_file_actions end

-- A response and a subsequent tap both belong to the same book and account.
function C.request(owner)
    local ui, settings = owner.ui, owner.settings
    local doc, name, key, server = ui.document, settings.username, settings.userkey, settings.custom_server
    local progress = owner:getLastProgress()
    local req = {}
    owner._fern_pull = req
    function req:valid()
        return owner._fern_pull == self and owner.ui == ui and doc ~= nil and ui.document == doc
            and not ui.tearing_down and owner.settings == settings and name == settings.username
            and key == settings.userkey and server == settings.custom_server
            and owner:getLastProgress() == progress
    end
    function req:accept(fn)
        if self:valid() then owner._fern_pull = nil; return fn() end
    end
    return req
end

function C.position(here, there, apply)
    local a, b = here .. " %", there .. " %"
    return files().window{ title = _("Another position"),
        blocks = function() return {
            { row = { label = _("This Kobo"), value = a } },
            { row = { label = _("Other reader"), value = b } },
        } end,
        actions = { { label = T(_("Stay at %1"), a), cancel = true }, W.primary(T(_("Go to %1"), b), apply) } }
end

function C.view(kind)
    local catalog, downloads = kind == "opds", kind == "downloads"
    local function head(menu)
        local inside = menu.paths and next(menu.paths)
        local title = downloads and _("Downloads") or menu.catalog_title or menu._fern_title or menu.title
        local right = {}
        if catalog then
            if not inside then
                right[1] = { icon = icon("plus"), run = function() menu:addEditCatalog() end }
            elseif menu.search_url then
                right[1] = { icon = icon("search"), run = function() menu:searchCatalog(menu.search_url) end }
            end
            right[#right+1] = { icon = icon(inside and not menu.search_url and not menu.facet_groups and "plus" or "menu"),
                run = function() menu:onLeftButtonTap() end }
        end
        right[#right+1] = { icon = "x", run = function() menu:onClose() end }
        local back = (inside or kind == "feed") and menu.onReturn and {
            icon = icon("back"), run = function() menu:onReturn() end,
            hold = function() if menu.onHoldReturn then menu:onHoldReturn() end end }
        return { title = title or _("Search results"), left = back, right = right }
    end
    local function row(item, menu, i)
        local publication = catalog and item.acquisitions and item.acquisitions[1]
        local queue = catalog and i == 1 and #menu.paths == 0
        local sub = item.author or downloads and item.mandatory or item._fern_sub
        return { label = item.title or item.text, sub = sub or nil,
            icon = queue and icon("download") or publication and icon("book") or catalog and icon("library")
                or kind == "calibre" and icon(item.path and "book" or "folder") or item._fern_icon,
            value = not sub and item.mandatory and tostring(item.mandatory) or nil,
            chevron = not publication and not downloads, selected = item.bold,
            run = function() menu:onMenuSelect(item) end,
            hold = function() menu:onMenuHold(item) end }
    end
    local function foot(menu)
        if downloads and #menu.item_table > 0 then
            return { buttons = {
                { label = _("Remove all"), run = function() menu._manager:confirmClearDownloadList() end },
                { label = _("Download all"), primary = true, run = function() menu._manager:confirmDownloadDownloadList() end },
            } }
        end
    end
    return { height = catalog and 176 or 132, head = head, row = row, foot = foot,
        empty = function(menu)
            if #menu.item_table == 0 then
                return { title = downloads and _("No downloads") or _("No results"), icon = icon("library") }
            end
        end }
end

-- Present native acquisition buttons. Long-press on a format queues it,
-- including the one format drawn as the main action.
function C.book(spec, base, item)
    local fields, formats, more = {}, {}, {}
    local name = _("Change filename")
    for _line, line in ipairs(spec.buttons) do
        for _button, b in ipairs(line) do
            if b.text == name or b.text == _("Choose folder") or b.text == _("Book information") then
                fields[b.text] = b
            elseif b.hold_callback and b.callback then
                formats[#formats+1] = b
            elseif b.text and b.text ~= "" then
                more[#more+1] = b
            end
        end
    end
    local rename, choose, info = fields[name], fields[_("Choose folder")], fields[_("Book information")]
    if not (choose and rename and info) then return end
    local function label(b) return T(_("Download %1"), (b.text:gsub("⬇$", ""))) end
    local primary = #formats == 1 and formats[1]
    local function edit(callback)
        return function()
            files().after(callback, function()
                if UI:isWidgetShown(base) then
                    base.download_dialog = C.book(spec, base, item)
                    UI:show(base.download_dialog)
                end
            end)
        end
    end
    local function blocks()
        local filename = require("userpatch").getUpValue(rename.callback, "filename")
        local rows = {}
        if item.author then rows[1] = { text = item.author, size = 34, fg = "muted" } end
        local function add(b, text, glyph, value)
            rows[#rows+1] = { row = { label = text, value = value, icon = icon(glyph), chevron = b ~= rename,
                enabled = b.enabled ~= false,
                run = (b == rename or b == choose or b == info or b.text == _("Book cover"))
                    and edit(b.callback) or b.callback, hold = b.hold_callback } }
        end
        add(rename, _("Filename"), "edit", filename or _("<server filename>"))
        add(choose, _("Folder"), "folder", base:getCurrentDownloadDir())
        add(info, _("Description"), "list")
        for _button, b in ipairs(more) do add(b, b.text, "book") end
        if not primary then
            for _button, b in ipairs(formats) do add(b, label(b), "download") end
        end
        return rows
    end
    local win = files().window{ title = item.title or item.text, blocks = blocks,
        actions = primary and { W.primary(label(primary), primary.callback) } or nil }
    function win:setTitle() self:refresh() end
    if primary then
        local layout = win.layout
        function win:layout()
            layout(self)
            self:control("primary").hold = primary.hold_callback
        end
        win:control("primary").hold = primary.hold_callback
    end
    return win
end

-- Keep the real URL in the provider callback only. User info can also
-- occur in an address embedded in a translated error message.
function C.publicText(text)
    -- The native bidirectional formatter isolates each path component.
    local plain = tostring(text or ""):gsub("\226\129[\166-\169]", "")
    return (plain:gsub("(//)[^/%s]*@", "%1")
        :gsub("(%a[%w+.-]*://[^%s?#]*)[?#][^%s]*", "%1"))
end

function C.failure(single, path, redirect)
    local title = single and _("Could not save file") or _("Some books were not downloaded.")
    local help = _("Check Wi-Fi, then tap Retry.")
    if redirect then
        if single then title = _("Insecure redirect from HTTPS to HTTP") end
        help = _("The server tried to switch from HTTPS to HTTP. Contact the server administrator.")
    elseif single then
        help = (C.publicText(path):match("[^/]+$") or "") .. "\n" .. _("Check the free space and the connection.")
    end
    return { failure = title, help = help, retry = true }
end

function C.feeds(spec)
    local items = {}
    for _row, pair in ipairs(spec.kv_pairs) do
        if type(pair) == "table" then
            local label, value = pair[1], pair[2]
            if type(label) ~= "string" then return end
            local display = C.publicText
            if type(value) == "boolean" then value = value and _("Yes") or _("No") end
            items[#items+1] = { text = display(label), callback = pair.callback,
                _fern_sub = value and value ~= "" and display(value) or nil,
                _fern_icon = icon(label == _("Add new feed") and "plus" or "file") }
        end
    end
    local edit = spec.title == _("Edit Feed")
    local menu = require("ui/widget/menu"):new(files().page({ title = spec.title, item_table = items,
        onReturn = spec.callback_return, onMenuHold = function(self, item)
            if edit and item._fern_sub then
                UI:show(require("ui/widget/textviewer"):new{title = item.text, title_multilines = true, text = item._fern_sub})
            end
            return true
        end, onMenuSelect = function(self, item)
            if item.callback then item.callback() end
        end }, C.view(edit and "feed" or "feeds")))
    if edit then menu.onBack = spec.callback_return end
    return menu
end

-- Only remove queue entries whose exact files this request published.
function C.removeCompleted(list, done)
    local count = 0
    for i = #list, 1, -1 do
        if done[list[i]] then table.remove(list, i); count = count + 1 end
    end
    return count
end

package.loaded.fern_catalog_windows = C
return C
