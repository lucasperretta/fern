-- run-host:
-- covers: patches/FernHills.lua
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/pagebuttons.lua forks/audiobook.koplugin/speedprefs.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-theme-menu.lua
-- covers: settings/reader_menu_order.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua patches/FernWindow.lua
-- covers: patches/FernBookLink.lua patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- The book panel's Audio category: its rows against the Audiobook Read-Along plugin's own focusdim.lua and
-- pagebuttons.lua (Surrounding text, Dim text, page and headphone buttons, Sleep timer, Chapters), what a
-- PDF shows instead, and Original narration under Audio.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, UI, Event, ges, bb, rowNamed = T.check, env.UI, env.Event, env.ges, env.canvas, env.rowNamed
T.module("audiobook_gettext", function(s) return s end)
local H = env.hosts()
local newReader = H.reader
T.patch("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel
local Kobo = T.patch("KoboMenuPanel")
Kobo.plan = T.patch("kobo-menu-plan")
local Screens = T.patch("kobo-menu-screens")(Kobo)
local W, SH, AUDIO = 1264, 1680, 3
-- kobo-status-bar.lua's height at this width.
local BAR = math.floor(39 * W / 420 + 0.5)
local fork = T.plugin()

local function dirtyCount(mode)
    local n = 0
    for _, d in ipairs(UI.dirty) do if d.mode == mode then n = n + 1 end end
    return n
end
local function byId(list, id)
    for _, item in ipairs(list) do if item.menu_item_id == id then return item end end
end
local function byText(list, text)
    for _, item in ipairs(list) do if env.text(item) == text then return item end end
end
local function texts(list)
    local out = {}
    for _, item in ipairs(list) do out[#out + 1] = env.text(item) or (item.kobo_widget and "(note)") or "?" end
    return table.concat(out, " | ")
end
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

local function openAudio(plugin)
    UI:reset()
    local ui = env.document("cre")
    ui.audiobook = plugin
    return env.showPanel(Kobo, Screens, "reader", ui, AUDIO, nil, BAR)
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
    check(texts == "Speed | Surrounding text | Dim text | Sleep timer | Chapters | Page buttons control audio | Button press | "
        .. "Act on button down | Button hold | Headphone buttons | Narration settings", "Audio order, got " .. texts)
    local surround, buttons = rowNamed(panel, "Surrounding text"), rowNamed(panel, "Page buttons control audio")
    check(surround and surround.item.kobo_icon == "contrast", "Surrounding text has the contrast icon")
    check(rowNamed(panel, "Dim text").item.kobo_icon == "contrast", "Dim text shares the contrast icon")
    check(buttons and buttons.item.kobo_icon == "volume", "Page buttons has the volume icon")
    -- The page buttons' own glyph, one concept for both rows.
    check(rowNamed(panel, "Button press").item.kobo_icon == "page-button", "Button press has the page-button icon")
    check(rowNamed(panel, "Button hold").item.kobo_icon == "page-button", "Button hold has the page-button icon")
    check(rowNamed(panel, "Act on button down").item.kobo_icon == "page-button", "Act on button down has it too")
    panel:closeMenu()
end

-- Upright, all eleven rows share one page at their usual height, whatever narration does; sideways there are two pages.
do
    local function rowsOn(panel, what)
        local list, bottom = {}, 0
        for _, widget in ipairs(panel.widgets) do
            if widget.item then
                list[#list + 1] = env.text(widget.item)
                check(widget.height == panel.row_h, what .. ": usual row height, " .. list[#list])
                bottom = math.max(bottom, widget.dimen.y + widget.height)
            end
        end
        local edge = panel.dimen.y + panel.dimen.h
        check(bottom < edge and edge <= env.screen:getHeight(), what .. ": rows end at " .. bottom .. ", panel at " .. edge)
        return list
    end
    for _, case in ipairs{ { "stopped" }, { "playing" }, { "paused" }, { "playing", timer = 754 },
            { "stopped", store = { page_buttons_audio = false } }, { "paused", store = { page_buttons_on_down = false } } } do
        local plugin = newPlugin(case.store or {})
        plugin.media_sync.state = case[1]
        if case[1] ~= "stopped" then plugin.media_sync.playback_bar = { playback_speed = 1 } end
        if case.timer then function plugin:getSleepTimerRemaining() return case.timer end end
        local panel = openAudio(plugin)
        local what = case[1] .. (case.timer and ", timer" or "") .. (case.store and ", " .. next(case.store) .. " off" or "")
        check(panel.page_num == 1 and #rowsOn(panel, what) == 11, what .. ": one page, got " .. panel.page_num)
        check(rowNamed(panel, "Chapters").enabled == (case[1] ~= "stopped"), what .. ": Chapters follows narration")
        -- The same after the panel builds the page again.
        panel:switchMenuTab(1)
        panel:switchMenuTab(AUDIO)
        check(panel.page_num == 1, what .. ": one page after another category")
        panel:closeMenu()
    end

    env.screen:setRotationMode(env.screen.DEVICE_ROTATED_CLOCKWISE)
    local panel, all = openAudio(newPlugin{}), {}
    check(panel.page_num == 2, "sideways: two pages, got " .. panel.page_num)
    for page = 1, panel.page_num do
        panel:updateItems(page)
        panel:paintTo(bb, 0, 0)
        for _, name in ipairs(rowsOn(panel, "sideways, page " .. page)) do all[#all + 1] = name end
    end
    check(#all == 11 and all[11] == "Narration settings", "sideways: every row is on one of them")
    panel:closeMenu()
    env.screen:setRotationMode(env.screen.DEVICE_ROTATED_UPRIGHT)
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
-- Act on button down: on by default, above Button hold, which is disabled while it is on.
do
    local plugin = newPlugin{ page_buttons_hold = "play_speed" }
    local panel = openAudio(plugin)
    local function tap(name)
        local row = rowNamed(panel, name)
        press(panel, row.dimen.x + math.floor(row.width / 2), row.dimen.y + math.floor(row.height / 2))
    end
    local function state(what, down, hold)
        local down_row, hold_row = rowNamed(panel, "Act on button down"), rowNamed(panel, "Button hold")
        check(down_row.enabled and down_row.item.checked_func() == down, what .. ": the switch is usable and "
            .. (down and "on" or "off"))
        check(hold_row.enabled == hold, what .. ": Button hold is " .. (hold and "enabled" or "disabled"))
        check(valueOf(hold_row) == "Play/pause, speed", what .. ": the hold keeps its choice")
        check(down_row.dimen.y + down_row.height <= hold_row.dimen.y and hold_row.dimen.y - down_row.dimen.y < 2 * down_row.height,
            what .. ": the switch stands directly above it")
    end
    state("older saved values", true, false)
    check(plugin.store.page_buttons_on_down == nil, "opening the panel saves nothing")
    check(captionOf(rowNamed(panel, "Act on button down")) == "When on, holding a button does nothing", "the caption says why")
    tap("Button hold")
    check(#panel.item_table_stack == 0, "the disabled Button hold opens nothing")
    tap("Act on button down")
    check(plugin.store.page_buttons_on_down == false and not panel.closed, "a tap turns it off, the panel stays")
    state("off", false, true)
    tap("Page buttons control audio")
    state("off, page buttons off", false, false)
    tap("Act on button down")
    state("on, page buttons off", true, false)
    check(plugin.store.page_buttons_on_down == true, "it can be changed while the page buttons turn pages")
    tap("Page buttons control audio")
    state("on, page buttons on", true, false)
    check(rowNamed(panel, "Button press").enabled, "Button press stays usable")
    panel:closeMenu()
end
do
    local plugin = newPlugin{ page_buttons_on_down = false }
    local panel = openAudio(plugin)
    local function tap(row) press(panel, row.dimen.x + math.floor(row.width / 2), row.dimen.y + math.floor(row.height / 2)) end
    local press_row, hold_row = rowNamed(panel, "Button press"), rowNamed(panel, "Button hold")
    check(press_row and press_row.enabled and valueOf(press_row) == "Sentence", "Button press: enabled, Sentence by default")
    check(hold_row and hold_row.enabled and valueOf(hold_row) == "Volume",
        "Button hold: enabled, Volume by default, got " .. tostring(hold_row and valueOf(hold_row)))
    check(plugin.store.page_buttons_press == nil and plugin.store.page_buttons_hold == nil, "opening the panel writes nothing")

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
    check(valueOf(rowNamed(panel, "Button press")) == "Volume", "back in Audio the row shows Volume")
    tap(rowNamed(panel, "Button press"))
    tap(rowNamed(panel, "Sentence"))
    back(panel)
    check(valueOf(rowNamed(panel, "Button press")) == "Sentence", "and Sentence again")

    -- The hold select.
    panel.max_h = panel.standard_max_h - 1
    tap(rowNamed(panel, "Button hold"))
    local on_first = radios(panel)
    panel:updateItems(2)
    check(panel:pageTitle() == "Button hold" and panel.page_num == 2 and on_first + radios(panel) == #PB.selects.hold.choices,
        "the Button hold page")
    panel:updateItems(1)
    panel:paintTo(env.canvas, 0, 0)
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
    plugin.path = T.folder() -- without the plugin's files
    local panel = openAudio(plugin)
    check(not rowNamed(panel, "Surrounding text") and not rowNamed(panel, "Dim text"), "no dim rows without focusdim.lua")
    check(rowNamed(panel, "Page buttons control audio") and not rowNamed(panel, "Button press")
        and not rowNamed(panel, "Button hold") and not rowNamed(panel, "Headphone buttons")
        and not rowNamed(panel, "Act on button down"), "no selects without pagebuttons.lua")
    panel:closeMenu()
end

-- The rows read the plugin where it is installed, which is not always this checkout's forks/ folder.
do
    local plugin = newPlugin{}
    plugin.path = T.folder()
    for _, name in ipairs({ "focusdim.lua", "pagebuttons.lua" }) do
        local source, copy = assert(io.open(fork .. "/" .. name)), assert(io.open(plugin.path .. "/" .. name, "w"))
        copy:write(source:read("*a"))
        source:close()
        copy:close()
    end
    local panel = openAudio(plugin)
    check(rowNamed(panel, "Surrounding text") and rowNamed(panel, "Dim text") and rowNamed(panel, "Button press")
        and rowNamed(panel, "Button hold"), "a plugin installed elsewhere brings its rows")
    panel:closeMenu()
end

-- ── Sleep timer and Chapters open over the panel ─────────────────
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

-- ── A Sleep timer that runs before narration starts, as one started on Home ──
do
    local plugin = newPlugin{}
    local remaining, pickers = 754, 0
    function plugin:getSleepTimerRemaining() return remaining end
    function plugin:_showSleepTimerDialog() pickers = pickers + 1 end
    function plugin:_stopSleepTimerWithUndo() end
    local function tapTimer()
        local panel = openAudio(plugin)
        panel:paintTo(bb, 0, 0)
        local row = rowNamed(panel, "Sleep timer")
        press(panel, row.dimen.x + math.floor(row.dimen.w / 2), row.dimen.y + math.floor(row.dimen.h / 2))
        check(not rowNamed(panel, "Chapters").item.enabled_func(), "no player yet: Chapters waits for narration")
        local value = row.item.mandatory_func()
        panel:closeMenu()
        return value
    end
    check(tapTimer() == "13 min", "no player yet: the row shows the time left")
    check(pickers == 1, "no player yet: a tap opens the picker, which can stop the timer")
    remaining = 0
    check(tapTimer() == "Off" and pickers == 1, "no player and no timer: the row waits for narration, as before")
end

-- ── Without the plugin ──────────────────────────────────────────────────
do
    local panel = openAudio(nil)
    check(not rowNamed(panel, "Surrounding text") and not rowNamed(panel, "Dim text") and not rowNamed(panel, "Page buttons control audio")
        and not rowNamed(panel, "Button press") and not rowNamed(panel, "Button hold"), "no plugin: none of the rows")
    panel:closeMenu()
end

-- ── Original narration ──────────────────────────────────────────
do
    -- Suspend and resume: one rebuild on resume, nothing while idle or after close.
    local reader = newReader()
    reader.audiobook = {
        _init_ok = true, _hasMediaOverlays = function() return true end,
        media_sync = { state = "playing", playback_bar = { chapter_title = "Chapter 8" } },
        onMediaPlayPause = function(self)
            self.toggled = (self.toggled or 0) + 1
            self.media_sync.state = "playing"
        end,
        startMediaPlayback = function(self, options)
            self.started = (self.started or 0) + 1
            self.start_options = options
        end,
    }
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(AUDIO)
    UI:runTicks()
    check(#UI:ticks() == 0 and #UI:scheduled() == 0, "no idle work while the panel is open")
    local card = panel.tab_item_table[AUDIO][1].kobo_card
    check(card and card.glyph == "pause" and card.detail == "Playing · Chapter 8", "Original narration shows playing")
    UI:broadcastEvent(Event:new("Suspend"))
    reader.audiobook.media_sync.state = "paused"
    UI:broadcastEvent(Event:new("Resume"))
    check(#UI:ticks() == 1, "resume queues one rebuild")
    UI.dirty = {}
    UI:runTicks()
    check(#UI.dirty == 1 and UI.dirty[1].mode == "ui", "resume rebuild is one ui refresh")
    check(card.glyph == "play" and card.detail == "Paused · Chapter 8", "Original narration follows the player after resume")
    -- Tapping the card pauses or resumes and leaves the panel where it is:
    -- the card redraws with the new state, no flash.
    panel:paintTo(bb, 0, 0)
    UI.dirty = {}
    panel:onMenuSelect(panel.tab_item_table[AUDIO][1])
    check(reader.audiobook.toggled == 1 and reader._kobo_panel == panel and not panel.closed,
        "Original narration toggles and the panel stays open")
    check(dirtyCount("flashui") == 0 and #UI.dirty >= 1, "Original narration redraws in place, no flash")
    -- Stopped: a single tap starts narration, with the original panel above it.
    reader.audiobook.media_sync.state = "stopped"
    UI.dirty = {}
    panel:onMenuSelect(panel.tab_item_table[AUDIO][1])
    check(reader.audiobook.started == 1 and reader._kobo_panel == panel, "start keeps the panel")
    check(reader.audiobook.start_options.underneath == panel.show_parent, "start puts the bar under the panel")
    reader.audiobook.media_sync.state = "playing"
    reader.audiobook.start_options.on_state_changed()
    check(card.glyph == "pause" and dirtyCount("flashui") == 0, "start updates the card without a flash")
    check(dirtyCount("full") == 0, "Play from the panel: neither the tap nor the card asks for a full refresh")
    reader.audiobook.media_sync.state = "stopped"
    reader.audiobook._overlay_job = {}
    reader.audiobook.media_sync.stop = function()
        reader.audiobook._overlay_job = nil
        reader.audiobook.start_options.on_state_changed()
    end
    check(card.detail == "Cancel loading", "loading has a visible Cancel")
    panel:onMenuSelect(panel.tab_item_table[AUDIO][1])
    check(reader.audiobook._overlay_job == nil and reader._kobo_panel == panel, "Cancel stops loading and keeps the panel")
    panel:closeMenu()
    UI.dirty = {}
    reader.audiobook.start_options.on_state_changed()
    check(#UI.dirty == 0, "completion leaves the closed panel alone")
    UI:broadcastEvent(Event:new("Resume"))
    check(#UI:ticks() == 0 and #UI:scheduled() == 0, "no work after dismissal on resume")
    -- A loading player is not started twice.
    reader.audiobook.media_sync.state = "loading"
    api.show("reader", reader, reader.menu)
    reader._kobo_panel:onMenuSelect(reader._kobo_panel.tab_item_table[AUDIO][1])
    check(reader.audiobook.started == 1 and reader.audiobook.toggled == 1, "loading narration is not restarted")
end

do
    -- The minified player can start loading before the panel exists.
    local reader = newReader()
    local plugin = {
        _init_ok = true, _hasMediaOverlays = function() return true end,
        _overlay_job = {}, media_sync = { state = "stopped" },
        onMediaPlayPause = function(self) self.toggled = (self.toggled or 0) + 1 end,
    }
    reader.audiobook = plugin
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    UI:runTicks()
    panel:switchMenuTab(AUDIO)
    panel:paintTo(bb, 0, 0)
    local widget = panel.parts.rows[1].widget
    local function drawnDetail()
        local parts = panel.parts.rows[1].widget.parts
        -- The Hills cover precedes the three lines. The action follows them.
        return parts[#parts - 1].widget.text
    end
    check(drawnDetail() == "Cancel loading", "the open card renders Cancel while the minified player's job runs")
    plugin._overlay_job = nil
    plugin.media_sync.state = "playing"
    UI.dirty = {}
    widget:onTapSelect()
    check(not plugin.toggled, "a tap on the painted Cancel cannot pause playback")
    panel:refreshNarrationCard()
    check(drawnDetail() == "Playing", "completion from the minified player redraws the actual card widget")
    panel:paintTo(bb, 0, 0)
    widget:onTapSelect()
    check(plugin.toggled == 1, "a tap on the updated card controls playback")
    check(#UI.dirty == 1 and UI.dirty[1].mode == "ui" and UI.dirty[1].region.h == widget.height,
        "completion refreshes only Original narration")
    panel:refreshNarrationCard()
    check(#UI.dirty == 1, "an unchanged state does not refresh again")
    panel:closeMenu()
    UI.dirty = {}
    panel:refreshNarrationCard()
    check(#UI.dirty == 0, "a closed panel does not refresh")
end

-- ── Audio in a PDF ──────────────────────────────────────────────
do
    local plugin = { _init_ok = true, media_sync = { state = "stopped" },
        _hasMediaOverlays = function() return false end,
        openAudioFile = function(self) self.opened = (self.opened or 0) + 1 end }
    local reader = newReader("kopt", { plugin = plugin })
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    panel:switchMenuTab(3)
    check(texts(panel.item_table) == "(note) | Open a separate recording | Narration settings",
        "PDF Audio rows: " .. texts(panel.item_table))
    local note = panel.item_table[1].kobo_widget(panel, 600)
    check(note.height > 0 and note.enabled == false, "the note is a non-interactive paragraph")
    note:free()
    local open = panel.item_table[2]
    check(open.kobo_icon == "file-audio" and open.enabled_func(), "Open a separate recording is enabled with the player")
    panel:onMenuSelect(open)
    check(plugin.opened == 1 and reader._kobo_panel == nil, "it closes the panel and opens the plugin's file picker")
    -- An EPUB keeps the player rows.
    local epub = newReader("cre", { plugin = plugin })
    epub.document.file = "/unlinked.epub"
    api.show("reader", epub, epub.menu)
    epub._kobo_panel:switchMenuTab(3)
    check(texts(epub._kobo_panel.item_table):match("^Speed | Sleep timer | Chapters"), "EPUB Audio keeps the player rows")
    epub._kobo_panel:closeMenu()
end

-- ── The media overlay check runs once per book ───────────────────────
do
    local checks = 0
    local plugin = { _init_ok = true, media_sync = { state = "stopped" } }
    function plugin:_hasMediaOverlays() checks = checks + 1 return true end
    for _ = 1, 3 do
        local reader = newReader("cre", { plugin = plugin })
        reader.document.file = "/aligned.epub" -- a book no case above asked about
        reader:handleEvent(Event:new("Gesture", ges("swipe", W / 2, SH - 30, "north")))
        local panel = reader._kobo_panel
        check(panel and panel.host == "reader", "reader panel opens")
        if panel then panel:closeMenu() end
    end
    check(checks == 1, "media overlays are checked once per book, got " .. checks)
end

T.finish()
