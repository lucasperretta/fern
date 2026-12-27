-- run-host:
-- covers: tests/support/stock-plugin.lua
-- covers: patches/2-fern-maintenance.lua patches/FernWindow.lua patches/KoboTheme.lua
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock", width = 1264, height = 1680, color = true }
local widgets = T.use("widgets")
T.patch("KoboTheme").tintedIcon = function(file, size)
    return widgets.IconWidget:new{ file = file, width = size, height = size }
end
T.patch("FernWindow")
local input = widgets.class{
    onShow = function() end, onCloseWidget = function() end, onShowKeyboard = function() end,
    getFields = function(self) return {self.fields[1].text, self.fields[2].text} end,
    onCloseDialog = require("ui/widget/inputdialog").onCloseDialog,
}
T.module("ui/widget/multiinputdialog", input)
T.module("ui/widget/keyvaluepage", widgets.class{})
local M = T.patch("2-fern-maintenance")
local calls = 0
local function action() calls = calls + 1 end
local button = { text = "Enable verbose logging", callback = action }
local report = { no_ok_button = true, other_buttons_first = true, other_buttons = {{button}} }
local function open()
    local w = M.confirm(report)
    k.ui.manager:show(w)
    return w
end
local w = open()
w:onBack()
w:activate("primary")
T.eq(calls, 0)
button.text = "Disable verbose logging"
w = open()
w:activate("primary")
w:activate("primary")
T.eq(calls, 1)
button.text = "Something else"
T.eq(M.confirm(report), nil)
local notice = { text = "Couldn’t start local SSH.", fern_close = true }
M.notice(notice)
T.eq(notice.fern_title, "Couldn’t start local SSH")
T.eq(notice.timeout, nil)
notice = { text = "No Wi-Fi address. Stop SSH, then start it.", timeout = 4 }
local timed = M.notice(notice)
k.ui.manager:show(timed)
T.eq(timed.spec.title, "No Wi-Fi address")
T.eq(timed.timeout, 4)
k.ui.advance(4.1)
T.check(timed.closed)
local warning = { text = "KOReader needs to be restarted to apply the new default settings.", dismissable = false, ok_callback = action }
M.confirm(warning)
T.check(warning.text:find("Fern") ~= nil)
T.eq(warning.dismissable, false)
T.eq(warning.ok_callback, action)
T.eq(calls, 1)

-- Only the warning changes. Leave the parser output and path untouched.
local syntax = { text = "Lua syntax check failed:\n\nerror at line 4\n\nKOReader may crash if this is saved.\n"
        .. "Do you really want to save to this file?\n\n/KOReader/example.lua",
    cancel_text = "Do not save", ok_text = "Save anyway", ok_callback = action }
M.confirm(syntax)
T.check(syntax.text:find("Fern may crash if this is saved.",1,true))
T.check(not syntax.text:find("KOReader may crash",1,true))
T.check(syntax.text:find("error at line 4",1,true))
T.check(syntax.text:find("/KOReader/example.lua",1,true))
T.eq(syntax.ok_callback,action)

-- Use the native Report a bug entry with logging, notification and restart
-- probes. It must only toggle logging on the one named action.
local log, restart, update = 0, 0, 0
local function noop() end
T.module("dbg", { turnOn = function() log = log + 1 end, turnOff = function() log = log - 1 end, setVerbose = noop })
T.module("ui/widget/notification", { notify = noop })
T.module("version", { getCurrentRevision = function() return "fixture" end, getShortVersion = function() return "fixture" end })
local plugins = T.use("stock-plugin")
k.device.hasOTAUpdates = function() return false end
k.device.info = function() return "Fixture" end
local ui = k.ui.manager
ui.askForRestart = function() restart = restart + 1 end
local menu = { updateItems = function() update = update + 1 end }
local bug = require("ui/elements/common_info_menu_table").report_bug
local function ask()
    bug.callback(menu)
    local stack = k.ui.windows()
    return stack[#stack]
end
ask():onGesture{ ges = "tap", pos = { x = 1, y = 2 } }
T.eq(log, 0)
T.eq(restart, 0)
T.eq(update, 0)
local enable = ask()
T.check(enable.spec.body:find("Turn on verbose logging",1,true))
enable:activate("primary", true)
T.eq(restart, 0)
enable:activate("primary")
enable:activate("primary")
T.eq(log, 1)
T.eq(restart, 1)
T.eq(update, 1)
T.eq(k.settings.debug_verbose, true)
local disable = ask()
T.eq(disable.spec.actions[2].label,"Disable verbose logging")
T.check(not disable.spec.body:find("Turn on verbose logging",1,true))
T.check(disable.spec.body:find("Verbose logging is on",1,true))
disable:activate("primary")
T.eq(log, 0)
T.eq(restart, 2)
T.eq(k.settings.debug_verbose, false)

-- Building and closing a list must never select an alias, including when
-- stock replaces it after editing. Only a user dismissal returns the keyboard.
local keyboard, edits = 0, 0
local view = {}
function view:new(o)
    local list = { spec = o.spec }
    function list:lines() return 1 end
    function list:row(row) return row end
    function list:section(name) return { section = name } end
    function list:dismiss()
        if self.closed then return end
        self.closed = true
        self.spec.cancel()
    end
    list.rows = o.spec.list(list, 0, 1200)
    return list
end
package.loaded.fern_navigation = { View = view }
local aliases = { title = "Aliases (Shortcuts)", close_callback = function() keyboard = keyboard + 1 end,
    kv_pairs = {{ "Create a new alias", "", callback = action }, "---",
        { "sample", "Example text", callback = function() edits = edits + 1 end }} }
local list = M.page(aliases)
T.eq(#list.rows, 2)
T.eq(list.rows[2].sub, "Example text")
T.eq(edits, 0)
list.rows[2].run()
T.eq(edits, 1)
T.eq(keyboard, 0)
list:onClose()
list:onClose()
T.eq(keyboard, 1)
T.eq(calls, 1)
-- Run the real System statistics command without reading host counters.
T.module("dispatcher", { registerAction = noop })
k.device.isCervantes, k.device.isPocketBook, k.device.isKobo = noop, noop, function() return true end
k.device.hasAuxBattery, k.device.powerd.isCharging = noop, noop
local System = plugins.load("systemstat")
local counters = T.upvalue(System.onShowSysStatistics.f, "SystemStat")
for _, name in ipairs{"appendCounters", "appendProcessInfo", "appendStorageInfo", "appendSystemInfo"} do
    counters[name] = function(self) self:put{ name, "10" } end
end
local show = ui.show
for _, book in ipairs{false, true} do
    local tool = plugins.new(System, { document = book and {} or nil, menu = { registerToMainMenu = noop } })
    local entries = {}
    tool:addToMainMenu(entries)
    local seen
    ui.show = function(_, page) seen = page end
    for _, open in ipairs{ entries.system_statistics.callback, function() tool:onShowSysStatistics() end } do
        seen = nil
        open()
        T.eq(seen.spec.title, "System statistics")
        T.eq(#seen.rows, 5)
    end
end
ui.show = show
local stats = M.page{ title = "System statistics", kv_pairs = {
    { "KOReader started at", "11:20" }, { "Counters", "" }, { "  wake-ups", 0 },
} }
T.eq(stats.rows[1].section, "Fern")
T.eq(stats.rows[2].text, "Fern started at")
T.eq(stats.rows[4].value, "0")
T.eq(M.page{ title = "Statistics", kv_pairs = {} }, nil)
local form = { fullscreen = true, title = "Terminal emulator", strike_callback = action,
    inputtext_class = {}, buttons = {{ { text = "✕", callback = action } }} }
local title = { show_parent = form, title = form.title, with_bottom_line = true }
package.loaded.fern_fields = { title = function(t) t.styled = true end }
M.header(title)
T.eq(title.close_callback, action)
T.check(title.styled)
T.eq(#form.buttons[1], 0)
title.close_callback = nil
M.header(title)
T.eq(title.close_callback, action)
T.eq(calls, 1)
-- The editor title has one line even for an unbroken name. Holding it
-- displays the original string. The menu button retains its own action.
local TitleBar = require("ui/widget/titlebar")
local function editor(name)
    return TitleBar:new{ width = 1680, align = "left", title = name, with_bottom_line = true,
        left_icon = "appbar.menu", left_icon_tap_callback = action, title_multilines = true,
        show_parent = { title = name, fullscreen = true, add_nav_bar = true, view_pos_callback = noop,
            title_bar_left_icon = "appbar.menu" } }
end
local name = string.rep("LongFilename", 19)..".txt"
local short, long = editor("Notes.txt"), editor(name)
T.eq(long:getHeight(), short:getHeight())
T.eq(long.title_multilines, false)
T.eq(long.left_icon_tap_callback, action)
long.dimen.x, long.dimen.y = 0, 0
T.check(long:handleEvent(require("ui/event"):new("Gesture",
    {ges="hold", pos=require("ui/geometry"):new{x=500,y=20}})))
local stack = k.ui.windows()
local full = stack[#stack]
T.eq(full and full.spec and full.spec.body, name)
if full then full:onBack() end

-- The real aliases provider, no terminal process. An unwritable destination
-- must leave both edits intact and send nothing to the session.
-- Satisfy the terminal's load-time capability probe without a device,
-- a shell, a mount or a real process file. Only construct its input form.
local ffi, lfs = require("ffi"), require("libs/libkoreader-lfs")
local mkdir, remove = lfs.mkdir, os.remove
k.device.isKobo, k.device.isAndroid = noop, noop
T.module("ffi/posix_h", {})
T.module("terminputtext", {})
T.module("ui/widget/inputdialog", { new = function(_, spec) return spec end })
local function zero() return 0 end
T.module("ffi", { C = { O_RDWR=0, O_NONBLOCK=0, O_CLOEXEC=0,
    open=zero, grantpt=zero, unlockpt=zero, close=noop } })
local Terminal = plugins.load("terminal")
T.module("ffi", ffi)
lfs.mkdir, os.remove = noop, noop
Terminal.default_shell_executable = "fixture"
local terminal = plugins.new(Terminal, { menu = { registerToMainMenu = noop } })
lfs.mkdir, os.remove = mkdir, remove
local dialog = terminal:generateInputDialog()
local keys = dialog.buttons[1]
local close_key = keys[#keys].callback
local header = { show_parent = dialog, title = dialog.title, with_bottom_line = true }
M.header(header)
T.check(header.styled and header.close_callback, "the native terminal form gets its header")
T.check(dialog._fern_editor and header.close_callback == close_key)
T.eq(#keys, 8)
local sent = {}
function terminal:transmit(value) sent[#sent+1] = value end
terminal.input_widget = {}
for _, name in ipairs{"upLine","downLine","scrollUp","scrollDown"} do
    terminal.input_widget[name] = function() sent[#sent+1] = name end
end
for i=1,4 do keys[i].callback() end
T.check(terminal.ctrl)
for i=6,7 do keys[i].callback(); keys[i].hold_callback() end
T.eq(table.concat(sent, "|"), "\t|/|\027|upLine|scrollUp|downLine|scrollDown")
local aliases_module = require("aliases")
local function top() local stack = k.ui.windows(); return stack[#stack] end
local directory = T.folder()
local function edit(file)
    aliases_module.filename = file
    aliases_module.parent = { transmit = action }
    aliases_module.updateKeyValues = noop
    aliases_module.kv_pairs = {{ "Create a new alias", "" }, "---", { "old", "one" }}
    aliases_module:editAlias("old","one")
    local f = top()
    f.fields[1].text, f.fields[2].text = "new", "two"
    f.button_table = { getButtonById = function(_, id)
        for _, b in ipairs(f.buttons[1]) do
            if b.id == id then return {enabled=true, callback=b.callback} end
        end
    end }
    return f
end
for _, i in ipairs{ 3, 2 } do
    k.ui.reset()
    local f = edit(directory.."/missing/list")
    local before = calls
    T.check(pcall(f.buttons[1][i].callback))
    T.eq(calls,before)
    T.eq(aliases_module.kv_pairs[3][1],"old")
    T.check(top() and top() ~= f)
    if top() and top() ~= f then ui:close(top()) end
    T.eq(top(), f)
    T.eq(f:getFields()[2], "two")
    T.check(f:onCloseDialog())
    T.eq(top(),nil)
end
k.ui.reset()
-- If replacing the destination fails, retry with the same two fields.
local file = directory.."/list"
local rename = os.rename
os.rename = function(from, to)
    if to == file then return nil, "Read-only destination" end
    return rename(from,to)
end
local f = edit(file)
local before = calls
f.buttons[1][3].callback()
T.eq(calls,before)
T.check(top() ~= f)
top():onBack()
T.eq(top(),f)
T.eq(f:getFields()[1],"new")
T.eq(io.open(file..".new"), nil)
os.rename = rename
f.buttons[1][3].callback()
local saved = assert(io.open(file))
T.check(saved:read("*a"):find('alias new="two"',1,true))
saved:close()
T.eq(aliases_module.kv_pairs[3][1],"new")
local after = calls
f.buttons[1][3].callback()
T.eq(calls,after)
f = edit(file)
f.buttons[1][2].callback()
local empty = assert(io.open(file))
T.eq(empty:read("*a"),"# Aliases generated by terminal emulator\n\n")
empty:close()
T.eq(#aliases_module.kv_pairs,2)
-- Removing entries while iterating used to leave the second matching
-- name on screen, even though the file no longer contained it.
for _, key in ipairs{3,2} do
    f = edit(file)
    table.insert(aliases_module.kv_pairs, {"old", "duplicate"})
    table.insert(aliases_module.kv_pairs, {"other", "keep"})
    local displayed
    aliases_module.updateKeyValues = function(self) displayed = self.kv_pairs end
    f.buttons[1][key].callback()
    local expected = { "# Aliases generated by terminal emulator\n\n" }
    for i = 3, #displayed do
        expected[#expected+1] = 'alias '..displayed[i][1]..'="'..displayed[i][2]..'"\n'
    end
    local written = assert(io.open(file))
    T.eq(written:read("*a"),table.concat(expected))
    written:close()
end
T.finish()
