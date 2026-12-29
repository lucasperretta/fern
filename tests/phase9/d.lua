-- run-host:
-- covers: patches/FernFields.lua patches/2-fern-dialogs-shared.lua patches/2-fern-dialogs-lists.lua
-- covers: patches/FernHardcover.lua
-- covers: patches/FernHardcoverCover.lua
-- covers: patches/FernScrollBar.lua
-- covers: patches/FernWindow.lua patches/FernTextPage.lua patches/FernNumber.lua
-- tier: everyday
-- Stock's own dialogs in Fern's shared window: every button, field and way out of the stock dialog is still
-- there, runs once and in the caller's code; long text and long lists have pages; fields keep what was typed
-- and stay above the keyboard; and a dialog that can't be drawn opens as stock built it.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq, noop = T.check, T.eq, function() end
local k, ui, widgets, Theme, F, M

local function load(width, height, without, prepare)
    k = T.koreader{ ui = "stock", width = width or 1264, height = height or 1680, color = true }
    widgets, ui = T.use("widgets"), k.ui.manager
    widgets.TextBoxWidget._evalCharWidthList = noop
    widgets.TextBoxWidget.scrollLines = noop
    local initBox = widgets.TextBoxWidget.init
    function widgets.TextBoxWidget:init(...) -- as stock's, a box with room to spare is as high as its text
        initBox(self, ...)
        if self.height_adjust then self.shown_lines = math.min(self.shown_lines, self.lines) end
    end
    -- As stock's, an icon knows its file.
    function widgets.IconWidget:init() self.file = self.file or "resources/icons/mdlight/" .. tostring(self.icon) .. ".svg" end
    T.module("ui/network/manager", {})
    if prepare then prepare() end
    T.module("ui/widget/textviewer", widgets.class{ init = noop }) -- stock's needs the PDF library
    Theme = T.patch("KoboTheme")
    -- The ARM scene exercises the actual glyph masks.
    Theme.tintedIcon = function(file, size) return widgets.IconWidget:new{ file = file, width = size, height = size } end
    T.patch("KoboPopup")
    if without then package.loaded.fern_fields = false end
    T.patch("2-fern-dialogs-shared")
    F, M = package.loaded.fern_fields, package.loaded.fern_dialogs_shared
end
load()
local Geom = require("ui/geometry")

local function viewOf(dialog) return (dialog.movable or dialog[1][1])[1] end
local function tap(dialog, x, y, ges)
    return dialog:handleEvent(require("ui/event"):new("Gesture", { ges = ges or "tap", pos = Geom:new{ x = x, y = y, w = 0, h = 0 } }))
end
-- Tap the middle of a control, where it was painted.
local function at(dialog, id)
    local view = viewOf(dialog)
    local c = view:control(id)
    if not c then return end
    return view.dimen.x + c.x + c.w / 2, view.dimen.y + c.y + c.h / 2
end
local function show(dialog) ui:show(dialog); ui:forceRePaint(); return dialog end
local function open(dialog) return ui:isWidgetShown(dialog) or false end
local function labels(view)
    local list = {}
    for _, a in ipairs(view.spec.actions or {}) do list[#list + 1] = a.label .. (a.primary and "*" or "") end
    return table.concat(list, "|")
end
local function rowOf(view, text)
    for _, c in ipairs(view.controls) do if c.button and c.button.text == text then return c.id end end
end

-- ── What becomes the title ──────────────────────────────────────────────
local function split(text) return table.concat({ F.split(text) }, " / ") end
local function ask(text) local a, b = F.question(text); return (a or "-") .. " / " .. (b or "-") end
eq(select(1, F.split("SSH needs Wi-Fi.\nConnect the Kobo first.")), "SSH needs Wi-Fi")
eq(select(2, F.split("SSH needs Wi-Fi.\nConnect the Kobo first.")), "Connect the Kobo first.")
eq(select(1, F.split("Couldn’t reach the server. Try again later.")), "Couldn’t reach the server")
eq(select(1, F.split("Page pinned.")), nil, "one sentence needs no title")
eq(select(1, F.split("Size: 12 MB\nPages: 300")), nil, "a list of values has no title")
eq(select(1, F.split(("long "):rep(40) .. "\nrest")), nil, "a long first line stays in the text")
eq(ask("Delete file permanently?\n\nTide Tables.pdf"), "Delete file permanently? / Tide Tables.pdf")
eq(ask("This can’t be undone. Delete the preset?"), "Delete the preset? / This can’t be undone.")
eq(ask("¿Borrar el historial?\nSe borra todo."), "¿Borrar el historial? / Se borra todo.")
eq(ask("Delete “Who?” now?"), "Delete “Who?” now? / -", "a question mark in a name does not end the question")

-- A name is never parted, and keeps its period.
for _, name in ipairs({ "Couldn’t open /mnt/onboard/E. A. Poe. Tales. Vol. 1.epub", "Couldn’t open Mr. Fox. The Tide Turns.epub",
    "The folder “Harbor stories. Part two” is empty", "Saved in Books/Harbor stories. Part two" }) do
    local title, whole = F.split(name)
    eq(title, nil, "no title is cut from " .. name); eq(whole, name)
end
eq(split("Couldn’t open the file. /mnt/onboard/Mr. Fox. Tales.epub"), "Couldn’t open the file / /mnt/onboard/Mr. Fox. Tales.epub",
    "a path may follow a sentence")
eq(ask("Delete “Harbor stories. Who? Part two”?"), "Delete “Harbor stories. Who? Part two”? / -")
eq(ask("Delete 'Harbor stories. Part two'?"), "Delete 'Harbor stories. Part two'? / -")
eq(ask("Delete Mr. Fox. Tales.epub?"), "Delete Mr. Fox. Tales.epub? / -")

-- ── Messages ────────────────────────────────────────────────────────────
local InfoMessage = require("ui/widget/infomessage")
do
    local home = { paintTo = noop, handleEvent = noop, dithered = true }
    local chrome = package.loaded.kobo_reader_chrome
    package.loaded.kobo_reader_chrome = { hasHomeStatusBar = function(window) return window == home end }
    show(home)
    local function dismiss(options, expected)
        local notice = show(InfoMessage:new(options))
        local box = notice.movable.dimen:copy()
        local before = #k.screen_refreshes
        ui:close(notice)
        ui:forceRePaint()
        eq(#k.screen_refreshes, before + 1, "one update on dismissal")
        local last = k.screen_refreshes[before + 1]
        eq(last.mode, expected, "notice dismissal over Home")
        check(last.x == box.x and last.y == box.y and last.w == box.w and last.h == box.h, "only the notice rectangle")
    end
    dismiss({ text = "Film", timeout = 1 }, "Full")
    k.settings.avoid_flashing_ui = true
    dismiss({ text = "Film", timeout = 1 }, "UI")
    k.settings.avoid_flashing_ui = nil
    dismiss({ text = "Wait…" }, "UI")
    k.screen.night_mode = true
    dismiss({ text = "Film", timeout = 1 }, "UI")
    k.screen.night_mode = false
    local notice = show(InfoMessage:new{ text = "Film", timeout = 1 })
    local before = #k.screen_refreshes
    ui:close(notice)
    ui:setDirty(home, function() return "ui", k.screen:getSize() end)
    ui:forceRePaint()
    eq(#k.screen_refreshes, before + 1, "the joined update still goes once")
    eq(k.screen_refreshes[before + 1].mode, "UI", "a later refresh of Home does not inherit a clearing flash")
    -- Show only the notice callback an unfamiliar queue. Stock keeps its own queue.
    for _, other in ipairs({ false, 42, {}, setmetatable({}, { __index = function() error("changed entry") end }) }) do
        local timed = show(InfoMessage:new{ text = "Film", timeout = 1 })
        local count = #k.screen_refreshes
        ui:close(timed)
        local saved
        ui:setDirty(nil, function()
            saved = ui._refresh_stack
            ui._refresh_stack = { saved[1], other }
            ui:setDirty(nil, function() ui._refresh_stack = saved end)
        end)
        local ok = pcall(ui.forceRePaint, ui)
        check(ok, "an unknown entry cannot stop a repaint")
        if not ok then
            ui._refresh_stack, ui._refresh_func_stack = saved, {}
            ui:forceRePaint()
        end
        eq(#k.screen_refreshes, count + 1, "one stock update")
        eq(k.screen_refreshes[count + 1].mode, "UI", "unknown queue leaves the entire request alone")
    end
    ui:close(home)
    package.loaded.kobo_reader_chrome = chrome
end
local dismissed = 0
local function message(more)
    more.dismiss_callback = function() dismissed = dismissed + 1 end
    return show(InfoMessage:new(more))
end
local m = message{ text = "SSH needs Wi-Fi.\nConnect the Kobo to Wi-Fi, then tap Start SSH." }
local view = viewOf(m)
eq(view.spec.title, "SSH needs Wi-Fi")
eq(m.text, "SSH needs Wi-Fi.\nConnect the Kobo to Wi-Fi, then tap Start SSH.", "the caller's text stays")
eq(view:getSize().w, 1072)
check(view:control("close"), "a × beside the title")
tap(m, at(m, "close"))
check(not open(m)); eq(dismissed, 1, "the × runs the caller's dismiss once")
m = message{ text = "Page pinned." }
eq(labels(viewOf(m)), "Close", "a short message has a Close button")
tap(m, at(m, "action1"))
check(not open(m)); eq(dismissed, 2)
m = message{ text = "Page pinned." }
tap(m, 5, 5)
check(not open(m), "a tap outside still closes"); eq(dismissed, 3)
m = message{ text = "Loading…" }
eq(#viewOf(m).controls, 0, "a wait promises no way out")
check(viewOf(m):getSize().h < 200, "and is one short line")
ui:close(m)
m = message{ text = "Saved.", timeout = 1 }
eq(#viewOf(m).controls, 0)
k.ui.advance(1.1)
check(not open(m), "a timed message closes itself")
m = message{ text = "Couldn’t save the file.\nThe disk is full.", icon = "notice-warning" }
eq(viewOf(m).spec.icon, "book-action-warning", "a failure keeps its warning mark")
ui:close(m)
m = message{ text = "Turn Bluetooth on when Fern starts or wakes so your device can reconnect. Turning it off by hand pauses this." }
eq(viewOf(m).spec.title, nil, "a long first sentence of help stays text")
eq(viewOf(m).spec.body, m.text); eq(labels(viewOf(m)), "Close")
ui:close(m)
m = message{ text = "Line one.\nLine two.", fern_title = "Page turns" }
eq(viewOf(m).spec.title, "Page turns", "row help takes the row's name")
eq(viewOf(m).spec.body, "Line one.\nLine two.")
ui:close(m)
m = message{ text = "Now shown", show_delay = 2 }
check(m.invisible, "a delayed message keeps its delay")
ui:close(m)

-- Pages of a long text, by tap and by page button.
local function key(name) return ui:sendEvent(require("ui/event"):new("KeyPress", require("device/key"):new(name, {}))) end
local before = dismissed
m = message{ text = "Regular expressions\n" .. ("A dot stands for any one character. "):rep(140) }
view = viewOf(m)
check(view:control("next"), "a long text has pages")
check(view:getSize().h <= 1680)
tap(m, at(m, "next"))
eq(view.page, 2, "the arrow turns the page")
key("RPgFwd")
check(open(m) and view.page == 3, "a page button turns the page instead of closing")
key("RPgBack")
eq(view.page, 2)
tap(m, view.dimen.x + 60, view.dimen.y + 400)
check(open(m), "a tap beside the arrows does not close a long text")
tap(m, 2, 2)
check(not open(m)); eq(dismissed, before + 1)
m = message{ text = "Page pinned." }
key("RPgFwd")
check(not open(m), "without pages a page button closes it")

-- Stock code reaches into a message's row, and builds it again in place.
m = InfoMessage:new{ text = "dummy" }
m:free(); m.text = "Indexing 1 / 4…\n\nTide Tables.pdf"; m:init()
local group = m.movable[1][1]
check(table.remove(group, 3) and group ~= nil, "the stock row is still there")
table.insert(group, widgets.TextWidget:new{ text = "x", face = widgets.Font:getFace("cfont", 20) })
m:paintTo(k.screen.bb, 0, 0)
check(m.movable[1].dimen.w > 0)
ui:show(m); ui:close(m)

-- A search in progress has a Cancel, and stock's words for a tap go.
m = message{ text = "Searching… (tap to cancel)" }
eq(viewOf(m).spec.body, "Searching…"); eq(labels(viewOf(m)), "Cancel", "the button that stops it says so")
before = dismissed; tap(m, at(m, "cancel")); check(not open(m)); eq(dismissed, before + 1, "and stops the search once")
-- A swipe turns the pages of a long text.
m = message{ text = "Regular expressions\n" .. ("A dot stands for any one character. "):rep(140) }
view = viewOf(m)
local function swipe(dialog, direction)
    local d = viewOf(dialog).dimen
    return dialog:handleEvent(require("ui/event"):new("Gesture", { ges = "swipe", direction = direction, distance = 300,
        pos = Geom:new{ x = d.x + 300, y = d.y + 300, w = 0, h = 0 } }))
end
local place = view.dimen.x
swipe(m, "west"); eq(view.page, 2, "a swipe to the left goes on"); swipe(m, "east"); eq(view.page, 1, "to the right, back")
swipe(m, "east"); eq(view.page, 1); eq(view.dimen.x, place, "a swipe at the first page doesn't move the window"); ui:close(m)

-- The network manager owns the lifetime of each original message.
for _, text in ipairs{ "Wi-Fi isn’t responding. Restarting the Kobo…",
        "Tip:\nLong press on this menu entry to configure HTTP proxy.", "Invalid proxy address" } do
    local notice = show(InfoMessage:new{ text=text })
    check(viewOf(notice).spec, "shared notice")
    eq(notice.text, text)
    ui:close(notice)
    check(not open(notice))
end
-- Wi-Fi waits keep their cancel.
local stopped = 0
local scan = InfoMessage:new{ text = "Scanning for Wi-Fi networks…", fern_wifi_scan = true }
scan.fern_cancel = function() stopped = stopped + 1; ui:close(scan) end
scan:init(); show(scan)
eq(viewOf(scan).spec.icon, "wifi")
tap(scan, at(scan, "cancel"))
eq(stopped, 1); check(not open(scan))
local aborted = 0
package.loaded["ui/network/manager"] = { pending_connection = true,
    _abortWifiConnection = function() aborted = aborted + 1 end }
local join = show(InfoMessage:new{ text = "Connecting to Wi-Fi…" })
check(viewOf(join):control("cancel"), "Connecting to Wi-Fi has a Cancel")
tap(join, at(join, "cancel"))
eq(aborted, 1); check(not open(join))
package.loaded["ui/network/manager"] = {}

-- ── Questions ───────────────────────────────────────────────────────────
local ConfirmBox, MultiConfirmBox = require("ui/widget/confirmbox"), require("ui/widget/multiconfirmbox")
local yes, no, other = 0, 0, 0
local function confirm(more)
    local spec = { text = "Delete file permanently?\n\nTide Tables.pdf", ok_text = "Delete",
        ok_callback = function() yes = yes + 1 end, cancel_callback = function() no = no + 1 end }
    for name, value in pairs(more or {}) do spec[name] = value end
    return show(ConfirmBox:new(spec))
end
local c = confirm()
view = viewOf(c)
eq(view.spec.title, "Delete file permanently?"); eq(view.spec.body, "Tide Tables.pdf")
eq(labels(view), "Cancel|Delete*", "Cancel left, the action right and filled")
check(not view:control("close"), "one way out: Cancel")
tap(c, at(c, "primary"))
eq(yes, 1); eq(no, 0); check(not open(c))
c = confirm()
tap(c, at(c, "action1"))
eq(yes, 1); eq(no, 1); check(not open(c))
c = confirm(); tap(c, 3, 3)
eq(no, 2, "a tap outside is Cancel"); check(not open(c))
c = confirm(); key("RPgFwd")
eq(no, 3, "a page button is Cancel"); check(not open(c))
c = confirm{ dismissable = false }; tap(c, 3, 3); key("RPgFwd")
check(open(c), "a question that needs an answer stays"); ui:close(c)
for _, label in ipairs{ "Discard", "Discard changes", "Delete", "Remove" } do
    local count = 0
    local function question()
        return confirm{ cancel_text = label, cancel_callback = function() count = count + 1 end }
    end
    c = question(); tap(c, 3, 3); check(not open(c))
    c = question(); key("RPgFwd"); check(not open(c))
    c = question(); c:onClose(); check(not open(c))
    eq(count, 0, label .. " needs an answer")
    c = question(); tap(c, at(c, "leave"))
    eq(count, 1)
    check(not open(c))
end
do
    local off = 0
    local function schedule()
        return confirm{ text = "Night mode", ok_text = "Turn on", cancel_text = "Turn off",
            cancel_callback = function() off = off + 1 end, other_buttons = {{{ text = "Cancel" }}} }
    end
    c = schedule(); tap(c, 3, 3)
    c = schedule(); key("RPgFwd")
    c = schedule(); c:onClose()
    eq(off, 0, "dismissing a schedule leaves it on")
    c = schedule(); tap(c, at(c, "leave"))
    eq(off, 1)
end
c = confirm{ keep_dialog_open = true }; tap(c, at(c, "primary"))
eq(yes, 2); check(open(c), "keep_dialog_open is respected"); ui:close(c)
c = confirm{ no_ok_button = true }
eq(labels(viewOf(c)), "Cancel"); ui:close(c)
c = confirm{ text = "You have unsaved changes.", ok_text = "Save", cancel_text = "Cancel",
    other_buttons = { { { text = "Discard", callback = function() other = other + 1 end } } } }
view = viewOf(c)
eq(view.spec.title, "Save your changes?"); eq(view.spec.body, "You have unsaved changes.")
eq(labels(view), "Cancel|Discard|Save*")
tap(c, at(c, "action2"))
eq(other, 1); check(not open(c))
c = confirm{ text = "This will take effect on next restart.", ok_text = "Restart now", cancel_text = "Restart later" }
eq(viewOf(c).spec.title, "Restart Fern to apply this?")
eq(labels(viewOf(c)), "Restart later|Restart now*"); ui:close(c)
-- More answers than fit side by side become rows. None is lost.
c = confirm{ other_buttons = { { { text = "Update with current settings", callback = function() other = other + 1 end },
    { text = "Rename" } }, { { text = "Move elsewhere" } } } }
view = viewOf(c)
eq(labels(view), "Cancel|Delete", "of five answers, deleting is not the main one")
for _, text in ipairs({ "Update with current settings", "Rename", "Move elsewhere" }) do check(rowOf(view, text), text) end
tap(c, at(c, rowOf(view, "Update with current settings")))
eq(other, 2); check(not open(c))
-- A held preset opens its sheet, with stock's own actions.
do
    local Presets = require("ui/presets")
    local list = { presets = { ["E. A. Evening."] = { size = 1 } }, buildPreset = function() return { size = 2 } end, loadPreset = noop }
    local function hold()
        local menu = { item_table = Presets.genPresetMenuItemTable(list), updateItems = noop }
        menu.item_table[2].hold_callback(menu, { idx = 2 })
        ui:forceRePaint()
        return ui._window_stack[#ui._window_stack].widget
    end
    c = hold(); view = viewOf(c)
    eq(view.spec.title, "E. A. Evening.", "its name is the title"); eq(view.spec.actions, nil)
    local names = {}
    for _, one in ipairs(view.controls) do if one.button then names[#names + 1] = one.button.text end end
    eq(table.concat(names, ", "), "Update with current settings, Rename, Delete")
    tap(c, at(c, "close")); check(not open(c), "× leaves it"); eq(list.presets["E. A. Evening."].size, 1)
    c = hold(); tap(c, at(c, rowOf(viewOf(c), "Update with current settings"))); check(not open(c))
    c = ui._window_stack[#ui._window_stack].widget; ui:forceRePaint(); tap(c, at(c, "primary"))
    eq(list.presets["E. A. Evening."].size, 2, "Update asks and saves"); k.ui.advance(3)
    c = hold(); tap(c, at(c, rowOf(viewOf(c), "Delete")))
    c = ui._window_stack[#ui._window_stack].widget; ui:forceRePaint(); tap(c, at(c, "primary"))
    eq(next(list.presets), nil, "Delete asks and deletes")
end
-- An option a caller adds is the caller's own widget.
local CheckButton = require("ui/widget/checkbutton")
c = ConfirmBox:new{ text = "Remove the book?", ok_text = "Remove", ok_callback = noop }
eq(c:getAddedWidgetAvailableWidth(), 984)
local keep = CheckButton:new{ text = "Keep the notes", parent = c }
c:addWidget(keep); show(c)
check(keep.dimen.x > 0, "the option is painted")
eq(keep._checkmark._fern_color, "selection", "its box and check have the accent color")
tap(c, keep.dimen.x + 10, keep.dimen.y + 10)
eq(keep.checked, true, "and takes its own tap"); check(open(c)); ui:close(c)

-- Two choices and the Wi-Fi labels.
local off, connect = 0, 0
c = show(MultiConfirmBox:new{ text = "Wi-Fi is on, but not connected.\nHow would you like to proceed?",
    choice1_text = "Turn Wi-Fi off", choice1_callback = function() off = off + 1 end,
    choice2_text = "Connect", choice2_callback = function() connect = connect + 1 end, choice2_enabled = false })
eq(labels(viewOf(c)), "Cancel|Turn off|Connect*")
check(not c.text:find("proceed"), "the redundant question goes")
tap(c, at(c, "primary")); eq(connect, 0, "a disabled choice does nothing"); check(open(c))
tap(c, at(c, "action2")); eq(off, 1); check(not open(c))
-- A default: the current choice has a check, a tap saves.
local left, right = 0, 0
local function default()
    return show(MultiConfirmBox:new{
        text = "The default (★) for newly opened books is right-to-left (RTL) page turning.\n\nWould you like to change it?",
        choice1_text = "LTR", choice1_callback = function() left = left + 1 end,
        choice2_text_func = function() return "RTL (★)" end, choice2_callback = function() right = right + 1 end,
        cancel_callback = function() no = no + 1 end })
end
c = default(); view = viewOf(c)
eq(view.spec.title, "Default page turns")
local ltr, rtl = rowOf(view, "Left to right"), rowOf(view, "Right to left")
check(ltr and rtl and view:control("close"), "two rows and a ×")
check(view:control(rtl).button.checked_func() and not view:control(ltr).button.checked_func())
tap(c, at(c, ltr)); eq(left, 1); check(not open(c))
c = default(); before = no; tap(c, at(c, "close")); eq(no, before + 1, "the × is Cancel"); check(not open(c)); eq(left, 1)

-- ── Choices ─────────────────────────────────────────────────────────────
local ButtonDialog, ButtonSelector = require("ui/widget/buttondialog"), require("ui/widget/buttonselector")
local ran, held = {}, {}
local function entry(text, more)
    local b = { text = text, callback = function() ran[#ran + 1] = text end }
    for name, value in pairs(more or {}) do b[name] = value end
    return b
end
local d = show(ButtonDialog:new{ title = "Tide Tables.pdf", buttons = {
    { entry("Rename"), entry("Delete", { hold_callback = function() held[#held + 1] = "Delete" end }) },
    { entry("Show folder", { enabled = false, allow_hold_when_disabled = true,
        hold_callback = function() held[#held + 1] = "folder" end }) } } })
view = viewOf(d)
eq(view.spec.title, "Tide Tables.pdf"); check(view:control("close"))
for i, text in ipairs({ "Rename", "Delete" }) do tap(d, at(d, rowOf(view, text))); eq(ran[i], text); eq(#ran, i) end
tap(d, at(d, rowOf(view, "Show folder"))); eq(#ran, 2, "a disabled row does nothing")
local x, y = at(d, rowOf(view, "Delete"))
tap(d, x, y, "hold"); eq(held[1], "Delete"); check(tap(d, x, y, "hold_release")); eq(#ran, 2, "a hold is no tap")
x, y = at(d, rowOf(view, "Show folder")); tap(d, x, y, "hold"); eq(held[2], "folder", "a hold on a disabled row still answers")
tap(d, x, y, "hold_release")
eq(d.movable.alpha, nil, "a hold does not fade the window")
tap(d, at(d, "close")); check(not open(d))
-- A caller changes a button in place, or finds where it is.
d = show(ButtonDialog:new{ title = "Sort by", buttons = { { entry("Title", { id = "t" }) }, { entry("Author") } } })
local b = d:getButtonById("t")
check(b.dimen.y > viewOf(d).dimen.y and b.dimen.h >= 100, "a button knows its place")
b:setText("Title ↑", b.width); b:refresh()
check(rowOf(viewOf(d), "Title ↑"), "a new label shows")
b:disable(); ui:forceRePaint()
tap(d, at(d, rowOf(viewOf(d), "Title ↑"))); eq(#ran, 2)
d:setTitle("Order"); eq(viewOf(d).spec.title, "Order")
ui:close(d)
-- Its own Cancel, and one that needs a choice.
d = show(ButtonDialog:new{ title = "Remove pinned page?", buttons = { { entry("Cancel"), entry("Remove") } } })
eq(labels(viewOf(d)), "Cancel|Remove*"); check(not viewOf(d):control("close")); ui:close(d)
d = show(ButtonDialog:new{ title = "Choose", dismissable = false, buttons = { { entry("One") }, { entry("Two") } } })
check(not viewOf(d):control("close"), "no × on a choice that has to be made")
tap(d, 2, 2); check(open(d)); ui:close(d)
local closed = 0
d = show(ButtonDialog:new{ title = ("A long message in a title "):rep(8), tap_close_callback = function() closed = closed + 1 end,
    buttons = { { entry("One") }, { entry("Two") } } })
eq(labels(viewOf(d)), "Close", "a message without a title has Close"); tap(d, at(d, "action1")); eq(closed, 1); check(not open(d))
d = show(ButtonDialog:new{ buttons = { { entry("One") } } }); tap(d, 2, 2); check(not open(d))
-- Standing last makes no main answer, and a value in force is marked, not filled.
for expected, texts in pairs({ ["Cancel|Next"] = { "Cancel", "Next" }, ["Cancel|true|false"] = { "Cancel", "true", "false" },
    ["Cancel|Log in|Register"] = { "Cancel", "Log in", "Register" }, ["Cancel|Info|Save*"] = { "Cancel", "Info", "Save" },
    ["Cancel|Delete|Save*"] = { "Cancel", "Delete", "Save" }, ["Cancel|Delete*"] = { "Cancel", "Delete" } }) do
    local row = {}
    for i, text in ipairs(texts) do row[i] = entry(text) end
    d = show(ButtonDialog:new{ title = "Choose", buttons = { row } }); eq(labels(viewOf(d)), expected); ui:close(d)
end
c = show(MultiConfirmBox:new{ text = "Delete them too?", choice1_text = "Yes", choice2_text = "No" })
eq(labels(viewOf(c)), "Cancel|Yes|No"); ui:close(c)
d = show(ButtonDialog:new{ title = "Columns", buttons = { { entry("Two", { checked_func = function() return true end }),
    entry("Three", { checked_func = function() return false end }) } } })
eq(viewOf(d).spec.actions, nil, "values are rows"); eq(viewOf(d).items[1] and rowOf(viewOf(d), "Two") ~= nil, true)
local function shows(dialog, part)
    for i, item in ipairs(viewOf(dialog).items) do
        local w = item.widget
        if w and (w.file and w.file:find(part, 1, true) or w.text == part) then return i, item end
    end
end
check(shows(d, "ink/check.svg"), "the one in force has a check"); ui:close(d)
do
    local buttons = { show_parent = { input = "false" }, buttons = { { { text = "Cancel", id = "close" }, { text = "Default" },
        { text = "true" }, { text = "false" } } } }
    F.prepare(buttons)
    local row = buttons.buttons[1]
    for _, one in ipairs(row) do eq(one._fern_primary, false, one.text .. " is not filled") end
    eq(row[4]._fern_current, true, "the value in force is marked"); eq(row[3]._fern_current, nil)
    buttons = { buttons = { { { text = "Cancel", id = "close" }, { text = "Info" }, { text = "Add" } } } }
    F.prepare(buttons); eq(buttons.buttons[1][3]._fern_primary, true)
end
-- A name as title: whole, with its period.
for _, name in ipairs({ "Mr. Fox. Vol. 2. The Tide Turns.epub", "E. A. Poe etc.", "Harbor. Storms", "Who is there? A tale" }) do
    d = show(ButtonDialog:new{ title = name, buttons = { { entry("Open") } } })
    eq(viewOf(d).spec.title, name); eq(viewOf(d).spec.body, nil); ui:close(d)
end
-- Rows a caller laid out: a label with − and +, a row of icons and the levels of a tree.
local function steps(text) return { entry(text, { align = "left" }), entry("\u{2796}", { width = 126 }), entry("\u{2795}", { width = 126 }) } end
local function bookMap()
    local list = {}
    for i = 1, 6 do list[i] = { entry("Switch current/initial view " .. i, { align = "left" }) } end
    for i, text in ipairs({ "Chapter levels", "Page-slot width", "10-page markers" }) do list[6 + i] = steps(text) end
    return show(ButtonDialog:new{ width = 1100, shrink_unneeded_width = true, buttons = list,
        anchor = function() return Geom:new{ x = 0, y = 0, w = 50, h = 50 } end })
end
for _, size in ipairs({ { 1264, 1680 }, { 1680, 1264 } }) do
    k.screen.getWidth, k.screen.getHeight = function() return size[1] end, function() return size[2] end
    d = bookMap(); view = viewOf(d)
    local first = view:control(rowOf(view, "Page-slot width"))
    check(first and first.w >= view:textWidth("Page-slot width", 38), "the label has room for its words")
    local signs = 0
    for _, one in ipairs(view.controls) do
        if one.button and one.button.text == "\u{2795}" then signs = signs + 1; check(one.w >= 126 and one.w < 200, "+ stays narrow: " .. one.w) end
    end
    eq(signs, 3); check(not view:control("rows_next"), "and the menu is one page"); check(view.dimen.h <= size[2])
    ui:close(d)
end
k.screen.getWidth, k.screen.getHeight = nil, nil
d = show(ButtonDialog:new{ buttons = { { entry(nil, { icon = "chevron.left" }), entry("1 / 20", { width = 316 }), entry(nil, { icon = "chevron.right" }),
    entry(nil, { icon = "appbar.search" }) } } })
for _, name in ipairs({ "chevron.left", "chevron.right", "appbar.search" }) do check(shows(d, name), name .. " is shown") end
ui:close(d)
d = show(ButtonDialog:new{ buttons = { { entry(nil, { icon = "chevron.left" }), entry(nil, { icon = "chevron.right" }) } } })
check(shows(d, "chevron.left") and shows(d, "chevron.right"), "a single pair of icons too"); ui:close(d)
d = show(ButtonDialog:new{ buttons = { { entry("/mnt/onboard") }, { entry(" └ Harbor") }, { entry("  └ E. A. Poe") } } })
local x1, x2, x3 = select(2, shows(d, "/mnt/onboard")), select(2, shows(d, "└ Harbor")), select(2, shows(d, "└ E. A. Poe"))
check(x1.x < x2.x and x2.x < x3.x, "each level stands further in"); ui:close(d)
-- A long list has pages of rows and opens at the current one.
local rows = {}
for i = 1, 30 do rows[i] = { entry("Row " .. i, { checked_func = function() return i == 20 end }) } end
d = show(ButtonDialog:new{ title = "Rows", buttons = rows }); view = viewOf(d)
check(rowOf(view, "Row 20"), "opens at the current row"); check(not rowOf(view, "Row 1"))
local tall = view.dimen.h
tap(d, at(d, "rows_prev")); check(rowOf(view, "Row 9") and rowOf(view, "Row 16")); eq(view.dimen.h, tall)
key("RPgBack"); check(rowOf(view, "Row 1") and rowOf(view, "Row 8"), "page buttons turn the rows"); check(open(d))
swipe(d, "west"); check(rowOf(view, "Row 9"), "a swipe turns them too"); swipe(d, "east"); check(rowOf(view, "Row 1"))
local where = d:getScrolledOffset(); ui:close(d)
d = ButtonDialog:new{ title = "Rows", buttons = rows }; d:setScrolledOffset(where); show(d)
check(rowOf(viewOf(d), "Row 1"), "a list opens again where it was"); ui:close(d)
-- The screenshot notice.
d = show(ButtonDialog:new{ title = "Screenshot saved to:\n\n/mnt/shots/Shot_1.png\n", buttons = {
    { entry("Delete"), entry("Set as book cover") }, { entry("View"), entry("Set as wallpaper") } } })
eq(viewOf(d).spec.title, "Screenshot saved"); check(viewOf(d):control("close"))
local shown = {}
for _, c in ipairs(viewOf(d).controls) do if c.button then shown[#shown + 1] = c.button.text end end
eq(table.concat(shown, ", "), "View, Set as wallpaper, Set as book cover, Delete", "every action, Delete last")
ui:close(d)
-- The text viewer's menu and its search, with stock's own actions.
do
    local on, ran = { mono = false, justify = true }, 0
    local stock = { onShowMenu = function() return show(ButtonDialog:new{ buttons = {
        { { text = "Font size: 20", callback = function() ran = ran + 1 end } },
        { { text = "Monospace font", checked_func = function() return on.mono end, callback = function() on.mono = not on.mono end } },
        { { text = "Justify", checked_func = function() return on.justify end, callback = noop } } } }) end }
    d = F.viewerMenu(stock.onShowMenu)
    eq(viewOf(d).spec.title, "Text options"); check(rowOf(viewOf(d), "Font size: 20"))
    local line = viewOf(d).owner._fern_table.buttons_layout
    check(shows(d, "Font size") and shows(d, "20"), "the value stands at the right")
    check(select(2, shows(d, "20")).x > select(2, shows(d, "Font size")).x + 300)
    check(line[1][1]._fern_opens and line[2][1]._fern_switch and line[3][1]._fern_switch, "switches have boxes, the size an arrow")
    tap(d, at(d, rowOf(viewOf(d), "Monospace font"))); check(on.mono, "a switch still switches"); check(open(d), "and the menu stays")
    ui:close(d)
    eq(rawget(ButtonDialog, "new"), nil, "the next window is made as before")
    check(not pcall(F.viewerMenu, function() error("stock failed") end)); eq(rawget(ButtonDialog, "new"), nil, "also after a failure")
end
-- The clipboard of a held text field, with stock's own buttons.
do
    local clip, ran = "Low tide\nat six " .. ("ö"):rep(80), {}
    local function act(text, enabled) return { text = text, enabled = enabled, callback = function() ran[#ran + 1] = text end } end
    local TextViewer = require("ui/widget/textviewer")
    local function hold() return show(TextViewer:new{ title = "Clipboard", show_menu = false, text = clip, modal = true, buttons_table = {
        { act("Delete all"), act("Undo last deletion", false) }, { act("Copy all"), act("Copy line"), act("Copy word") },
        { act("Select"), act("Paste"), act("\u{F435}") } } }) end
    d = hold(); shown = {}
    for _, c in ipairs(viewOf(d).controls) do if c.button then shown[#shown + 1] = c.button.text end end
    eq(table.concat(shown, ", "), "Show whole text, Copy all, Copy line, Copy word, Select, Paste, Snippets, Undo last deletion, Delete all")
    check(d.modal, "it stays over the keyboard"); check(viewOf(d):control("close"))
    eq(d._fern_sub:sub(1, 15), "Low tide at six"); check(d._fern_sub:sub(-3) == "…", "a long text is cut at a whole letter")
    tap(d, at(d, rowOf(viewOf(d), "Snippets"))); eq(table.concat(ran, ","), "\u{F435}", "one tap runs one action")
    tap(d, at(d, rowOf(viewOf(d), "Undo last deletion"))); eq(#ran, 1, "an action stock turned off does nothing")
    tap(d, at(d, rowOf(viewOf(d), "Show whole text")))
    local whole = ui._window_stack[#ui._window_stack].widget
    eq(whole.text, clip, "the whole text can still be read"); check(whole ~= d and whole.modal, "over the keyboard"); ui:close(whole)
    tap(d, 5, 5); check(not open(d), "a tap outside closes it"); eq(#ran, 1)
    clip = "Low tide"; d = hold(); check(not rowOf(viewOf(d), "Show whole text"), "a short text is shown already"); ui:close(d)
    local clipboard = F.clipboard
    F.clipboard = function() error("no room") end
    d = hold(); check(d.buttons_table, "stock's window opens when the list can't be made"); ui:close(d)
    F.clipboard = clipboard
end
ui:close(d)
-- Several choices at once.
local chosen
d = show(ButtonSelector:new{ title = "Colors", multi_choice = true, values = { { "Red", "r" }, { "Blue", "b" } },
    current_value = { r = true }, callback = function(v) chosen = v end })
view = viewOf(d); eq(labels(view), "Apply*")
tap(d, at(d, rowOf(view, "Blue"))); check(view:control(rowOf(view, "Blue")).button.checked_func())
tap(d, at(d, rowOf(view, "None"))); check(not view:control(rowOf(view, "Red")).button.checked_func())
tap(d, at(d, rowOf(view, "Red"))); tap(d, at(d, "primary"))
eq(chosen and chosen.r, true); eq(chosen and chosen.b, nil); check(not open(d))

-- ── The globe key's layouts ─────────────────────────────────────────────
local Chooser = require("ui/widget/keyboardlayoutdialog")
local settings = G_reader_settings
settings:saveSetting("keyboard_layouts", { "es", "fr" })
local set, forced = {}, 0
local keyboard = { dimen = Geom:new{ w = 1264, h = 640 }, lang_to_keyboard_layout = { en = "", es = "", fr = "", de = "", el = "" } }
local state = {}
function keyboard:getKeyboardLayout() if state.force_current_layout then forced = forced + 1 end return "en" end
function keyboard:setKeyboardLayout(id) set[#set + 1] = id end
local globe = { keyboard = keyboard }
local function layouts()
    globe.keyboard_layout_dialog = Chooser:new{ parent = globe, keyboard_state = state }
    return show(globe.keyboard_layout_dialog)
end
local function names(dialog)
    local list = {}
    for _, line in ipairs(dialog._fern_table.buttons_layout) do list[#list + 1] = line[1].text end
    return table.concat(list, "|")
end
d = layouts(); view = viewOf(d)
eq(view.spec.title, "Keyboard layout"); check(view:control("close"), "the × keeps the layout")
eq(names(d), "English|Español|Français|More layouts", "the active layout first, then those in use")
check(view:control(rowOf(view, "English")).button.checked_func(), "the active one is checked"); eq(forced, 1)
check(view.dimen.y + view.dimen.h <= 1680 - 640, "the list is above the keyboard")
tap(d, at(d, rowOf(view, "Español"))); eq(table.concat(set, ","), "es", "a tap switches"); check(not open(d))
d = layouts(); tap(d, at(d, rowOf(viewOf(d), "English"))); eq(#set, 1, "the active layout is not set again"); check(not open(d))
d = layouts(); tap(d, at(d, rowOf(viewOf(d), "More layouts"))); check(not open(d))
d = globe.keyboard_layout_dialog; ui:forceRePaint(); check(open(d)); eq(names(d), "Deutsch|Ελληνικά", "every other layout")
tap(d, at(d, rowOf(viewOf(d), "Deutsch"))); eq(set[2], "de"); check(not open(d))
d = layouts(); tap(d, at(d, "close")); eq(#set, 2, "× changes nothing"); check(not open(d))

-- The keyboard's own globe key, with three layouts in use: a tap goes on, a hold opens the list.
do
    settings:saveSetting("keyboard_layouts", { "en", "es", "fr" })
    settings:saveSetting("keyboard_layout", "en")
    local load_file = dofile -- stock's layouts name their files from its own folder
    dofile = function(path) return load_file(path:match("^frontend/") and T.stock() .. "/" .. path or path) end
    local Keyboard = require("ui/widget/virtualkeyboard")
    local board = Keyboard:new{ inputbox = { parent = {} } }
    local function globeKey()
        for _, row in ipairs(board.layout) do
            for _, key in ipairs(row) do if board.utf8mode_keys[key.label] then return key end end
        end
    end
    globeKey().callback(); eq(settings:readSetting("keyboard_layout"), "es", "a tap goes to the next layout")
    local key = globeKey(); key.hold_callback(); ui:forceRePaint()
    eq(key.popup, nil, "a hold opens no popup of keys"); d = key.keyboard_layout_dialog
    check(d and open(d), "it opens the list")
    check(d and viewOf(d):control(rowOf(viewOf(d), "Español")).button.checked_func(), "with the active layout checked")
    check(next(key.key_chars), "a swipe on the key works as before"); if d then ui:close(d) end
    dofile = load_file
end

-- ── The text viewer's buttons ───────────────────────────────────────────
do
    local did = {}
    local function mark(name) return function() did[#did + 1] = name end end
    local viewer = { scroll_widget = { scrollText = function(_, by) did[#did + 1] = "page " .. by end } }
    local copy = { { text = "Copy", callback = mark("copy") } }
    local table_of = { show_parent = viewer, buttons = { copy, {
        { text = "Find", id = "find", callback = mark("find"), hold_callback = mark("find held") },
        { text = "⇱", id = "top", callback = mark("top"), hold_callback = mark("held") },
        { text = "⇲", id = "bottom", callback = mark("bottom"), hold_callback = mark("held") },
        { text = "Close", callback = mark("close") } } } }
    F.viewerButtons(table_of)
    eq(table_of.buttons[1], copy, "a caller's own row stays")
    local ids = {}
    for _, one in ipairs(table_of.buttons[2]) do
        ids[#ids + 1] = one.id
        if one.callback then one.callback() end
    end
    eq(table.concat(ids, " "), "top page_back page_count page_next bottom")
    eq(table.concat(did, ", "), "top, page -1, page 1, bottom", "each arrow runs its own action")
    viewer._fern_find.callback(); viewer._fern_find.hold_callback()
    eq(did[5] .. ", " .. did[6], "find, find held", "Find goes to the header with its hold")
    table_of.buttons[2][1].hold_callback(); eq(did[7], "held")
end

-- Its text is in the serif, unless Monospace font is on. No text has a ground of its own.
do
    local Scroll, BB = require("ui/widget/scrolltextwidget"), require("ffi/blitbuffer")
    local sans = widgets.Font:getFace("x_smallinfofont", 20)
    for _, mono in ipairs({ false, true }) do
        local viewer = { monospace_font = mono, width = 900 }
        F.startViewer(viewer)
        local text = F.onPaper(function() return Scroll:new{ text = "Low tide", face = sans, width = 800, height = 400, dialog = viewer } end)
        eq(text.face == sans, mono, "only a monospace text keeps its font")
        if not mono then eq(text.face.orig_font, "NotoSerif-Regular.ttf") end
        check(not BB.isColor8(text.text_widget.bgcolor), "the ground is the window's color, not its gray")
    end
    eq(Scroll:new{ text = "x", face = sans, width = 800, height = 400, dialog = {} }.face, sans, "other texts keep their font")
end

-- ── Pickers ─────────────────────────────────────────────────────────────
local Spin = require("ui/widget/spinwidget")
local got
local spin = show(Spin:new{ title_text = "Font size", value = 22, value_min = 12, value_max = 40, value_step = 1,
    default_value = 18, ok_text = "Set", callback = function(w) got = w.value end })
eq(spin.movable[1]:getSize().w, F.width() + 2 * 4, "a picker is as wide as the other windows")
local picker = spin.value_widget
check(picker._fern_steppers, "− and + stand beside the number")
local texts = {}
for _, line in ipairs(spin._fern_table.buttons_layout) do
    for _, one in ipairs(line) do texts[#texts + 1] = one.text end
end
eq(table.concat(texts, "|"), "Reset to 18|Close|Set")
spin:onClose(); check(not open(spin)); eq(got, nil, "leaving changes nothing")

-- The two footnote constructors hand ReaderLink the window it owns.
do
    T.patch("FernTextPage")
    local reader = { instance = { document = {} } }
    T.module("apps/reader/readerui", reader)
    local window, saved
    local function openSize(fixed)
        window = Spin:new{ title_text="Set footnote popup font size", value=fixed and 30 or -2,
            value_min=fixed and 12 or -10, value_max=fixed and 255 or 5,
            extra_text="Switch", extra_callback=function() ui:close(window); openSize(not fixed) end,
            callback=function(spin) saved=spin.value end }
        show(window)
    end
    openSize(false)
    local original = window
    window:activate("switch")
    check(not open(original) and open(window))
    window:activate("plus")
    window:activate("primary")
    eq(saved, 31)
    openSize(false)
    reader.instance.document = {}
    window:activate("primary")
    eq(saved, 31)
    window:onBack()
    package.loaded["apps/reader/readerui"] = nil
end

-- ── A rejected text says why under the field ────────────────────────────
do
    local edited = 0
    local input = { text = "Sea", edit_callback = function() edited = edited + 1 end }
    function input:getText() return self.text end
    local save = { text = "Save", enable = function(b) b.enabled = true end, disable = function(b) b.enabled = false end }
    local rows_of = { {}, {}, {}, {}, resetLayout = noop }
    local form = { width = 1064, _input_widget = input, fullscreen = true, title_bar = rows_of[1], dialog_frame = { rows_of },
        button_table = { buttons = { { { text = "Save", _fern_primary = true } } }, buttons_layout = { { save } } } }
    F.fail(form, "A folder with this name already exists.")
    check(form._fern_strip and form._fern_strip:getSize().h > 28); eq(save.enabled, false, "the main action waits")
    input.edit_callback(); eq(edited, 1, "the caller hears of every edit"); eq(save.enabled, false, "the same text stays rejected")
    input.text = "Seas"; input.edit_callback()
    eq(save.enabled, true, "another text can be saved"); eq(form._fern_strip, nil)
end

-- ── Notices, themes and failures ────────────────────────────────────────
local Notification = require("ui/widget/notification")
local toast = Notification:new{ text = "Page pinned" }
eq(toast.frame.radius, 22); eq(toast[1][2], toast.frame, "a toast has no shadow")
d = show(ConfirmBox:new{ text = "Delete the preset?", ok_text = "Delete", ok_callback = noop })
view = viewOf(d)
Theme.set("palette", "sky"); view:getSize(); check(view.theme == Theme.resolved(), "an open window follows the theme")
ui:close(d)
-- Without FernFields, or when a window can't be drawn, stock's own dialog opens with its buttons.
local function find(widget, test)
    for _, child in ipairs(widget) do
        if type(child) == "table" then
            local found = test(child) and child or find(child, test)
            if found then return found end
        end
    end
end
local function hasButton(dialog, text) return find(dialog, function(w) return w.label_widget and w.text == text end) end
package.loaded.logger.warn = noop
local embed = F.embedQuestion
F.embedQuestion = function() error("cannot draw") end
yes = 0
d = show(ConfirmBox:new{ text = "Delete the preset?", ok_text = "Delete", ok_callback = function() yes = yes + 1 end })
check(hasButton(d, "Cancel") and hasButton(d, "Delete"), "a question that can't be drawn keeps its buttons")
hasButton(d, "Delete").callback(); eq(yes, 1); check(not open(d)); eq(d.text, "Delete the preset?", "and its whole text")
F.embedQuestion = embed
load(nil, nil, true)
ConfirmBox, ButtonDialog = require("ui/widget/confirmbox"), require("ui/widget/buttondialog")
d = show(ConfirmBox:new{ text = "Delete the preset?", ok_text = "Delete" })
check(hasButton(d, "Delete"), "without FernFields, stock's question opens"); ui:close(d)

-- ── The main answer ─────────────────────────────────────────────────────
load()
do
    ConfirmBox, MultiConfirmBox = require("ui/widget/confirmbox"), require("ui/widget/multiconfirmbox")
    -- Of three or more, only an answer that says so by itself is filled. What gives something up never is,
    -- just for standing last.
    for _, expected in ipairs({ "Cancel|Open|Another", "Cancel|Default|Fallback", "Cancel|Close|Quit", "Cancel|http://|https://",
        "Cancel|Retry|Abort", "Cancel|Rename|Delete", "Cancel|Save|Open", "Cancel|Turn off|Connect*", "Cancel|Choose folder|Download*" }) do
        local names = {}
        for name in expected:gsub("%*", ""):gmatch("[^|]+") do names[#names + 1] = name end
        c = show(MultiConfirmBox:new{ text = "What now?", cancel_text = names[1], choice1_text = names[2], choice2_text = names[3] })
        eq(labels(viewOf(c)), expected); ui:close(c)
    end
    c = show(ConfirmBox:new{ text = "Open it?", ok_text = "Open", other_buttons = { { { text = "Walk me there" } } } })
    eq(labels(viewOf(c)), "Cancel|Walk me there|Open*"); ui:close(c)
    for expected, texts in pairs({ ["Continue|Abort"] = { "Continue", "Abort" }, ["Cancel|Delete*"] = { "Cancel", "Delete" },
        ["Cancel|Quit*"] = { "Cancel", "Quit" }, ["Restart later|Restart now*"] = { "Restart later", "Restart now" },
        -- Beside anything else than a plain way out, only a main action by its own label is filled.
        ["Close|Set as home*"] = { "Close", "Set as home" }, ["Later|Install*"] = { "Later", "Install" },
        ["Keep empty file|Delete file"] = { "Keep empty file", "Delete file" }, ["Keep timer|Stop timer"] = { "Keep timer", "Stop timer" },
        ["Don't prune|Prune"] = { "Don't prune", "Prune" }, ["Do not save|Save anyway"] = { "Do not save", "Save anyway" },
        ["Here only|Here and under"] = { "Here only", "Here and under" }, ["Don't refresh|Refresh"] = { "Don't refresh", "Refresh" },
        ["Download|Open"] = { "Download", "Open" } }) do
        c = show(ConfirmBox:new{ text = "What now?", cancel_text = texts[1], ok_text = texts[2] })
        eq(labels(viewOf(c)), expected); ui:close(c)
    end
end

-- Three answers with long words stand one below the other. No word breaks, and each runs its own action.
for _, size in ipairs({ { 1264, 1680 }, { 1680, 1264 } }) do
    load(size[1], size[2])
    ConfirmBox, MultiConfirmBox = require("ui/widget/confirmbox"), require("ui/widget/multiconfirmbox")
    local did = {}
    local function mark(name) return function() did[#did + 1] = name end end
    local function long(text)
        return show(MultiConfirmBox:new{ text = "Die Verbindung wurde unterbrochen.\n" .. (text or "Wie weiter?"), cancel_text = "Verbindungsabbruch",
            cancel_callback = mark("no"), choice1_text = "Netzwerkeinstellungen öffnen", choice1_callback = mark("one"),
            choice2_text = "Wiederverbinden", choice2_callback = mark("two") })
    end
    c = long(); view = viewOf(c)
    local answers, bottom = {}, 0
    for _, one in ipairs(view.controls) do
        if one.id ~= "close" then
            answers[#answers + 1] = one
            check(one.y >= bottom and one.w > 900, "each answer has a line of its own"); bottom = one.y + one.h
        end
    end
    eq(#answers, 3, "every answer, and no × beside them")
    check(bottom + 20 <= view.dimen.h and view.dimen.h <= size[2], "all inside the window")
    tap(c, at(c, "leave")); eq(table.concat(did, ","), "no"); check(not open(c))
    c = long(); tap(c, at(c, "action1")); eq(did[2], "two"); check(not open(c))
    c = long(); tap(c, at(c, "action2")); eq(did[3], "one"); check(not open(c))
    c = long(); tap(c, 3, 3); check(not open(c), "a tap outside closes it")
    c = long(("Ein langer Satz über die Verbindung. "):rep(60)); view = viewOf(c)
    check(view:control("next") and view.dimen.h <= size[2], "a long text has pages above the answers"); ui:close(c)
    -- Words that just fit in regular type break in the bold of the main answer.
    local wide = widgets.TextWidget.getSize
    function widgets.TextWidget:getSize()
        local own = wide(self)
        if self.face.orig_font == "tfont" then own.w = own.w * 2 end
        return own
    end
    c = show(MultiConfirmBox:new{ text = "What now?", choice1_text = "Choose folder", choice2_text = "Download" })
    eq(viewOf(c).spec.actions, nil, "the main answer is measured in its own type")
    check(viewOf(c):control("primary").y < viewOf(c):control("leave").y, "the main answer comes first, Cancel last"); ui:close(c)
end

-- ── Text lined up with spaces ───────────────────────────────────────────
for _, size in ipairs({ { 1264, 1680 }, { 1680, 1264 } }) do
    load(size[1], size[2])
    InfoMessage = require("ui/widget/infomessage")
    local mono = widgets.Font:getFace("scfont", 20)
    local times = "Information about the sun in (Low Harbor):\n\nSolar midnight:   0:52\n"
        .. ("    Astronomic:   5:31:20 (💡100% + ☾) and more words of a longer language than this one\n"):rep(16) .. "Sunrise:          7:12"
    m = show(InfoMessage:new{ text = times, face = mono, width = 1500 })
    view = viewOf(m)
    local shown = view[1] and view[1][3] -- stock's own text box
    check(shown and shown.text == times and shown.face.orig_font == "scfont", "the whole text in the caller's type, spaces kept")
    check(shown and shown.face.orig_size < 20, "smaller, so that no line wraps")
    local widest = 0
    for line in times:gmatch("[^\n]+") do
        local text = widgets.TextWidget:new{ text = line, face = shown and shown.face or mono }
        widest = math.max(widest, text:getSize().w)
    end
    check(shown and widest <= shown.width, "the widest line fits")
    check(not view.tight, "with space above and below")
    check(view.dimen.h <= size[2] and view.dimen.x >= 0, "and the window fits the screen"); eq(labels(view), "Close")
    ui:close(m)
    m = show(InfoMessage:new{ text = "Two words.  And a gap in the text.\nNothing  to line up.", })
    eq(viewOf(m).spec.title, "Two words.  And a gap in the text", "an ordinary message is one also with double spaces"); ui:close(m)
end

-- Rotate an open window through the stock repaint, before asking the view for its new size.
load(1264, 1680)
local times = "Information about the sun in (Low Harbor):\n\nSolar midnight:   0:52\n"
    .. ("    Astronomic:   5:31\n"):rep(30) .. "Sunrise:          7:12\nSunset:          18:33"
for _, class in ipairs({ "infomessage", "confirmbox", "multiconfirmbox", "buttondialog" }) do
    local Dialog = require("ui/widget/" .. class)
    local dismissed = 0
    local function new()
        if class == "infomessage" then
            return Dialog:new{ text = times, face = widgets.Font:getFace("scfont"),
                width = math.floor(k.screen:getWidth() * 0.9),
                dismiss_callback = function() dismissed = dismissed + 1 end }
        elseif class == "buttondialog" then
            return Dialog:new{ title = "Book actions", buttons = { { { text = "Close", callback = noop } } } }
        end
        return Dialog:new{ text = "Reset these settings?\n\n" .. ("This setting applies to the whole book. "):rep(55) }
    end
    local function bounds(dialog, w, h)
        local center = dialog[1]
        local d = viewOf(dialog).dimen
        eq(center.dimen.w, w, class .. " centering width")
        eq(center.dimen.h, h, class .. " centering height")
        eq(d.x, math.floor((w - d.w) / 2), class .. " x on the first paint")
        eq(d.y, math.floor((h - d.h) / 2), class .. " y on the first paint")
        eq(center[1].dimen.h, d.h, class .. " movable height")
        check(d.x >= 0 and d.y >= 0, class .. " fits inside the screen")
        return d:copy()
    end
    for first = 0, 1 do
        k.screen:setRotationMode(first)
        dismissed = 0
        local dialog = show(new())
        bounds(dialog, k.screen:getWidth(), k.screen:getHeight())
        local before_face = dialog.face and dialog.face.orig_size
        k.screen:setRotationMode(1 - first)
        ui:onRotation()
        local w, h = k.screen:getWidth(), k.screen:getHeight()
        local turned = bounds(dialog, w, h)
        eq(dismissed, 0, class .. " stays open through the turn")
        tap(dialog, w - 2, h - 2)
        check(not open(dialog), class .. " dismisses in the newly exposed screen area")
        if open(dialog) then ui:close(dialog) end
        if class == "infomessage" then eq(dismissed, 1, "dismiss callback runs once") end
        local fresh = show(new())
        local opened = bounds(fresh, w, h)
        eq(turned.w, opened.w, class .. " width after turning matches a fresh window")
        eq(turned.h, opened.h, class .. " height after turning matches a fresh window")
        if class == "infomessage" then
            check(dialog.face.orig_size ~= before_face, "the long table needs a different type size after turning")
            eq(dialog.face.orig_size, fresh.face.orig_size, "the table uses the reopened window's type size")
        end
        ui:close(fresh)
    end
end

-- ── Messages with a picture ─────────────────────────────────────────────
for _, size in ipairs({ { 1264, 1680 }, { 1680, 1264 } }) do
    load(size[1], size[2], nil, function() T.module("ui/widget/imagewidget", widgets.IconWidget) end)
    InfoMessage = require("ui/widget/infomessage")
    local closed_by = 0
    m = InfoMessage:new{ text = ("A tide table for the whole harbor. "):rep(6), image = {}, image_width = 168, image_height = 168,
        dismiss_callback = function() closed_by = closed_by + 1 end }
    local frame = m.movable[1]
    local row, at_x, at_y = frame[1], nil, nil
    local paint = row.paintTo
    function row:paintTo(bb, x, y) at_x, at_y = x, y; return paint(self, bb, x, y) end
    show(m)
    check(at_x >= frame.dimen.x + 32 and at_y >= frame.dimen.y + 32, "space around the picture and the text")
    check(at_x + row:getSize().w <= frame.dimen.x + frame.dimen.w - 32)
    check(frame.dimen.w <= 1072 + 8 and frame.dimen.x >= 0, "as wide as the other windows: " .. frame.dimen.w)
    eq(row[3].bgcolor:getColorRGB32().b, F.tone("paper"):getColorRGB32().b, "the text stands on the window's color")
    tap(m, 3, 3); check(not open(m)); eq(closed_by, 1)
end
-- A text too tall for the picture's window: stock frees its widgets and builds them again, smaller. The
-- picture stays whole while it shows, and goes once with the window. Stock's own image widget.
load(1680, 1264, nil, function()
    T.module("ui/renderimage", { scaleBlitBuffer = function(_self, bb, w, h, free) -- as stock's
        eq(bb.freed, 0, "a freed picture is never drawn")
        if free then bb:free() end
        return bb.like(w, h)
    end })
    package.loaded["ui/widget/imagewidget"] = nil
    T.module("ui/widget/imagewidget", dofile(os.getenv("KOREADER_STOCK") .. "/frontend/ui/widget/imagewidget.lua"))
end)
InfoMessage = require("ui/widget/infomessage")
for _, width in ipairs({ 168, 240 }) do -- at its own size, and scaled
    local function like(w, h)
        return { freed = 0, getWidth = function() return w end, getHeight = function() return h end,
            free = function(self) self.freed = self.freed + 1 end }
    end
    local picture = like(168, 168); picture.like = like
    local paragraph = ("The harbor keeps its own tide table, and every boat has a copy of it. "):rep(5)
    local asked, before = {}, getmetatable(_G)
    setmetatable(_G, { __index = function(_g, name) asked[#asked + 1] = name end })
    m = InfoMessage:new{ text = table.concat({ paragraph, paragraph, paragraph, paragraph }, "\n\n"), image = picture,
        image_width = width, image_height = width }
    setmetatable(_G, before)
    eq(table.concat(asked, ","), "", "no name that doesn't exist is used")
    check(m.face.orig_size < 24, "the text got smaller: " .. m.face.orig_size)
    local shown = m.movable[1][1][1]
    eq(shown.image, picture); eq(picture.freed, 0, "built again, the picture is whole")
    function shown.paintTo() end -- the host draws no pictures
    show(m); eq(picture.freed, 0, "and stays so while it shows")
    if width == 168 then eq(shown._bb, picture) end
    ui:close(m); eq(picture.freed, 1, "it goes with the window")
    m:handleEvent(require("ui/event"):new("CloseWidget")); eq(picture.freed, 1, "once")
end
eq(require("ui/widget/imagewidget").image_disposable, true, "other pictures keep stock's rule")

-- ── A window that gets smaller while it is open ─────────────────────────
load()
do
    InfoMessage, ButtonDialog = require("ui/widget/infomessage"), require("ui/widget/buttondialog")
    local dirty, setDirty = {}, ui.setDirty
    function ui:setDirty(widget, how, region)
        if widget == "all" then dirty[#dirty + 1] = region or how end
        return setDirty(self, widget, how, region)
    end
    -- As Extract book information does: the same message, filled anew and painted by its caller.
    local function fill(text)
        m:free(); m.text = text; m:init(); m:paintTo(k.screen.bb, 0, 0)
        return viewOf(m).dimen
    end
    m = InfoMessage:new{ text = "dummy" }; ui:show(m)
    local big = fill("Indexing 1 / 4…\n\n" .. ("A long file name of a book "):rep(6) .. ".epub"):copy()
    local next_one = fill("Indexing 2 / 4…\n\nTide Tables.epub")
    eq(next_one.h, big.h, "the window keeps its height"); eq(next_one.y, big.y); eq(viewOf(m).items[1].h, big.h, "with its paper")
    check(viewOf(m):control("close"), "and its ×")
    k.ui.advance(1); eq(#dirty, 0, "so nothing around it has to be painted")
    ui:close(m); ui:show(m); m.text = "Indexing 3 / 4…\n\nTide.epub"; m:init(); ui:forceRePaint()
    check(viewOf(m).dimen.h < big.h, "opened again, it has its own size"); ui:close(m)
    m = InfoMessage:new{ text = "dummy" }; ui:show(m)
    big = fill("Reading page 10 of the long list of files…"):copy(); eq(fill("Reading page 9…").w, big.w, "a short notice keeps its width")
    ui:close(m); k.ui.advance(1); dirty = {}
    -- A smaller window its caller painted some other way: what it covered is painted again.
    m = InfoMessage:new{ text = "dummy" }; ui:show(m)
    big = fill(("A sentence without a title that goes on and on "):rep(8)):copy(); fill("Done with it all.")
    k.ui.advance(1)
    check(dirty[1] and dirty[1].h == big.h and dirty[1].y == big.y, "the place of the bigger window is painted again"); eq(#dirty, 1)
    ui:close(m)
    -- A list that loses rows, or its title, does it once.
    local function rows(count) local list = {}; for i = 1, count do list[i] = { entry("Row " .. i) } end return list end
    d = show(ButtonDialog:new{ title = "Rows\nwith two lines", buttons = rows(3) }); dirty = {}
    d:setTitle("Rows"); ui:forceRePaint(); k.ui.advance(1); eq(#dirty, 1, "a new title paints everything once"); ui:close(d)
    ui.setDirty = setDirty
end

-- ── A second hold beside the clipboard ──────────────────────────────────
load(1680, 1264)
do
    local TextViewer, holds = require("ui/widget/textviewer"), 0
    local field = require("ui/widget/container/inputcontainer"):new{ is_always_active = true, paintTo = noop, dimen = Geom:new{ x = 0, y = 0, w = 1680, h = 500 } }
    function field:handleEvent(event) if event.handler == "onGesture" then holds = holds + 1 end end
    show(field)
    local function hold(x, y) ui:sendEvent(require("ui/event"):new("Gesture", { ges = "hold", pos = Geom:new{ x = x, y = y, w = 0, h = 0 } })) end
    hold(100, 100); eq(holds, 1, "the field takes a hold")
    d = show(TextViewer:new{ title = "Clipboard", show_menu = false, text = ("Low tide at six. "):rep(9), modal = true,
        buttons_table = { { { text = "Copy all", callback = noop }, { text = "Paste", callback = noop } } } })
    hold(100, 100); eq(holds, 1, "with the clipboard open, a hold beside it doesn't reach the field"); check(open(d))
    tap(d, at(d, rowOf(viewOf(d), "Show whole text")))
    local whole = ui._window_stack[#ui._window_stack].widget
    check(whole ~= d and whole.stop_events_propagation, "nor beside its whole text"); ui:close(whole); ui:close(d)
    -- The list of keyboard layouts, too.
    G_reader_settings:saveSetting("keyboard_layouts", { "es" })
    d = show(require("ui/widget/keyboardlayoutdialog"):new{ keyboard_state = {}, parent = { keyboard = { dimen = Geom:new{ w = 1680, h = 640 },
        lang_to_keyboard_layout = { en = "", es = "" }, getKeyboardLayout = function() return "en" end } } })
    hold(5, 5); eq(holds, 1, "nor beside the layouts"); ui:close(d)
end

-- ── Arrow keys ──────────────────────────────────────────────────────────
load(nil, nil, nil, function() k.device.hasDPad, k.device.hasFewKeys = function() return true end, function() return false end end)
do
    ButtonDialog, ConfirmBox = require("ui/widget/buttondialog"), require("ui/widget/confirmbox")
    MultiConfirmBox = require("ui/widget/multiconfirmbox")
    local Key = require("device/key")
    local function press(name) ui:sendEvent(require("ui/event"):new("KeyPress", Key:new(name, {}))); ui:forceRePaint() end
    -- The control with a line around it, read from the screen.
    local function chosen(dialog)
        local found, ink = {}, F.tone("ink")
        for _, part in ipairs(viewOf(dialog).painted) do
            local place = (rawget(part.button, "_fern_real") or part.button).dimen
            local out = part.outside and 8 or -6
            local x, y = place.x + math.floor(place.w / 2), place.y - out + 1
            if k.screen.bb:getPixel(x, y):getColorRGB32().r == ink:getColorRGB32().r then found[#found + 1] = part.button.text end
        end
        return table.concat(found, ",")
    end
    local did = {}
    local function act(text) return { text = text, callback = function() did[#did + 1] = text end } end
    d = show(ButtonDialog:new{ title = "Tide Tables.pdf", buttons = { { act("Open"), act("Rename") }, { act("Copy") }, { act("Cancel"), act("Apply") } } })
    eq(chosen(d), "", "nothing is chosen before a key is pressed")
    for _, step in ipairs({ { "Down", "Rename" }, { "Down", "Copy" }, { "Down", "Cancel" }, { "Right", "Apply" }, { "Up", "Copy" } }) do
        press(step[1]); eq(chosen(d), step[2], step[1])
    end
    press("Press"); eq(table.concat(did, ","), "Copy", "Press runs the chosen row once"); ui:close(d)
    -- A list on pages: the page follows.
    local many = {}
    for i = 1, 30 do many[i] = { act("Row " .. i) }; many[i][1].checked_func = function() return i == 20 end end
    d = show(ButtonDialog:new{ title = "Rows", buttons = many })
    check(rowOf(viewOf(d), "Row 20"), "it opens at the current row")
    press("Down"); eq(chosen(d), "Row 18", "the keys start on the page that shows")
    for _ = 1, 7 do press("Down") end
    eq(chosen(d), "Row 25", "and turn to the next one"); check(not rowOf(viewOf(d), "Row 24"))
    press("RPgBack"); check(rowOf(viewOf(d), "Row 17"), "a page button turns the page"); eq(chosen(d), "Row 17", "and the choice goes with it")
    ui:close(d)
    -- A question, side by side and one below the other.
    local yes_, no_ = 0, 0
    c = show(ConfirmBox:new{ text = "Delete the preset?", ok_text = "Delete", ok_callback = function() yes_ = yes_ + 1 end,
        cancel_callback = function() no_ = no_ + 1 end })
    press("Right"); eq(chosen(c), "Delete", "a question's answers too"); press("Left"); eq(chosen(c), "Cancel")
    press("Press"); eq(no_, 1); eq(yes_, 0); check(not open(c))
    c = show(MultiConfirmBox:new{ text = "Wie weiter?", cancel_text = "Verbindungsabbruch", choice1_text = "Netzwerkeinstellungen öffnen",
        choice2_text = "Wiederverbinden", choice2_callback = function() yes_ = yes_ + 1 end })
    press("Up"); eq(chosen(c), "Netzwerkeinstellungen öffnen", "in the order they stand"); press("Up"); eq(chosen(c), "Wiederverbinden")
    press("Press"); eq(yes_, 1); check(not open(c))
    -- The default questions and the preset sheet show other names on the same buttons.
    c = show(MultiConfirmBox:new{ text = "Default font?", choice1_text = "Low (★)", choice2_text = "High", choice2_callback = function() yes_ = yes_ + 1 end })
    eq(chosen(c), "Low", "the value in force is marked from the start")
    for _, step in ipairs({ { "Down", "High" }, { "Down", "Low" }, { "Up", "High" }, { "Right", "High" }, { "Left", "High" } }) do
        press(step[1]); eq(chosen(c), step[2], "only the drawn rows: " .. step[1])
    end
    press("Press"); eq(yes_, 2); check(not open(c))
    c = show(MultiConfirmBox:new{ text = "Default page turning?", choice1_text = "LTR", choice2_text = "RTL (★)",
        cancel_callback = function() no_ = no_ + 1 end, choice1_callback = function() did[#did + 1] = "LTR" end,
        choice2_callback = function() did[#did + 1] = "RTL" end })
    did = {}
    eq(chosen(c), "Right to left"); press("Press"); eq(table.concat(did, ","), "RTL", "Enter at once keeps the value"); eq(no_, 1)
    check(not open(c))
    local function preset()
        did = {}
        return show(ConfirmBox:new{ text = "What would you like to do with preset 'Harbor'?", ok_text = "Update",
            ok_callback = function() did[#did + 1] = "Update" end, cancel_callback = function() did[#did + 1] = "Cancel" end,
            other_buttons_first = true, other_buttons = { { act("Delete"), act("Rename") } } })
    end
    local function saved()
        did = {}
        return show(ButtonDialog:new{ title = "Screenshot saved to:\n\n/mnt/shots/Shot_1.png\n",
            buttons = { { act("Delete"), act("Set as book cover") }, { act("View"), act("Set as wallpaper") } } })
    end
    for _, sheet in ipairs({ { preset, { "Update with current settings", "Rename", "Delete" }, "Update" },
            { saved, { "View", "Set as wallpaper", "Set as book cover", "Delete" }, "View" } }) do
        local make, rows, first = sheet[1], sheet[2], sheet[3]
        c = make(); eq(chosen(c), rows[1], "marked from the start")
        press("Press"); eq(table.concat(did, ","), first, "Enter at once runs the first row, never Delete")
        if open(c) then ui:close(c) end
        c = make()
        for i = 2, #rows + 1 do
            press("Down"); eq(chosen(c), rows[i] or rows[1], "down, as drawn")
        end
        for i = #rows, 1, -1 do press("Up"); eq(chosen(c), rows[i], "and up") end
        press("Down"); viewOf(c):layout(); ui:forceRePaint(); eq(chosen(c), rows[2], "drawn anew, the choice stays")
        ui:close(c)
    end
    -- Without arrow keys nothing is marked.
    k.device.hasDPad = function() return false end
    for _, make in ipairs({ preset, saved }) do c = make(); eq(chosen(c), "", "no line on a touch screen"); ui:close(c) end
end

-- ── The text viewer's title ends before its icons ───────────────────────
load()
do
    T.module("kobo_popup", T.patch("KoboPopup"))
    T.patch("2-fern-consistency-chrome") -- it styles every other title bar
    local TitleBar = require("ui/widget/titlebar")
    local title = ("The tide table of the whole harbor and its islands "):rep(4)
    for _, width in ipairs({ 1160, 1576 }) do
        for _, more in ipairs({ {}, { title_multilines = true }, { title_shrink_font_to_fit = true } }) do
            for _, menu in ipairs({ true, false }) do
                for _, own in ipairs({ true, false }) do -- a caller's own buttons have no Find
                    local viewer = { width = width, buttons_table = own and { { { text = "Copy" } } } or nil, _fern_find = not own and { callback = noop } or nil,
                        button_table = { button_by_id = {} }, scroll_widget = {} }
                    local bar = { width = width, align = "left", with_bottom_line = true, title = title, left_icon = menu and "appbar.menu" or nil,
                        close_callback = noop, show_parent = viewer }
                    for name, value in pairs(more) do bar[name] = value end
                    bar = TitleBar:extend(bar)
                    F.title(bar, true)
                    viewer.titlebar = bar:new{}
                    F.viewer(viewer)
                    bar = viewer.titlebar
                    local icons = bar.right_button.overlap_offset[1]
                    if viewer._fern_search then icons = math.min(icons, viewer._fern_search.overlap_offset[1]) end
                    if menu then icons = math.min(icons, bar.left_button.overlap_offset[1]) end
                    local group = bar.inner_title_group
                    local ends = group[1].width + group[2]:getSize().w
                    check(ends <= icons, ("the title ends at %d, before the icons at %d"):format(ends, icons))
                    if not more.title_shrink_font_to_fit then check(ends > icons - 160, "and uses the room there is") end
                    local wanted = 1 + (menu and 1 or 0) + (own and 0 or 1)
                    eq(width - icons, 12 + 96 * wanted, "every icon is there")
                end
            end
        end
    end
end

-- The popup is a separate keyboard. Use stock's keys, hit boxes and release guards.
for _, wide in ipairs{ false, true } do
    local w, h = wide and 1680 or 1264, wide and 1264 or 1680
    load(w, h)
    k.device.performHapticFeedback = noop
    G_reader_settings:saveSetting("flash_keyboard", false)
    local load_file = dofile
    dofile = function(path) return load_file(path:match("^frontend/") and T.stock() .. "/" .. path or path) end
    local typed = ""
    local board = show(require("ui/widget/virtualkeyboard"):new{
        inputbox = { parent = {}, addChars = function(_, ch) typed = typed .. ch end },
    })
    dofile = load_file
    local function letter(keys, ch)
        for _, row in ipairs(keys.layout) do
            for _, key in ipairs(row) do if key.key == ch then return key end end
        end
        error("missing key " .. ch)
    end
    local e = letter(board, "e")
    local before = #k.ui.refreshes
    e:onTapSelect()
    e:onSwipeKey(nil, { direction = "northeast" })
    eq(typed, "eé")
    eq(#k.ui.refreshes, before, "typing requests no extra draw")
    local function hold()
        e:onHoldSelect()
        ui:forceRePaint()
        local stack = k.ui.windows()
        local popup = stack[#stack]
        check(popup.parent_key == e)
        return popup
    end
    local popup = hold()
    local frame = popup[1][1]
    eq(frame.background:getColor8().a, board[1][1].background:getColor8().a, "popup paper matches the keyboard")
    eq(frame.bordersize, board[1][1].bordersize)
    local center, accent = letter(popup, "e"), letter(popup, "é")
    eq(center[1].background:getColor8().a, M.gray("pair", require("ffi/blitbuffer").COLOR_WHITE):getColor8().a, "held key")
    eq(accent[1].background:getColor8().a, e[1].background:getColor8().a)
    eq(accent[1].bordersize, 0)
    center:onHoldReleaseKey()
    check(open(popup) and typed == "eé", "lifting over the original key waits for a choice")
    accent:onPanReleaseKey()
    check(not open(popup) and typed == "eéé", "sliding to an accent inserts it once")
    for _, x in ipairs{ 0, w - e.width } do
        for _, y in ipairs{ 0, h - e.height } do
            e.dimen.x, e.dimen.y = x, y
            popup = hold()
            local r = popup.dimen
            check(r.x >= 0 and r.y >= 0 and r.x + r.w <= w and r.y + r.h <= h, "popup stays inside the screen")
            letter(popup, "é"):onHoldReleaseKey()
            check(open(popup) and typed == "eéé", "a shifted popup ignores the first release")
            ui:close(popup)
        end
    end
    -- Bold labels tint every key. Keep the held one distinct in that mode too.
    G_reader_settings:saveSetting("keyboard_key_bold", true)
    board:addKeys()
    board:paintTo(k.screen.bb, 0, 0)
    e = letter(board, "e")
    popup = hold()
    check(letter(popup, "e")[1].background:getColor8().a ~= letter(popup, "é")[1].background:getColor8().a,
        "the held key stays distinct with bold labels")
    ui:close(popup)
    ui:close(board)
end

T.finish()
