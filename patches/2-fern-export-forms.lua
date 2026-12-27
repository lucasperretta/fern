--[[
Fern's Export highlights: the page before an export, and its windows.

- "Export highlights" on a book's sheet, in the file browser, Recently opened,
  Collections, File search and a selection opens one page: Formats and
  services, Highlight style, Highlight color, File names, Folder, then Export.
  The same book or books go to the exporter plugin as before.
- In the panel the plugin's own page stays, with the style and color filters as
  pages of switches.
- Export filename keeps both names (Single book, Multiple books), Info and
  Default. The result names each format or service; when one failed, Retry
  sends the same highlights again, only there.

The exporter plugin does all the work and keeps its settings. Nothing about
covers is exported. Delete this file to restore the stock windows.
]]
local folder = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local logger = require("logger")
local ok, F = pcall(function() return package.loaded.fern_file_actions or dofile(folder .. "FernFileActions.lua") end)
if not ok then
    logger.warn("Fern export: the stock windows stay:", F)
    return
end
local W = package.loaded.fern_window
local UIManager = require("ui/uimanager")
local util = require("util")
local _ = require("gettext")
local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end
local T = require("ffi/util").template
local M = {}
package.loaded.fern_export_forms = M

local function show(win)
    UIManager:show(win)
    return win
end

-- ── Filters ─────────────────────────────────────────────────────────────
-- No filter means all of them. The last one stays on, as in stock.
local function kinds(which)
    local Highlight = require("apps/reader/modules/readerhighlight")
    return which == "style" and Highlight.getHighlightStyles() or Highlight.highlight_colors
end

local function filterOf(exporter, which) return util.tableGetValue(exporter.settings, "filter", which) end

local function included(exporter, which, key)
    local filter = filterOf(exporter, which)
    return not filter or filter[key] and true or false
end

local function clearFilter(exporter, which) util.tableRemoveValue(exporter.settings, "filter", which) end

local function toggleFilter(exporter, which, key)
    local chosen, n = {}, 0
    for _i, value in ipairs(kinds(which)) do
        local on = included(exporter, which, value[2])
        if value[2] == key then on = not on end
        if on then chosen[value[2]], n = true, n + 1 end
    end
    if n == 0 then return end
    if n == #kinds(which) then return clearFilter(exporter, which) end
    util.tableSetValue(exporter.settings, chosen, "filter", which)
end

local function filterText(exporter, which)
    if not filterOf(exporter, which) then return _("All") end
    local names = {}
    for _i, value in ipairs(kinds(which)) do
        if included(exporter, which, value[2]) then names[#names + 1] = value[1] end
    end
    return #names > 2 and T(_("%1 of %2"), #names, #kinds(which)) or table.concat(names, ", ")
end

-- The rows always show what an export takes. "All" off keeps the first one:
-- with none, stock would export everything again.
local function filterRows(exporter, which)
    local rows = { { text = _("All"), checked_func = function() return not filterOf(exporter, which) end,
        callback = function()
            if filterOf(exporter, which) then return clearFilter(exporter, which) end
            util.tableSetValue(exporter.settings, { [kinds(which)[1][2]] = true }, "filter", which)
        end, separator = true } }
    for _i, value in ipairs(kinds(which)) do
        rows[#rows + 1] = { text = value[1], checked_func = function() return included(exporter, which, value[2]) end,
            callback = function() toggleFilter(exporter, which, value[2]) end }
    end
    return rows
end

-- ── A stock menu table as a window ──────────────────────────────────────
-- Rows with a check act at once; one that opens a field closes the windows,
-- and they come back after it. `back` shows the window before this one.
local function menuWindow(title, items, back)
    local win
    local function again() menuWindow(title, items, back) end
    local touchmenu = { updateItems = function() if win and not win.closed then win:refresh() end end, closeMenu = function() end }
    win = F.window{ title = title, cancel = back, blocks = function()
        local list = {}
        for _i, item in ipairs(items) do
            local text = item.text_func and item.text_func() or item.text
            local enabled = item.enabled
            if item.enabled_func then enabled = item.enabled_func() end
            enabled = enabled ~= false
            if item.sub_item_table then
                list[#list + 1] = { row = { label = text, chevron = true, enabled = enabled, value = item.checked_func
                    and (item.checked_func() and _("On") or _("Off")) or nil,
                    run = function() menuWindow(text, item.sub_item_table, again) end } }
            elseif item.checked_func then
                list[#list + 1] = { check = setmetatable({ text = text, enabled = enabled }, {
                    __index = function(_t, key)
                        if key == "checked" then return item.checked_func() and true or false end
                        if key == "callback" then return function() item.callback(touchmenu) end end
                    end, __newindex = function() end }) }
            else
                list[#list + 1] = { row = { label = text, enabled = enabled, chevron = true,
                    run = function() F.after(function() item.callback(touchmenu) end, again) end } }
            end
        end
        return list
    end }
    return show(win)
end
M.menuWindow = menuWindow

-- ── The page ────────────────────────────────────────────────────────────
local function formats(exporter)
    local rows, names = {}, {}
    for _k, target in pairs(exporter.targets) do
        local row = target:getMenuTable()
        rows[#rows + 1] = row
        if target:isEnabled() then names[#names + 1] = row.text end
    end
    table.sort(rows, function(a, b) return a.text < b.text end)
    table.sort(names)
    return rows, names
end

local function scopeText(files)
    local n, only = 0, nil
    for file in pairs(files) do n, only = n + 1, file end
    return n == 1 and (F.bookInfo(only)) or T(N_("1 book", "%1 books", n), n)
end

function M.open(exporter, files)
    -- A selection can change while its window is open.
    local scope = {}
    for file, value in pairs(files) do scope[file] = value end
    local function again() M.open(exporter, scope) end
    local settings = exporter.settings
    return show(F.window{ title = _("Export highlights"), blocks = function()
        local _rows, names = formats(exporter)
        local list = { { text = scopeText(scope), size = 34, fg = "muted" } }
        local function add(label, value, run)
            list[#list + 1] = { row = { label = label, value = value, chevron = true, run = run } }
        end
        add(_("Formats and services"), #names == 0 and _("None yet") or #names > 2 and tostring(#names) or table.concat(names, ", "),
            function() menuWindow(_("Formats and services"), (formats(exporter)), again) end)
        add(_("Highlight style"), filterText(exporter, "style"), function() menuWindow(_("Highlight style"), filterRows(exporter, "style"), again) end)
        add(_("Highlight color"), filterText(exporter, "color"), function() menuWindow(_("Highlight color"), filterRows(exporter, "color"), again) end)
        add(_("File names"), nil, function() F.after(function() exporter:setFilename() end, again) end)
        add(_("Folder"), F.place(settings.clipping_dir or exporter.default_clipping_dir),
            function() F.after(function() exporter:chooseFolder() end, again) end)
        list[#list + 1] = { check = setmetatable({ text = _("Use book folder for single export") }, {
            __index = function(_t, key)
                if key == "checked" then return settings.clipping_dir_book and true or false end
                if key == "callback" then
                    return function() settings.clipping_dir_book = not settings.clipping_dir_book or nil end
                end
            end, __newindex = function() end }) }
        return list
    end, actions = { F.cancelAction(), W.primary(_("Export"), function() exporter:exportFilesNotes(scope) end,
        function() return exporter:isReady() end) } })
end

-- Every "Export highlights" button of stock and of Fern's sheets is this one.
local Collections = require("apps/filemanager/filemanagercollection")
local button = Collections.genExportHighlightsButton
if button then
    function Collections:genExportHighlightsButton(files, before, disabled)
        local spec = button(self, files, before, disabled)
        local exporter = self.ui.exporter
        if not (exporter and exporter.targets) then return spec end
        -- Without a format yet, the page is where one is chosen.
        spec.enabled = not disabled
        spec.callback = function()
            if before then before() end
            M.open(exporter, files)
        end
        return spec
    end
end

-- ── The result ──────────────────────────────────────────────────────────
local last
local FAILED = "%1: Failed to export."
local RESULTS = { "%1: Exported to %2.", "%1: Exported successfully.", FAILED }

local function result(spec)
    local lines, failed, names = {}, {}, {}
    for _k, target in pairs(last and last.exporter.targets or {}) do names[target.name] = target:getMenuTable().text end
    for line in spec.text:gmatch("[^\n]+") do
        local known
        for _i, id in ipairs(RESULTS) do
            local name, path = line:match(F.pattern(_(id)) .. "$")
            if name and not known then
                known = true
                if id == FAILED then failed[name] = true end
                lines[#lines + 1] = { text = T(_(id), names[name] or name, path and F.place(path)), bold = id == FAILED,
                    fg = (id == FAILED or #lines == 0) and "ink" or "muted", size = 34 }
            end
        end
        if not known then return end
    end
    if not next(failed) then return F.notice(spec, { title = _("Highlights exported"), blocks = lines }) end
    -- A file is written to a folder; only a service has a connection and an account.
    local service, written = not last, nil
    for _k, target in pairs(last and last.exporter.targets or {}) do
        if failed[target.name] then
            if target.is_remote then service = true else
                written = target.filepath and target.filepath:match("^(.*)/") or last.exporter.settings.clipping_dir
                    or last.exporter.default_clipping_dir
            end
        end
    end
    if written then lines[#lines + 1] = { text = T(_("Check the folder %1."), F.place(written)), size = 34, fg = "muted" } end
    if service then
        lines[#lines + 1] = { text = _("Check the connection and the account of this service."), size = 34, fg = "muted" }
    end
    local sent = last
    local actions = { F.cancelAction(nil, _("Close")) }
    if sent then
        actions[2] = W.primary(_("Retry"), function()
            local targets = {}
            for key, target in pairs(sent.exporter.targets) do if failed[target.name] then targets[key] = target end end
            sent.exporter.exportClippings(setmetatable({ targets = targets }, { __index = sent.exporter }), sent.clippings)
        end)
    end
    return F.notice(spec, { title = _("Some exports failed"), warning = true, blocks = lines, actions = actions })
end

local function installRules()
    F.installRules()
    for _i, id in ipairs(RESULTS) do F.rule("info", id .. "…*", result) end
    F.rule("info", "Exporting may take several seconds…", function(spec) return F.notice(spec, { text = _("Exporting…") }) end)
    F.rule("info", "No highlights to export", function(spec) return F.notice(spec, { text = spec.text }) end)
    for id, words in pairs{ ["Set authorization token for Joplin"] = { _("Joplin token"), _("Authorization token") },
        ["Set authorization token for Readwise"] = { _("Readwise token"), _("Authorization token") },
        ["Set XMNote IP"] = { _("XMNote address"), _("IP address") } } do
        F.rule("input", id, function(spec)
            return { title = words[1], input_hint = spec.input_hint or words[2], buttons = F.buttonsWith(spec.buttons, function(one)
                if one.text == _("Cancel") then one.id = one.id or "close" else one.text = _("Save") end
            end) }
        end)
    end
end

-- ── The plugin ──────────────────────────────────────────────────────────
local Multi = "ui/widget/multiinputdialog"

local function change(spec, more)
    local copy = {}
    for key, value in pairs(spec) do copy[key] = value end
    for key, value in pairs(more) do copy[key] = value end
    return require(Multi):new(copy)
end

-- Fields with their own words: Cancel, then Save.
local function serviceForm(title, hints)
    return function(spec)
        local fields = {}
        for i, field in ipairs(spec.fields) do
            fields[i] = {}
            for key, value in pairs(field) do fields[i][key] = value end
            fields[i].description = field.description or hints and hints[i]
        end
        return change(spec, { title = title, fields = fields, buttons = F.buttonsWith(spec.buttons, function(one)
            if one.text == _("Cancel") then one.id = one.id or "close" else one.text = _("Save") end
        end) })
    end
end

-- A service opens its form from a row of its own menu table.
local function dressTarget(target)
    if rawget(target, "_fern_forms") then return end
    target._fern_forms = true
    local forms = { [_("Set Joplin IP and Port")] = serviceForm(_("Joplin address"), { _("IP address"), _("Port") }),
        [_("Setup Nextcloud Notes plugin")] = serviceForm(_("Nextcloud Notes")) }
    local table_of = target.getMenuTable
    function target:getMenuTable(...)
        local menu = table_of(self, ...)
        -- A format without a name of its own shows its file name.
        menu.text = menu.text:gsub("_", " ")
        for _i, item in ipairs(menu.sub_item_table or {}) do
            if forms[item.text] then F.opening(item, "callback", forms[item.text], Multi) end
            if item.text == _("Help") then
                F.opening(item, "callback", function(spec)
                    return W.frame{ title = menu.text, icon = "book-action-info", body = spec.text }
                end, "ui/widget/infomessage")
            end
        end
        return menu
    end
    if target.editFormatStyle then
        F.opening(target, "editFormatStyle", function(spec, _self, _style, name)
            local rows = {}
            for i, line in ipairs(spec.radio_buttons) do
                rows[i] = { row = { label = line[1].text, selected = line[1].checked, run = function() spec.callback(line[1]) end } }
            end
            return F.window{ title = T(_("Markdown for %1"), name), blocks = function() return rows end }
        end, "ui/widget/radiobuttonwidget")
    end
end

function M.install(Exporter)
    if Exporter._fern_forms then return end
    Exporter._fern_forms = true
    installRules()
    local export = Exporter.exportClippings
    function Exporter:exportClippings(clippings, ...)
        last = { exporter = self, clippings = clippings }
        return export(self, clippings, ...)
    end
    F.opening(Exporter, "setFilename", function(spec)
        local info, default = spec.buttons[1][1], spec.buttons[1][2]
        return change(spec, { title = _("Export filename"), buttons = { { info }, { default, spec.buttons[2][1], spec.buttons[2][2] } } })
    end, Multi)
    -- The panel draws the plugin's own page; its two filters become pages.
    local menus = Exporter.addToMainMenu
    function Exporter:addToMainMenu(items)
        menus(self, items)
        for _k, target in pairs(self.targets) do dressTarget(target) end
        for _i, row in ipairs(items.exporter and items.exporter.sub_item_table or {}) do
            for which, text in pairs{ style = _("Filter by highlight style"), color = _("Filter by highlight color") } do
                if row.text == text then
                    row.sub_item_table, row.callback, row.check_callback_updates_menu = filterRows(self, which), nil, nil
                end
            end
        end
    end
end

-- userpatch runs after init, including on the first Home or book.
require("userpatch").registerPatchPluginFunc("exporter", function(Exporter)
    M.install(Exporter)
    local instance = require("pluginloader"):getPluginInstance("exporter")
    if instance then
        for _k, target in pairs(instance.targets or {}) do dressTarget(target) end
    end
end)
return M
