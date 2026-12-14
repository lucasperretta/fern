-- run-host: {repo} {stock} {fork}
--[[
Kobo menu panel: the Audio tab's Surrounding text, Page buttons control
audio, Button press and Button hold rows (patches/kobo-menu-screens.lua),
against the audiobook plugin's own focusdim.lua and pagebuttons.lua.

Usage: luajit tests/kobo-menu-audio-rows.lua <repo root> <stock koreader root> [<audiobook plugin>]
(the plugin defaults to $AUDIOBOOK_FORK, else <repo root>/forks/audiobook.koplugin)

Checks, with a stand-in for the audiobook plugin:
  - the rows' order and icons: Speed, Surrounding text, Dim text, Sleep timer, Chapters,
    Page buttons control audio, Button press, Button hold
  - Surrounding text shows visibility (100 − the stored dim): unset reads 40 %;
    a stored dim keeps its meaning (55 → 45 %); − / + step to the next 10 %,
    store the dim, repaint only the row and repaint the narrated sentence at
    once; 100 % is labelled normal text and is the limit
  - Page buttons control audio is on by default and toggles the plugin's
    page_buttons_audio setting
  - Button press and Button hold show their choice (Sentence and Volume by
    default) and open a page listing every choice of the plugin's select,
    with its caption where it has one; a choice saves its select, shows its check
    and the row's new value after Back; while Page buttons control audio is
    off both rows are disabled, ignore taps and keep their choice
  - an older plugin without pagebuttons.lua shows the switch alone
  - without the plugin none of these rows is shown
]]
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root")
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local UI, Event, Geom = env.UI, env.Event, env.Geom
package.loaded.audiobook_gettext = function(s) return s end

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end

local Kobo = env.load("KoboMenuPanel.lua")
Kobo.plan = env.load("kobo-menu-plan.lua")
local Screens = env.load("kobo-menu-screens.lua")(Kobo)
local TOP, AUDIO = 129, 3
-- run-host.sh passes the plugin it resolved from AUDIOBOOK_FORK (checkouts without forks/).
local fork = arg[3] or os.getenv("AUDIOBOOK_FORK") or (root .. "/forks/audiobook.koplugin")

local function newPlugin(store)
    local plugin = { _init_ok = true, path = fork, store = store, repaints = 0 }
    function plugin:getSetting(key, default)
        if store[key] ~= nil then return store[key] end
        return default
    end
    function plugin:setSetting(key, value) store[key] = value end
    function plugin:_hasMediaOverlays() return false end
    function plugin:getSleepTimerRemaining() return 0 end
    plugin.media_sync = { state = "stopped", setSpeed = function() end, getSpeed = function() return 1 end }
    -- The narrated sentence on screen: a change repaints it.
    local cue = { fragment_id = "s-1" }
    plugin.highlight_manager = { _aligned_sentence = cue }
    function plugin.highlight_manager.highlightSentence(_, sentence, parsed)
        check(sentence == cue and parsed.sentences[1] == cue, "the narrated sentence repaints")
        plugin.repaints = plugin.repaints + 1
        plugin.seen_dim = store.aligned_focus_dim
    end
    return plugin
end

local bb = setmetatable({}, { __index = function() return function() end end })
local function openAudio(plugin)
    UI:reset()
    local ui = env.document("cre")
    ui.audiobook = plugin
    local holder = {}
    local function get_panel() return holder.panel end
    local tabs, exit_item = Kobo.build("reader", ui, env.tree("reader", {}),
        { tabs = Screens.reader(ui, get_panel), panel_ref = get_panel })
    local panel = Kobo.Panel:new{ host = "reader", ui = ui, top = TOP, tab_item_table = tabs, exit_item = exit_item,
        last_index = AUDIO, not_shown = true }
    panel.not_shown = nil
    holder.panel = panel
    UI:show(panel)
    UI:runTicks()
    panel:paintTo(bb, 0, 0)
    return panel
end

local function rowNamed(panel, text)
    for _, widget in ipairs(panel.widgets) do
        if widget.item and env.text(widget.item) == text then return widget end
    end
end
local function rowTexts(panel)
    local out = {}
    for _, widget in ipairs(panel.widgets) do
        if widget.item and env.text(widget.item) then out[#out + 1] = env.text(widget.item) end
    end
    return out
end
local function captionOf(row)
    -- SpeedRow places its caption last, under the label.
    local part = row.parts[#row.parts]
    return part and part.widget and part.widget.text
end
local function ges(kind, x, y)
    return { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = 0 }
end
local function press(panel, x, y)
    UI.dirty = {}
    panel:handleEvent(Event:new("Gesture", ges("touch", x, y)))
    local tinted = #UI.dirty
    panel:handleEvent(Event:new("Gesture", ges("tap", x, y)))
    UI:runTicks()
    local after = {}
    for i = tinted + 1, #UI.dirty do after[#after + 1] = UI.dirty[i] end
    if not panel.closed then panel:paintTo(bb, 0, 0) end
    return after
end
local function center(widget, zone)
    return widget.dimen.x + zone.x + math.floor(zone.w / 2), widget.dimen.y + zone.y + math.floor(zone.h / 2)
end
local function onlyRow(what, dirty, row)
    check(#dirty == 1, what .. ": one refresh, got " .. #dirty)
    local r = dirty[1] and dirty[1].region
    check(r and r.y == row.dimen.y and r.h == row.height, what .. ": only its row repaints")
end

-- ── Order and icons ──────────────────────────────────────────────────────
do
    local plugin = newPlugin{}
    local panel = openAudio(plugin)
    local texts = table.concat(rowTexts(panel), " | ")
    check(texts:find("Speed | Surrounding text | Dim text | Sleep timer | Chapters | Page buttons control audio | Button press | Button hold | Headphone buttons", 1, true) == 1,
        "Audio tab order, got " .. texts)
    local surround, buttons = rowNamed(panel, "Surrounding text"), rowNamed(panel, "Page buttons control audio")
    check(surround and surround.item.kobo_icon == "contrast", "Surrounding text has the contrast icon")
    check(rowNamed(panel, "Dim text").item.kobo_icon == "contrast", "Dim text shares the contrast icon")
    check(buttons and buttons.item.kobo_icon == "volume", "Page buttons has the volume icon")
    -- The page buttons' own glyph, one concept for both rows (IC2).
    check(rowNamed(panel, "Button press").item.kobo_icon == "page-button", "Button press has the page-button icon")
    check(rowNamed(panel, "Button hold").item.kobo_icon == "page-button", "Button hold has the page-button icon")
    panel:closeMenu()
end

-- ── Surrounding text ─────────────────────────────────────────────────────
do
    local plugin = newPlugin{}
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Surrounding text")
    check(row and row.enabled, "the row is enabled while narration is stopped")
    check(row.shown_value == "40%", "unset reads 40 % (dim 60), got " .. tostring(row.shown_value))
    check(captionOf(row) == "Visibility around the narrated sentence", "caption, got " .. tostring(captionOf(row)))
    check(plugin.store.aligned_focus_dim == nil, "opening the panel writes nothing")

    local dirty = press(panel, center(row, row.plus_box))
    row = rowNamed(panel, "Surrounding text")
    check(plugin.store.aligned_focus_dim == 50 and row.shown_value == "50%", "+ : 50 % visible, dim 50 stored")
    check(plugin.repaints == 1 and plugin.seen_dim == 50, "+ : the sentence repaints with the new dim at once")
    onlyRow("+", dirty, row)

    dirty = press(panel, center(row, row.minus_box))
    row = rowNamed(panel, "Surrounding text")
    check(plugin.store.aligned_focus_dim == 60 and row.shown_value == "40%", "− : back to 40 %")
    onlyRow("−", dirty, row)

    for _ = 1, 6 do row = rowNamed(panel, "Surrounding text"); press(panel, center(row, row.plus_box)) end
    row = rowNamed(panel, "Surrounding text")
    check(plugin.store.aligned_focus_dim == 0 and row.shown_value == "100%", "up to 100 %: dim 0 (the old off)")
    check(captionOf(row) == "100% (normal text)", "100 % is labelled normal text, got " .. tostring(captionOf(row)))
    local repaints = plugin.repaints
    press(panel, center(row, row.plus_box))
    check(plugin.store.aligned_focus_dim == 0 and plugin.repaints == repaints, "+ at 100 %: nothing changes")
    panel:closeMenu()
end

-- A dim saved by the old menu keeps its meaning; steps land on the 10 % grid.
do
    local plugin = newPlugin{ aligned_focus_dim = 55 }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Surrounding text")
    check(row.shown_value == "45%", "stored dim 55 shows 45 %, got " .. tostring(row.shown_value))
    press(panel, center(row, row.minus_box))
    check(plugin.store.aligned_focus_dim == 60, "− from 45 % : 40 %")
    plugin.store.aligned_focus_dim = 55
    panel:closeMenu()
    panel = openAudio(plugin)
    row = rowNamed(panel, "Surrounding text")
    press(panel, center(row, row.plus_box))
    check(plugin.store.aligned_focus_dim == 50, "+ from 45 % : 50 %")
    -- The old "off" (dim 0) reads as normal text.
    plugin.store.aligned_focus_dim = 0
    panel:closeMenu()
    panel = openAudio(plugin)
    row = rowNamed(panel, "Surrounding text")
    check(row.shown_value == "100%" and captionOf(row) == "100% (normal text)", "dim 0 reads 100 % normal text")
    panel:closeMenu()
end

-- ── Page buttons control audio ──────────────────────────────────────────
do
    local plugin = newPlugin{}
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Page buttons control audio")
    check(row and row.enabled and row.item.checked_func() == true, "on by default")
    check(captionOf(row) == "While the player is in front", "caption, got " .. tostring(captionOf(row)))
    press(panel, row.dimen.x + math.floor(row.width / 2), row.dimen.y + math.floor(row.height / 2))
    check(plugin.store.page_buttons_audio == false, "a tap turns it off")
    check(not panel.closed, "the panel stays open")
    row = rowNamed(panel, "Page buttons control audio")
    check(row.item.checked_func() == false, "the row shows off")
    press(panel, row.dimen.x + math.floor(row.width / 2), row.dimen.y + math.floor(row.height / 2))
    check(plugin.store.page_buttons_audio == true, "a second tap turns it on")
    panel:closeMenu()
end

-- ── Button press and Button hold ────────────────────────────────────────
local PB = dofile(fork .. "/pagebuttons.lua")
local function valueOf(row)
    return row.item.mandatory_func and row.item.mandatory_func()
end
local function radios(panel)
    local n = 0
    for _, widget in ipairs(panel.widgets) do
        if widget.item and widget.item.radio then n = n + 1 end
    end
    return n
end
local function back(panel)
    panel:onBack()
    UI:runTicks()
    panel:paintTo(bb, 0, 0)
end
do
    local plugin = newPlugin{}
    local panel = openAudio(plugin)
    local function tap(row) press(panel, row.dimen.x + math.floor(row.width / 2), row.dimen.y + math.floor(row.height / 2)) end
    check(valueOf(rowNamed(panel, "Dim text")) == "All around" and next(plugin.store) == nil, "Dim text defaults without a write")
    tap(rowNamed(panel, "Dim text"))
    local around, ahead = rowNamed(panel, "All around"), rowNamed(panel, "Only ahead")
    check(panel:pageTitle() == "Dim text" and radios(panel) == 2 and around.dimen.y < ahead.dimen.y, "Dim text choices in order")
    check(around.item.checked_func() and not ahead.item.checked_func(), "All around is checked")
    tap(ahead)
    check(plugin.store.aligned_focus_mode == "ahead" and plugin.store.aligned_focus_dim == nil
        and plugin.repaints == 1, "Only ahead repaints without changing visibility")
    check(rowNamed(panel, "Only ahead").item.checked_func() and not rowNamed(panel, "All around").item.checked_func(),
        "the check moves to Only ahead")
    back(panel)
    check(valueOf(rowNamed(panel, "Dim text")) == "Only ahead", "Audio shows the saved choice")
    tap(rowNamed(panel, "Dim text"))
    tap(rowNamed(panel, "All around"))
    back(panel)
    check(valueOf(rowNamed(panel, "Dim text")) == "All around" and plugin.store.aligned_focus_mode == "around"
        and plugin.repaints == 2, "switching back repaints once")
    panel:closeMenu()
end
do
    local plugin = newPlugin{}
    local panel = openAudio(plugin)
    local function tap(row) press(panel, row.dimen.x + math.floor(row.width / 2), row.dimen.y + math.floor(row.height / 2)) end
    local press_row, hold_row = rowNamed(panel, "Button press"), rowNamed(panel, "Button hold")
    check(press_row and press_row.enabled and valueOf(press_row) == "Sentence", "Button press: enabled, Sentence by default")
    check(hold_row and hold_row.enabled and valueOf(hold_row) == "Volume",
        "Button hold: enabled, Volume by default, got " .. tostring(hold_row and valueOf(hold_row)))
    check(next(plugin.store) == nil, "opening the panel writes nothing")

    -- The press select's page: every choice of the plugin's list, in order,
    -- with its caption (a choice without one shows its name alone).
    tap(press_row)
    check(#panel.item_table_stack == 1 and panel:pageTitle() == "Button press", "a tap opens the Button press page")
    local choices = PB.selects.press.choices
    for i, choice in ipairs(choices) do
        local row = rowNamed(panel, choice.text)
        check(row and row.item.radio, "choice " .. i .. " listed as a radio row: " .. choice.text)
        check(row and captionOf(row) == (choice.caption or choice.text),
            "choice " .. i .. " has its caption, got " .. tostring(row and captionOf(row)))
        check(row and row.item.checked_func() == (i == 1), "only the default is checked: " .. choice.text)
    end
    check(radios(panel) == #choices, "one radio row per choice, got " .. radios(panel))
    tap(rowNamed(panel, "Volume"))
    check(plugin.store.page_buttons_press == "volume" and plugin.store.page_buttons_hold == nil,
        "choosing Volume saves the press select only")
    check(rowNamed(panel, "Volume").item.checked_func() and not rowNamed(panel, "Sentence").item.checked_func(),
        "the check moves to Volume")
    check(not panel.closed and #panel.item_table_stack == 1, "the page stays open")
    back(panel)
    check(valueOf(rowNamed(panel, "Button press")) == "Volume", "back on the Audio tab the row shows Volume")
    tap(rowNamed(panel, "Button press"))
    tap(rowNamed(panel, "Sentence"))
    back(panel)
    check(valueOf(rowNamed(panel, "Button press")) == "Sentence", "and Sentence again")

    -- The hold select.
    tap(rowNamed(panel, "Button hold"))
    check(panel:pageTitle() == "Button hold" and radios(panel) == #PB.selects.hold.choices, "the Button hold page")
    tap(rowNamed(panel, "Play/pause, speed"))
    check(plugin.store.page_buttons_hold == "play_speed" and plugin.store.page_buttons_press == "sentence",
        "hold Play/pause, speed saved")
    back(panel)
    check(valueOf(rowNamed(panel, "Button hold")) == "Play/pause, speed", "the row shows Play/pause, speed")

    -- The switch off: both selects are disabled, ignore taps and keep their choice.
    tap(rowNamed(panel, "Page buttons control audio"))
    check(plugin.store.page_buttons_audio == false, "page buttons off")
    for _, name in ipairs{ "Button press", "Button hold" } do
        local row = rowNamed(panel, name)
        check(row and not row.enabled, name .. " is disabled without the switch")
        tap(row)
        check(#panel.item_table_stack == 0, name .. ": a disabled row opens nothing")
    end
    check(valueOf(rowNamed(panel, "Button press")) == "Sentence", "the choice is kept while off")
    local headphones = rowNamed(panel, "Headphone buttons")
    check(headphones.enabled and valueOf(headphones) == "Sentence", "headphones independent of the page switch")
    tap(headphones)
    check(radios(panel) == 3 and rowNamed(panel, "Sentence").item.checked_func(), "three choices, Sentence selected")
    for _, seconds in ipairs{ 15, 30 } do
        local label = seconds .. " s back and forward"
        tap(rowNamed(panel, label))
        check(plugin.store.headphone_buttons == "skip" .. seconds and rowNamed(panel, label).item.checked_func(),
            "headphone setting saved and checked: " .. label)
    end
    back(panel)
    check(valueOf(rowNamed(panel, "Headphone buttons")) == "30 s back and forward", "headphone setting shown after Back")
    check(plugin.store.page_buttons_audio == false and plugin.store.page_buttons_hold == "play_speed",
        "headphones leave page settings alone")
    tap(rowNamed(panel, "Page buttons control audio"))
    check(rowNamed(panel, "Button press").enabled and rowNamed(panel, "Button hold").enabled, "enabled again")
    panel:closeMenu()
end

-- An older plugin without pagebuttons.lua: the switch alone.
do
    local plugin = newPlugin{}
    plugin.path = root .. "/tests/menu-render" -- a folder without the plugin's files
    local panel = openAudio(plugin)
    check(not rowNamed(panel, "Surrounding text") and not rowNamed(panel, "Dim text"), "no dim rows without focusdim.lua")
    check(rowNamed(panel, "Page buttons control audio") and not rowNamed(panel, "Button press")
        and not rowNamed(panel, "Button hold") and not rowNamed(panel, "Headphone buttons"), "no selects without pagebuttons.lua")
    panel:closeMenu()
end

-- ── Sleep timer and Chapters open over the panel (R18 U9) ─────────────────
do
    local plugin = newPlugin{}
    local remaining = 754
    function plugin:getSleepTimerRemaining() return remaining end
    plugin.media_sync = { state = "playing", playback_bar = { chapter_title = "Eight" },
        setSpeed = function() end, getSpeed = function() return 1 end }
    local pickers, lists = {}, {}
    function plugin:_showSleepTimerDialog(menu) pickers[#pickers + 1] = menu end
    function plugin:_stopSleepTimerWithUndo() end
    function plugin.media_sync:showChapterList(opts) lists[#lists + 1] = opts end
    local panel = openAudio(plugin)
    local timer = rowNamed(panel, "Sleep timer")
    check(timer and timer.item.mandatory_func() == "13 min", "a running timer: the row shows the time left")
    panel:onMenuSelect(timer.item)
    UI:runTicks()
    check(not panel.closed, "Sleep timer: the panel stays open under the picker")
    check(#pickers == 1 and pickers[1] == panel, "the picker gets the panel, to redraw the row when it closes")
    remaining = 0
    check(timer.item.mandatory_func() == "Off", "after Stop timer the row reads Off")
    panel:onMenuSelect(rowNamed(panel, "Chapters").item)
    UI:runTicks()
    check(not panel.closed and #lists == 1 and type(lists[1].on_pick) == "function",
        "Chapters: the list opens over the panel")
    lists[1].on_pick()
    check(panel.closed, "a picked chapter closes the panel (the page goes to it)")
end

-- ── Without the plugin ──────────────────────────────────────────────────
do
    UI:reset()
    local ui = env.document("cre")
    local holder = {}
    local function get_panel() return holder.panel end
    local tabs, exit_item = Kobo.build("reader", ui, env.tree("reader", {}),
        { tabs = Screens.reader(ui, get_panel), panel_ref = get_panel })
    local panel = Kobo.Panel:new{ host = "reader", ui = ui, top = TOP, tab_item_table = tabs, exit_item = exit_item,
        last_index = AUDIO, not_shown = true }
    panel.not_shown = nil
    holder.panel = panel
    UI:show(panel)
    UI:runTicks()
    panel:paintTo(bb, 0, 0)
    check(not rowNamed(panel, "Surrounding text") and not rowNamed(panel, "Dim text") and not rowNamed(panel, "Page buttons control audio")
        and not rowNamed(panel, "Button press") and not rowNamed(panel, "Button hold"), "no plugin: none of the rows")
    panel:closeMenu()
end

if failures > 0 then
    io.stderr:write(failures .. " check(s) failed\n")
    os.exit(1)
end
print("OK: Audio tab Sleep timer and Chapters over the panel, Surrounding text (visibility, default 40 %, migration, live repaint, 100 % normal text), Page buttons control audio, Button press and Button hold")
