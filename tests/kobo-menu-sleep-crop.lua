-- run-host: {repo} {stock}
-- Exercise the panel with KOReader's Sleep screen rows and a stand-in for the user patch.
local root, stock = assert(arg[1]), assert(arg[2])
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local Kobo = env.load("KoboMenuPanel.lua")
local Screens = env.load("kobo-menu-screens.lua")(Kobo)
local names = { "Match Home", "Always crop", "Never crop" }
local override = "Always crop this book"
local mode = "home"
local crop = {
    mode = function() return mode end,
    setMode = function(value) mode = value end,
    forced = function(book) return book.force == true end,
    setForced = function(book, value) book.force = value end,
}

local function row(panel, name)
    for _, widget in ipairs(panel.widgets) do
        if widget.item and env.text(widget.item) == name then return widget end
    end
    error("Missing row: " .. name)
end

local function selectRow(panel, name)
    panel:onMenuSelect(row(panel, name).item)
    env.UI:runTicks()
    assert(not panel.closed)
end

local function openSleep(kind, module)
    env.UI:reset()
    package.loaded.fern_sleep_crop = module
    local host = kind and "reader" or "home"
    local ui = kind and env.document(kind) or {}
    if kind then ui.doc_settings = { isTrue = function() return false end } end
    package.loaded["ui/screensaver"] = {}
    package.loaded["apps/reader/readerui"] = { instance = kind and ui or nil }
    package.loaded["apps/filemanager/filemanager"] = { instance = ui }
    local native = dofile(stock .. "/frontend/ui/elements/screensaver_menu.lua")
    local original = { unpack(native) }
    local tree, by_id = env.tree(kind and "reader" or "filemanager", {})
    local sleep = by_id.screensaver
    sleep.text, sleep.callback, sleep.sub_item_table = "Sleep screen", nil, native
    local panel
    local function current() return panel end
    local tabs = Kobo.build(host, ui, tree, {
        tabs = kind and Screens.reader(ui, current) or Screens.home(ui), panel_ref = current,
    })
    panel = Kobo.Panel:new{ host = host, ui = ui, top = 129, tab_item_table = tabs,
        last_index = kind and 4 or 2, not_shown = true }
    panel.not_shown = nil
    env.UI:show(panel)
    env.UI:runTicks()
    selectRow(panel, "Sleep & power")
    selectRow(panel, "Sleep screen")
    assert(sleep.sub_item_table == native and #native == #original)
    local extra = module and (kind and 5 or 4) or 0
    assert(#panel.item_table == #original + extra)
    for i, child in ipairs(original) do
        assert(native[i] == child and panel.item_table[i + (i > 1 and extra or 0)] == child)
    end
    assert(panel.item_table[1].text == "Wallpaper")
    if module then
        assert(panel.item_table[2].kobo_widget)
    else
        assert(panel.item_table == native)
    end
    return panel
end

local function checkChoices(panel, selected)
    assert(panel:pageTitle() == "Sleep screen")
    for i, name in ipairs(names) do
        local widget = row(panel, name)
        assert(panel.item_table[i + 2] == widget.item and widget.item.radio)
        assert(widget.item.checked_func() == (selected == name))
    end
end

openSleep(nil, nil):closeMenu()
openSleep("cre", nil):closeMenu()
local home = openSleep(nil, crop)
checkChoices(home, "Match Home")
selectRow(home, "Always crop")
assert(mode == "always")
checkChoices(home, "Always crop")
selectRow(home, "Match Home")
assert(mode == "home")
home:closeMenu()

for _, kind in ipairs{ "cre", "kopt" } do
    local panel = openSleep(kind, crop)
    checkChoices(panel, "Match Home")
    local box = row(panel, override)
    assert(panel.item_table[6] == box.item and box.item.kobo_icon == "book" and not box.item.radio)
    assert(not box.item.checked_func())
    selectRow(panel, override)
    assert(panel.ui.doc_settings.force and row(panel, override).item.checked_func())
    checkChoices(panel, "Match Home")
    selectRow(panel, "Never crop")
    assert(mode == "never" and row(panel, override).item.checked_func())
    checkChoices(panel, "Never crop")
    selectRow(panel, override)
    assert(panel.ui.doc_settings.force == false and mode == "never")
    selectRow(panel, "Match Home")
    panel:closeMenu()
end
assert(next(env.settings) == nil, "Changing crop choices wrote to stock settings")
print("Sleep screen cover choices passed")
