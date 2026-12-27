-- run-host:
-- covers: patches/2-fern-consistency-press.lua
-- tier: everyday
-- Stock's buttons, icon buttons, checkboxes, list rows, detail rows, main menu rows and keys draw no mark on a
-- tap or a hold, whatever is saved for stock's two switches. The switches leave E-ink settings and the saved values
-- stay in the file. A message shown just before slow work is drawn before that work starts, as with stock's mark.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader{ ui = "stock" }
local check, eq, ui, bb = T.check, T.eq, k.ui.manager, k.screen.bb
local settings = k.settings
k.device.performHapticFeedback = function() end
local widgets = T.use("widgets")
T.use("registry")
T.module("ui/widget/textviewer", {}) -- the page a long value opens in; it needs the PDF library
local BB, Geom = require("ffi/blitbuffer"), require("ui/geometry")
local Button, CheckButton, IconButton = require("ui/widget/button"), require("ui/widget/checkbutton"), require("ui/widget/iconbutton")
local KeyValuePage, Menu = require("ui/widget/keyvaluepage"), require("ui/widget/menu")
local TouchMenu, VirtualKeyboard = require("ui/widget/touchmenu"), require("ui/widget/virtualkeyboard")
local MenuSorter, InfoMessage = require("ui/menusorter"), require("ui/widget/infomessage")
local userpatch = require("userpatch")

-- E-ink settings as stock builds it, through its sorter.
local function eink()
    local stock = T.stock()
    local function flash(name) return dofile(stock .. "/frontend/ui/elements/" .. name .. ".lua") end
    local items = { ["KOMenu:menu_buttons"] = {}, setting = { icon = "appbar.settings" }, screen_eink_opt = { text = "E-ink settings", sub_item_table = {
        { text = "Use smaller panning rate" }, flash("flash_ui"), flash("flash_keyboard"),
        { text = "Avoid mandatory black flashes in UI" } } } }
    local sorted = MenuSorter:mergeAndSort("filemanager", items, {
        ["KOMenu:menu_buttons"] = { "setting" }, setting = { "screen_eink_opt" }, ["KOMenu:disabled"] = {} })
    local names = {}
    for _, row in ipairs(sorted[1][1].sub_item_table) do names[#names + 1] = row.text end
    return table.concat(names, "|")
end
eq(eink(), "Use smaller panning rate|Flash buttons and menu items|Flash keyboard|Avoid mandatory black flashes in UI",
    "stock's rows, before the patch")
local updateItems, addKeys = Menu.updateItems, VirtualKeyboard.addKeys
-- Another patch may wrap the function that makes the rows, as Fern's title bars and dialogs do.
local populate = KeyValuePage._populateItems
function KeyValuePage:_populateItems(...) return populate(self, ...) end
T.patch("2-fern-consistency-press")
eq(eink(), "Use smaller panning rate|Avoid mandatory black flashes in UI", "the two switches are gone from E-ink settings")

-- ── The two settings ────────────────────────────────────────────────────
for _, saved in ipairs({ "nothing", true, false }) do
    for _, key in ipairs({ "flash_ui", "flash_keyboard" }) do
        settings[key] = saved ~= "nothing" and saved or nil
        if saved == false then settings[key] = false end
        check(G_reader_settings:isFalse(key) and not G_reader_settings:nilOrTrue(key), key .. " reads as off with " .. tostring(saved))
    end
    settings.another = settings.flash_ui
    eq(G_reader_settings:isFalse("another"), saved == false, "another setting reads as saved")
    eq(G_reader_settings:nilOrTrue("another"), saved ~= false, "also when it is on by default")
end
settings.another = nil

-- ── The widgets ─────────────────────────────────────────────────────────
-- What the action itself does: a message, and slow work queued for the next tick.
local ran, message, drawn, at_work
local function work() at_work = drawn; ui:close(message) end
local function action()
    ran, drawn = ran + 1, false
    message = InfoMessage:new{ text = "Fetching bookmarks…" }
    function message:paintTo() drawn = true end
    ui:show(message)
    ui:nextTick(work)
end
local plain -- the action of the first round, which shows nothing
local function act() if plain then ran = ran + 1 else action() end end

local menu = Menu:new{ item_table = { { text = "Row" } }, title = "List", no_title = true }
menu.onMenuSelect, menu.onMenuHold = act, act
local row = menu.item_group[1]
local icon = IconButton:new{ icon = "check", callback = act, padding = 20 }
local page = KeyValuePage:new{ title = "Details", kv_pairs = { { "Size", "12 MB", callback = act } } }
local detail
for _, item in ipairs(page.main_content) do if item.onTap then detail = item end end
local TouchMenuItem = userpatch.getUpValue(TouchMenu.updateItems, "TouchMenuItem")
local main_menu = { onMenuSelect = act, onMenuHold = act, width = 600 }
local main_row = TouchMenuItem:new{ item = { text = "Row", callback = act }, menu = main_menu,
    dimen = Geom:new{ w = 600, h = 80 }, show_parent = main_menu }
local VirtualKey = userpatch.getUpValue(addKeys, "VirtualKey")
local keyboard = { shiftmode_keys = { ["\u{21E7}"] = true }, symbolmode_keys = { ["⌥"] = true }, umlautmode_keys = {}, utf8mode_keys = {},
    key_padding = 4, shiftmode = true, symbolmode = true }
local function key(label)
    local it = VirtualKey:new{ key = label, label = label, keyboard = keyboard, width = 90, height = 90, key_chars = {} }
    it.callback, it.hold_callback, it.swipe_callback = act, act, act
    it.skiptap, it.hold_cb_is_popup = nil, nil
    return it
end
local letter = key("a")
local at = { pos = Geom:new{ x = 300, y = 40, w = 0, h = 0 } }
local cases = {
    { "a text button", Button:new{ text = "OK", width = 200, callback = act }, "onTapSelectButton" },
    { "an icon button", icon, "onTapIconButton" },
    { "a checkbox", CheckButton:new{ text = "Choice", callback = act, parent = { getAddedWidgetAvailableWidth = function() return 400 end },
        width = 400 }, "onTapCheckButton", checks = true },
    { "a list row", row, "onTapSelect" },
    { "a list row, held", row, "onHoldSelect" },
    { "a detail row", detail, "onTap" },
    { "a main menu row", main_row, "onTapSelect" },
    { "a main menu row, held", main_row, "onHoldSelect" },
    { "a key", letter, "onTapSelect" },
    { "a key, held", letter, "onHoldSelect" },
    { "a key, swiped", letter, "onSwipeKey" },
}
local marks
for _, name in ipairs({ "widgetInvert", "widgetRepaint" }) do
    local mark = ui[name]
    ui[name] = function(...) marks = marks + 1; return mark(...) end
end
for _, saved in ipairs({ "nothing", "on", "off" }) do
    local value
    if saved ~= "nothing" then value = saved == "on" end
    settings.flash_ui, settings.flash_keyboard = value, value
    for _, case in ipairs(cases) do
        local name, widget, method = case[1] .. ", saved: " .. saved, case[2], case[3]
        if check(widget and widget[method], name .. ": the widget is found") then
            bb:fill(BB.COLOR_WHITE)
            widget:paintTo(bb, 10, 10)
            local before = bb:copy()
            for _, quiet in ipairs({ true, false }) do
                k.ui.reset()
                plain, ran, marks, at_work = quiet, 0, 0, nil
                widget[method](widget, nil, at)
                eq(ran, 1, name .. ": the action runs once, at once")
                if quiet then
                    -- A checkbox repaints the check it changed.
                    if not case.checks then
                        eq(marks .. " marks, " .. #k.ui.refreshes .. " refreshes", "0 marks, 0 refreshes", name)
                        local same = true
                        for y = 10, 90, 4 do for x = 10, 610, 5 do
                            same = same and bb:getPixel(x, y) == before:getPixel(x, y)
                        end end
                        check(same, name .. ": the screen is as before")
                    end
                else
                    k.ui.tick()
                    eq(at_work, true, name .. ": the message is drawn before its work starts")
                end
            end
            before:free()
        end
    end
    eq(settings.flash_ui, value, "the saved value stays: " .. saved)
    eq(settings.flash_keyboard, value, "the keyboard's too: " .. saved)
end

-- ── What shows a state stays ────────────────────────────────────────────
for _, label in ipairs({ "\u{21E7}", "⌥" }) do
    eq(key(label)[1].background, BB.COLOR_LIGHT_GRAY, label .. " stays gray while it is on")
end
eq(letter[1].background, BB.COLOR_WHITE, "a letter is white")
letter:onFocus()
check(letter[1].inner_bordersize > 0, "the key in focus keeps its border")

-- A button of Fern's own never had stock's mark: nothing is repainted early for it either.
local own = IconButton:new{ icon = "check", callback = action, allow_flash = false }
own:paintTo(bb, 10, 10)
k.ui.reset()
ran = 0
own:onTapIconButton()
eq(drawn, false, "a button without a mark leaves the painting to the main loop")

-- ── Stock's own message, through its own dialog ─────────────────────────
do
    local none = widgets.class{}
    for _, name in ipairs({ "ui/widget/booklist", "docsettings", "ui/widget/pathchooser", "apps/reader/modules/readerbookmark",
        "apps/reader/modules/readerhighlight", "apps/filemanager/filemanagerutil", "document/documentregistry" }) do
        T.module(name, none:extend{ display_prefix = {}, display_type = {}, display_order = {} })
    end
    T.module("readhistory", { hist = {} })
    settings.flash_ui = true
    local Browser = require("ui/widget/bookmarkbrowser")
    local fetched
    Browser.show = function() fetched = drawn end
    k.ui.reset()
    Browser:showSourceDialog({}, true)
    local dialog = k.ui.windows()[1]
    local history
    for _, line in ipairs(dialog.buttontable.buttons_layout) do
        for _, button in ipairs(line) do if button.text == "History" then history = button end end
    end
    dialog:paintTo(bb, 0, 0)
    local paint = InfoMessage.paintTo
    drawn = false
    function InfoMessage:paintTo() drawn = self.text end
    history:onTapSelectButton()
    k.ui.tick()
    eq(fetched, "Fetching bookmarks…", "Browse annotations draws its message before it reads the books")
    InfoMessage.paintTo = paint
end
T.finish()
