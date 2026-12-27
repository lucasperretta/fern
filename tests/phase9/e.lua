-- run-host:
-- covers: tests/support/stock-plugin.lua
-- covers: patches/2-fern-export-forms.lua patches/FernFileActions.lua patches/FernWindow.lua
-- tier: everyday
-- Export highlights: the page before an export, its filters and forms, and the result, over stock's exporter plugin
-- with destinations that only answer.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader({ ui = "stock", width = 1264, height = 1680, color = true })
local widgets = T.use("widgets")
local UI = k.ui.manager
local plugin = T.stock() .. "/plugins/exporter.koplugin"
package.path = plugin .. "/?.lua;" .. package.path
local none = function() end
T.module("ui/network/manager", { runWhenOnline = function(_, run) k.went_online = (k.went_online or 0) + 1; run() end })
T.module("apps/reader/modules/readerhighlight", { getHighlightStyles = function()
        return { { "Lighten", "lighten" }, { "Underline", "underscore" }, { "Strikethrough", "strikeout" }, { "Invert", "invert" } } end,
    highlight_colors = { { "Red", "red" }, { "Yellow", "yellow" }, { "Blue", "blue" } }, getHighlightColorList = function() return {} end })
T.module("apps/filemanager/filemanagerutil", { getHomeFolder = function() return "/library" end })
T.module("apps/filemanager/filemanagercollection", { genExportHighlightsButton = function(self, files, before, disabled)
    return { text = "Export highlights", enabled = (self.ui.exporter and self.ui.exporter:isReady()) and not disabled or false,
        callback = function() if before then before() end; self.ui.exporter:exportFilesNotes(files) end }
end })
T.module("dispatcher", { registerAction = none })
T.module("provider", { size = function() return 0 end })
T.module("clip", { new = function(_, o)
    o.parseFiles = function(_, files)
        local found = {}
        for file in pairs(files) do found[file] = { { { text = "A line" } }, title = file, file = file } end
        return found
    end
    return o
end })
-- Destinations that count what reaches them.
local sent, works = {}, {}
local function target(name, remote)
    local one = { name = name, is_remote = remote, settings = {}, extension = name }
    function one:isEnabled() return self.settings.enabled end
    function one:toggleEnabled() self.settings.enabled = not self.settings.enabled end
    function one:getFilePath() return self.filepath .. "." .. name end
    function one:export(books) sent[#sent + 1] = name .. " " .. #books; return works[name] ~= false end
    function one:getMenuTable()
        return { text = name:gsub("^%l", string.upper), checked_func = function() return self:isEnabled() end, callback = function() self:toggleEnabled() end }
    end
    return T.module("target/" .. name, one)
end
for _, name in ipairs{ "html", "json", "my_clippings", "nextcloud", "text", "xmnote" } do target(name) end
local markdown, readwise = target("markdown"), target("readwise", true)
local joplin = target("joplin", true)
local form
joplin.getMenuTable = function(self)
    return { text = "Joplin", checked_func = function() return self:isEnabled() end, sub_item_table = {
        { text = "Set authorization token", callback = function()
            form = require("ui/widget/container/widgetcontainer"):new{ name = "form" }
            UI:show(form)
        end },
        { text = "Export to Joplin", checked_func = function() return self:isEnabled() end, callback = function() self:toggleEnabled() end } } }
end

local plugins = T.use("stock-plugin")
local Theme = T.patch("KoboTheme")
Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
local M = T.patch("2-fern-export-forms")
local Exporter = plugins.load("exporter")
local folders = 0
local ui = { menu = { registerToMainMenu = none }, folder_shortcuts = { registerShortcut = none },
    bookinfo = { expandString = function(_, text) return (text or ""):gsub("%%", "") end } }
local exporter = plugins.new(Exporter, ui)
check(joplin._fern_forms, "the first instance has service forms before opening the panel")
ui.exporter = exporter
exporter.chooseFolder = function() folders = folders + 1 end
local base = require("ui/widget/container/widgetcontainer"):new{ name = "page" }
UI:show(base)

local function top() local list = k.ui.windows(); return list[#list] end
local function words(win)
    local out = {}
    for _, item in ipairs((win or top()).items or {}) do if item.widget and item.widget.text then out[#out + 1] = item.widget.text end end
    return table.concat(out, " | ")
end
local function has(text) return words():find(text, 1, true) ~= nil end
local function tap(text)
    local win = top()
    if win:control(text) then return win:activate(text) end
    for _, item in ipairs(win.items) do
        if item.widget and item.widget.text == text then
            for _, c in ipairs(win.controls) do
                if item.y >= c.y and item.y < c.y + c.h and item.x >= c.x and item.x < c.x + c.w then return win:activate(c.id) end
            end
        end
    end
    error("no " .. text .. " in " .. words(), 2)
end
local Collections = require("apps/filemanager/filemanagercollection")
local book = { ["/library/Low Water.epub"] = true }
local before = 0
local function press(files, disabled)
    local button = Collections.genExportHighlightsButton({ ui = ui }, files, function() before = before + 1 end, disabled)
    if button.enabled then button.callback() end
    return button
end

-- Without a format.
check(press(book, true).enabled == false and top() == base, "a selection with nothing to export stays off")
press(book)
check(before == 1 and has("Export highlights") and has("Low Water") and has("None yet"), "one book, no format yet: " .. words())
tap("primary")
check(#sent == 0 and has("None yet"), "Export waits for a format")
tap("Formats and services")
check(has("Markdown") and has("Readwise") and has("Joplin") and has("Off") and has("My clippings"), "every format and service the plugin has: " .. words())
tap("Markdown")
check(markdown:isEnabled(), "a tap turns one on")
tap("Joplin")
tap("Set authorization token")
check(top() == form, "a field opens over the page, not under a window")
UI:close(form)
k.ui.tick()
check(has("Export to Joplin"), "and its page comes back after it: " .. words())
tap("close")
tap("close")
check(has("Low Water") and has("Markdown"), "back to the book, with the format chosen")

-- The filters.
tap("Highlight style")
tap("Invert")
local filter = exporter.settings.filter
check(filter and filter.style.lighten and not filter.style.invert, "one style left out")
tap("Invert")
check(not exporter.settings.filter, "all of them is no filter, as in stock")
local function checked() -- the rows with a check, as drawn
    local list, box = {}, nil
    for _, item in ipairs(top().items) do
        local file = item.widget and item.widget.file
        if file and file:find("/box") then box = file:find("boxcheck", 1, true) ~= nil
        elseif box ~= nil and item.widget and item.widget.text then
            if box then list[#list + 1] = item.widget.text end
            box = nil
        end
    end
    return table.concat(list, ", ")
end
eq(checked(), "All, Lighten, Underline, Strikethrough, Invert", "no filter: all of them are exported")
tap("All")
eq(checked(), "Lighten", "All off keeps the first, and shows it")
check(exporter.settings.filter.style.lighten and not exporter.settings.filter.style.invert, "which is what an export takes")
tap("Underline")
tap("Lighten")
filter = exporter.settings.filter.style
check(filter.underscore and not filter.lighten and checked() == "Underline", "another one can take its place")
tap("Underline")
check(exporter.settings.filter.style.underscore, "the last one stays")
tap("close")
check(has("Underline"), "the page says so")
tap("Highlight style")
eq(checked(), "Underline", "and so do the switches when they open again")
tap("All")
check(not exporter.settings.filter, "All again")
tap("close")
tap("Folder")
k.ui.tick()
check(folders == 1 and has("Low Water"), "the folder is the plugin's own choice")
tap("Use book folder for single export")
check(exporter.settings.clipping_dir_book == true)
tap("Use book folder for single export")
check(exporter.settings.clipping_dir_book == nil, "off removes the setting, as in stock")
tap("cancel")
check(top() == base and #sent == 0 and markdown:isEnabled(), "Cancel exports nothing and keeps the choices")

-- Scope, result and failure.
local several = { ["/library/Low Water.epub"] = true, ["/library/Lanterns.epub"] = true }
press(several)
check(has("2 books"), "several books")
several["/library/Lanterns.epub"] = nil
tap("primary")
check(has("Exporting…"), "says it is working")
k.ui.tick()
eq(sent[1], "markdown 2", "the books it was opened for, once")
check(has("Highlights exported") and has("Markdown: Exported to"), "the result: " .. words())
tap("close")
k.ui.advance(2)
readwise.settings.enabled, works.readwise, sent = true, false, {}
press(book)
tap("primary")
k.ui.tick()
eq(k.went_online, 1)
check(has("Some exports failed") and has("Readwise: Failed to export.") and has("Check the connection"), "a failure is named: " .. words())
sent, works.readwise = {}, true
tap("primary")
k.ui.tick()
check(#sent == 1 and sent[1] == "readwise 1", "Retry sends the same book, only where it failed")
check(has("Highlights exported") and has("Readwise: Exported successfully."), "and says so")
check(markdown:isEnabled() and readwise:isEnabled(), "the formats stay chosen")
tap("close")
works.readwise = false
press(book)
tap("primary")
k.ui.tick()
tap("cancel")
k.ui.advance(2)
check(top() == base, "Close leaves it")

-- A file that cannot be written is about its folder; a service about its connection.
exporter.settings.clipping_dir = "/library/clippings"
for _, case in ipairs{ { "one format", false, true }, { "both", true, true }, { "one service", true, false } } do
    works.markdown, works.readwise = not case[3], not case[2]
    readwise.settings.enabled = case[2]
    press(book)
    tap("primary")
    k.ui.tick()
    check(has("Some exports failed") and has("Check the folder library › clippings.") == case[3]
        and has("Check the connection") == case[2], case[1] .. ": " .. words())
    tap("cancel")
    k.ui.advance(2)
end
works.markdown, exporter.settings.clipping_dir = true, nil

-- The panel's page.
local items = {}
exporter:addToMainMenu(items)
local rows = {}
for _, row in ipairs(items.exporter.sub_item_table) do rows[row.text] = row end
check(rows["Filter by highlight style"].sub_item_table and #rows["Filter by highlight color"].sub_item_table == 4, "its filters are pages of switches")
do -- The panel keeps its rows between two visits.
    local styles = rows["Filter by highlight style"].sub_item_table
    local function shown()
        local list = {}
        for i, row in ipairs(styles) do list[i] = row.checked_func() and "x" or "-" end
        return table.concat(list)
    end
    eq(shown(), "xxxxx")
    styles[1].callback()
    eq(shown(), "-x---", "All off: the one that is still exported stays checked")
    styles[1].callback()
    check(shown() == "xxxxx" and not exporter.settings.filter, "and back")
end
check(rows["Filter by highlight style"].hold_callback and rows["Export all notes in all books in history"].callback, "holding one still clears it, and the exports stay")

-- The file names, and what a name may hold.
local Multi, spec = require("ui/widget/multiinputdialog"), nil
Multi.new = function(_, options) spec = options; return base end
UI.show = none
pcall(exporter.setFilename, exporter)
eq(spec.title, "Export filename")
eq(#spec.fields, 2, "both names stay")
eq(spec.buttons[1][1].text .. " " .. spec.buttons[2][1].text .. " " .. spec.buttons[2][2].text .. " " .. spec.buttons[2][3].text, "Info Default Cancel Set")
T.finish()
