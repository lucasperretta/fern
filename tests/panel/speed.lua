-- run-host:
-- covers: forks/audiobook.koplugin/focusdim.lua forks/audiobook.koplugin/mediaengine.lua
-- covers: forks/audiobook.koplugin/pagebuttons.lua forks/audiobook.koplugin/speedprefs.lua
-- covers: patches/FernHardcover.lua patches/FernHardcoverCover.lua patches/FernStorytellerAccount.lua
-- covers: patches/KoboAbout.lua patches/KoboPressFeedback.lua patches/KoboSettingsGlyphs.lua
-- covers: patches/KoboTheme.lua patches/KoboThemeLoad.lua patches/kobo-theme-menu.lua
-- covers: settings/reader_menu_order.lua
-- covers: patches/FernWindow.lua
-- covers: patches/FernStorage.lua patches/FernMenuSearch.lua
-- covers: patches/FernNumber.lua patches/FernTextPage.lua
-- covers: patches/FernBookLink.lua patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Playback speed in the book panel: the Speed control under Audio and the Playback speed page behind its name.
-- A change goes to the player's bar, or to the player while narration is stopped; only the rows that
-- changed repaint; quick speeds and the corner switch are the plugin's own settings (its speedprefs.lua).
-- Plugins without that file or a player keep a plain stepper.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local env = T.use("panel")
local check, UI, Event, Geom, ges, bb, rowNamed = T.check, env.UI, env.Event, env.Geom, env.ges, env.canvas, env.rowNamed
local H = env.hosts()
local newReader = H.reader
T.patch("2-kobo-menu-panel")
local api = package.loaded.kobo_menu_panel
local Kobo = T.patch("KoboMenuPanel")
Kobo.plan = T.patch("kobo-menu-plan")
local Screens = T.patch("kobo-menu-screens")(Kobo)
local AUDIO = 3
local fork = T.plugin()
local function near(a, b) return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 1e-6 end

-- ── Stand-ins for the plugin, its player and its bar ─────────────────────
local function label(speed)
    return (string.format("%.2f", speed):gsub("0+$", ""):gsub("%.$", "")) .. "×"
end

-- The player's bar: requestSpeed shows the speed at once.
local function newBar(speed)
    local bar = { playback_speed = speed, requests = {}, applied = {}, corner = 0, dialogs = 0 }
    function bar:_speedText() return label(self.playback_speed) end
    function bar:refreshCornerSpeed() self.corner = self.corner + 1 end
    function bar:onSpeed() self.dialogs = self.dialogs + 1 end
    bar.on_speed = function(value)
        bar.applied[#bar.applied + 1] = value
        bar.playback_speed = value
    end
    function bar:requestSpeed(value)
        self.requests[#self.requests + 1] = value
        self.playback_speed = value
    end
    return bar
end

-- opts: path (the plugin folder), state, speed, player = false (no
-- media_sync), quick, corner, handler (the plugin has its own corner switch
-- handler).
local function newPlugin(opts)
    local store = { playback_speed = opts.speed or 1.0, quick_speeds = opts.quick, corner_speed_button = opts.corner }
    local plugin = { _init_ok = true, path = opts.path, store = store, saved = {} }
    function plugin:getSetting(key, default)
        if store[key] ~= nil then return store[key] end
        return default
    end
    plugin.flushed = 0
    function plugin:setSetting(key, value, no_flush)
        store[key] = value
        self.saved[#self.saved + 1] = key
        if not no_flush then self.flushed = self.flushed + 1 end
    end
    function plugin:_hasMediaOverlays() return false end
    function plugin:getSleepTimerRemaining() return 0 end
    if opts.handler then
        -- The plugin's one handler for the corner switch (its General settings row calls it).
        plugin.handled = {}
        function plugin:setCornerSpeedShown(shown)
            self.handled[#self.handled + 1] = shown
            store.corner_speed_button = shown and true or false
        end
    end
    if opts.player ~= false then
        local state = opts.state or "stopped"
        local bar = state ~= "stopped" and newBar(store.playback_speed) or nil
        local engine = store.playback_speed
        local sync = { state = state, playback_bar = bar, sets = {} }
        -- As MediaSync:setSpeed: the engine keeps the speed and saves it.
        -- defer_save: no settings write per tap (MediaSync writes once later).
        sync.deferred = {}
        function sync:setSpeed(value, defer_save)
            self.sets[#self.sets + 1] = value
            self.deferred[#self.deferred + 1] = defer_save == true
            engine = value
            store.playback_speed = value
        end
        function sync:getSpeed() return engine end
        plugin.media_sync = sync
        plugin.bar = bar
    end
    return plugin
end

-- ── The panel on its Audio page ───────────────────────────────────────────
local function openAudio(plugin)
    UI:reset()
    local ui = env.document("cre")
    ui.audiobook = plugin
    return env.showPanel(Kobo, Screens, "reader", ui, AUDIO)
end

-- A touch and its release (a tap or a hold) at a point, then the queued
-- updates and a repaint. Returns the refresh requests it caused; the touch
-- itself causes none.
local function press(panel, x, y, kind)
    UI.dirty = {}
    panel:handleEvent(Event:new("Gesture", ges("touch", x, y)))
    check(#UI.dirty == 0, "a touch refreshes nothing")
    panel:handleEvent(Event:new("Gesture", ges(kind or "tap", x, y)))
    UI:runTicks()
    local after = UI.dirty
    if not panel.closed then panel:paintTo(bb, 0, 0) end
    return after
end

local function center(widget, zone)
    return widget.dimen.x + zone.x + math.floor(zone.w / 2), widget.dimen.y + zone.y + math.floor(zone.h / 2)
end

local function wholePanel(panel, entry)
    return entry.region == nil or entry.region.h >= panel.dimen.h
end

-- Every refresh after the touch is a "ui" refresh inside `area`.
local function within(what, panel, dirty, area)
    check(#dirty >= 1, what .. ": something repaints")
    for _, entry in ipairs(dirty) do
        local r = entry.region
        check(entry.mode == "ui", what .. ": refresh mode is ui, got " .. tostring(entry.mode))
        check(entry.widget == panel.show_parent, what .. ": the panel's window repaints")
        check(r and r.y >= area.y and r.y + r.h <= area.y + area.h and r.x >= area.x and r.x + r.w <= area.x + area.w,
            what .. ": the refresh stays inside the changed rows")
        check(not wholePanel(panel, entry), what .. ": not the whole panel")
    end
end

local function rowArea(row)
    return Geom:new{ x = row.dimen.x, y = row.dimen.y, w = row.width, h = row.height }
end

-- ── The Speed control ────────────────────────────────────────────────────────
-- Stopped: enabled, shows the saved speed, and a step goes to the player.
do
    local plugin = newPlugin{ path = fork, state = "stopped", speed = 1.2 }
    local panel = openAudio(plugin)
    local row, timer = rowNamed(panel, "Speed"), rowNamed(panel, "Sleep timer")
    check(row and row.enabled, "stopped: the row of Speed is enabled")
    check(timer and not timer.enabled, "stopped: Sleep timer still needs narration")
    check(row.shown_value == "1.2×", "stopped: the row shows the saved speed, got " .. tostring(row.shown_value))
    check(row.item.kobo_chevron and not row.item.kobo_caption, "the row has its chevron and no caption")
    local dirty = press(panel, center(row, row.plus_box))
    check(#plugin.media_sync.sets == 1 and near(plugin.media_sync.sets[1], 1.25),
        "stopped +: the player takes 1.25 once")
    check(near(plugin.store.playback_speed, 1.25), "stopped +: the speed is saved for the next start")
    check(plugin.media_sync.deferred[1] == true, "stopped +: saved without a settings write per tap")
    check(#dirty == 1, "stopped +: one refresh, got " .. #dirty)
    row = rowNamed(panel, "Speed")
    within("stopped +", panel, dirty, rowArea(row))
    check(dirty[1] and dirty[1].region.h == row.height, "stopped +: only the row of Speed repaints")
    check(row.shown_value == "1.25×", "stopped +: the row shows 1.25×")
    check(#UI:scheduled() == 0 and #UI:ticks() == 0, "stopped +: nothing is left scheduled")
    panel:closeMenu()
end

-- Stopped at the slowest speed: − sends nothing and repaints nothing.
do
    local plugin = newPlugin{ path = fork, state = "stopped", speed = 0.5 }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    local dirty = press(panel, center(row, row.minus_box))
    check(#plugin.media_sync.sets == 0 and #plugin.saved == 0, "at 0.5× a − sends and saves nothing")
    check(#dirty == 0, "at 0.5× nothing repaints")
    check(panel.refresh_row == nil, "at 0.5× no row refresh is left pending")
    panel:closeMenu()
end

-- Playing: the bar's requestSpeed, and nothing else.
do
    local plugin = newPlugin{ path = fork, state = "playing", speed = 1.1 }
    local bar = plugin.bar
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    check(row.enabled and row.shown_value == "1.1×", "playing: the row shows the bar's label")
    local dirty = press(panel, center(row, row.plus_box))
    check(#bar.requests == 1 and near(bar.requests[1], 1.15), "playing +: requestSpeed(1.15) once")
    check(#bar.applied == 0 and #plugin.media_sync.sets == 0 and #plugin.saved == 0,
        "playing +: no second speed path (on_speed, the player or the setting)")
    row = rowNamed(panel, "Speed")
    check(#dirty == 1 and dirty[1].region.h == row.height, "playing +: only the row of Speed repaints")
    check(row.shown_value == "1.15×", "playing +: the row follows the label at once")
    press(panel, center(row, row.minus_box))
    press(panel, center(rowNamed(panel, "Speed"), rowNamed(panel, "Speed").minus_box))
    check(#bar.requests == 3 and near(bar.requests[3], 1.05), "playing − −: 1.1 then 1.05")
    -- Paused is the same path.
    plugin.media_sync.state = "paused"
    press(panel, center(rowNamed(panel, "Speed"), rowNamed(panel, "Speed").plus_box))
    check(#bar.requests == 4 and near(bar.requests[4], 1.1), "paused +: requestSpeed again")
    check(#UI:scheduled() == 0, "the panel schedules nothing for a speed change")
    -- The chevron after the stepper opens the page, as the name does; it is not part of +.
    local row = rowNamed(panel, "Speed")
    check(row.plus_hit.x + row.plus_hit.w < row.width - 10, "the + zone ends before the chevron")
    check(row.plus_hit.w >= Kobo.u(44), "the + zone is still 44 design px wide")
    press(panel, row.dimen.x + row.width - 5, row.dimen.y + math.floor(row.height / 2))
    check(#bar.requests == 4 and #panel.item_table_stack == 1, "a tap on the chevron opens the page and steps nothing")
    panel:closeMenu()
end

-- Text-to-speech: its bar is the sync controller's (media_sync stays
-- stopped), with its own rate. The row is disabled, as before the speed
-- page, and a step changes neither the saved narration speed nor its bar.
do
    local plugin = newPlugin{ path = fork, state = "stopped", speed = 1.0 }
    local tts = newBar(1.33)
    tts.tts_mode = true
    plugin.sync_controller = { playback_bar = tts }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    check(row and not row.enabled, "text-to-speech: the row of Speed is disabled")
    check(row.item.help_text_func() == "Start narration to use this control.",
        "text-to-speech: the row says why, got " .. tostring(row.item.help_text_func()))
    press(panel, center(row, row.plus_box))
    row.item.kobo_stepper.step("+")
    check(#plugin.media_sync.sets == 0 and near(plugin.store.playback_speed, 1.0),
        "text-to-speech: the saved narration speed is unchanged")
    check(#tts.applied == 0 and #tts.requests == 0, "text-to-speech: its bar is not driven")
    check(not row.item.sub_item_table_func(), "text-to-speech: no speed page")
    panel:closeMenu()
    -- Text-to-speech stopped (its bar gone): the row works again and saves.
    plugin.sync_controller.playback_bar = nil
    panel = openAudio(plugin)
    row = rowNamed(panel, "Speed")
    check(row.enabled, "text-to-speech stopped: the row of Speed is enabled again")
    press(panel, center(row, row.plus_box))
    check(near(plugin.media_sync.sets[1], 1.05), "text-to-speech stopped: the step saves the speed")
    panel:closeMenu()
end

-- ── The Playback speed page ──────────────────────────────────────────────
local function part(panel, field)
    for _, widget in ipairs(panel.widgets) do
        if widget[field] ~= nil then return widget end
    end
end
local function dial(panel)
    return { readout = part(panel, "content_h"), scale = part(panel, "track_w"), chips = part(panel, "chip_h"),
        actions = part(panel, "button_h"), switch = rowNamed(panel, "Show on the corner player") }
end
-- The rows a speed change may repaint: the readout down to the buttons.
local function dialArea(d)
    return Geom:new{ x = d.readout.dimen.x, y = d.readout.dimen.y, w = d.readout.width,
        -- The dial ends with the chips: Add and Reset sit on the "Quick
        -- speeds" line above them.
        h = math.max(d.actions.dimen.y + d.actions.height, d.chips.dimen.y + d.chips.height) - d.readout.dimen.y }
end
local function chipFor(d, speed)
    for _, zone in ipairs(d.chips.zones) do
        if zone.value and near(zone.value, speed) then return zone end
    end
end
local function texts(widget)
    local out = {}
    for _, p in ipairs(widget.parts) do out[#out + 1] = tostring(p.widget.text) end
    return table.concat(out, " | ")
end
local function has(widget, text)
    return texts(widget):find(text, 1, true) ~= nil
end

local function openPage(plugin)
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    -- A tap on the name.
    local dirty = press(panel, row.dimen.x + 60, row.dimen.y + math.floor(row.height / 2))
    check(#panel.item_table_stack == 1 and panel:pageTitle() == "Playback speed",
        "a tap on the row's name opens Playback speed")
    check(not panel.closed and UI:isWidgetShown(panel), "the page opens inside the panel")
    for _, entry in ipairs(dirty) do check(entry.mode == "ui", "opening the page does not flash") end
    return panel
end

-- Playing, at a quick speed.
do
    local plugin = newPlugin{ path = fork, state = "playing", speed = 1.1 }
    local bar = plugin.bar
    local panel = openPage(plugin)
    local d = dial(panel)
    check(d.readout and d.scale and d.chips and d.actions and d.switch, "the page has its controls")
    check(has(d.readout, "1.1×"), "the current speed is shown")
    check(#d.chips.zones == 8, "seven quick speeds and Edit")
    check(chipFor(d, 1.1).selected and not chipFor(d, 1.3).selected, "the current quick speed is marked")
    check(not has(d.actions, "Add") and d.actions.zones[1].hidden and d.actions.zones[1].off,
        "no Add at a quick speed: its chip says it")
    check(not has(d.readout, "next time"), "no stopped note while narration plays")
    check(not has(d.readout, "left in"), "length unknown: no time-left line")

    -- + steps 0.05.
    local dirty = press(panel, center(d.readout, d.readout.zones[2]))
    check(#bar.requests == 1 and near(bar.requests[1], 1.15), "+ requests 1.15")
    check(#bar.applied == 0 and #plugin.media_sync.sets == 0, "+ uses only requestSpeed")
    within("+", panel, dirty, dialArea(d))
    check(d.switch.dimen.y >= dialArea(d).y + dialArea(d).h, "the switch row is outside the repainted rows")
    check(has(d.readout, "1.15×") and not chipFor(d, 1.1).selected, "the value and the chips follow")
    check(has(d.actions, "Add 1.15×") and not d.actions.zones[1].off, "Add names the speed")
    check(part(panel, "content_h") == d.readout, "the rows update in place (no rebuild)")

    -- A hold steps 0.1.
    press(panel, center(d.readout, d.readout.zones[2]))
    local x, y = center(d.readout, d.readout.zones[1])
    press(panel, x, y, "hold")
    check(#bar.requests == 3 and near(bar.requests[2], 1.2) and near(bar.requests[3], 1.1),
        "+ to 1.2, then a hold on − steps 0.1 to 1.1")

    -- The scale.
    local scale = d.scale
    local sx = scale.dimen.x + scale.x0 + math.floor((2.0 - 0.5) / 2.5 * scale.track_w + 0.5)
    dirty = press(panel, sx, scale.dimen.y + math.floor(scale.height / 2))
    check(near(bar.requests[#bar.requests], 2.0), "a tap on the scale at 2× requests 2")
    within("scale", panel, dirty, dialArea(d))
    press(panel, scale.dimen.x + scale.x0 + math.floor((1.62 - 0.5) / 2.5 * scale.track_w + 0.5),
        scale.dimen.y + math.floor(scale.height / 2))
    check(near(bar.requests[#bar.requests], 1.6), "the scale snaps to 0.05")
    press(panel, scale.dimen.x + scale.width - 1, scale.dimen.y + 5)
    check(near(bar.requests[#bar.requests], 3.0), "past the end of the scale is 3×")
    check(d.readout.zones[2].off, "+ is off at 3×")
    local count = #bar.requests
    press(panel, center(d.readout, d.readout.zones[2]))
    check(#bar.requests == count, "+ at 3× requests nothing")
    -- The end stop says why under the disabled button, as on the Playback speed page.
    check(has(d.readout, "max") and not has(d.readout, "min") and not has(d.readout, "0.05"),
        "at 3× the + caption reads max and − has none")
    press(panel, scale.dimen.x + scale.x0, scale.dimen.y + math.floor(scale.height / 2))
    check(near(bar.requests[#bar.requests], 0.5) and d.readout.zones[1].off, "the scale's start is 0.5×")
    check(has(d.readout, "min") and not has(d.readout, "max") and not has(d.readout, "0.05"),
        "at 0.5× the − caption reads min and + has none")

    -- Chips.
    dirty = press(panel, center(d.chips, chipFor(d, 1.5)))
    check(near(bar.requests[#bar.requests], 1.5), "a chip requests its speed")
    within("chip", panel, dirty, dialArea(d))
    check(#panel.item_table_stack == 1 and not panel.closed, "the page stays open after a chip")
    count = #bar.requests
    dirty = press(panel, center(d.chips, chipFor(d, 1.5)))
    check(#bar.requests == count, "the chip of the current speed requests nothing")
    check(#dirty == 0, "and repaints nothing")

    -- Save as a quick speed.
    press(panel, center(d.scale, { x = d.scale.x0 + math.floor((1.25 - 0.5) / 2.5 * d.scale.track_w + 0.5), y = 0,
        w = 0, h = d.scale.height }))
    check(near(bar.requests[#bar.requests], 1.25), "the scale sets 1.25")
    plugin.saved = {}
    dirty = press(panel, center(d.actions, d.actions.zones[1]))
    local quick = plugin.store.quick_speeds
    check(type(quick) == "table" and #quick == 8 and near(quick[5], 1.25), "Save adds 1.25, sorted")
    check(#plugin.saved == 1 and plugin.saved[1] == "quick_speeds", "Save writes the quick speeds once")
    within("Save", panel, dirty, dialArea(d))
    check(#d.chips.zones == 9 and chipFor(d, 1.25).selected, "the new chip is there and marked")
    check(d.actions.zones[1].hidden and not has(d.actions, "Already"), "Add hides: the chip says it")
    check(has(d.chips, "1.25×"), "the chip is labeled")
    plugin.saved = {}
    press(panel, center(d.actions, d.actions.zones[1]))
    check(#plugin.saved == 0, "a Save that is off writes nothing")
    check(#bar.requests == count + 1, "saving never changes the speed")

    -- Edit: remove, Reset, Done.
    local rows = #panel.parts.rows
    local edit = d.chips.zones[#d.chips.zones]
    dirty = press(panel, center(d.chips, edit))
    d = dial(panel)
    check(#panel.parts.rows == rows, "Edit adds no hint row")
    for _, entry in ipairs(dirty) do check(entry.mode == "ui", "Edit does not flash") end
    check(#d.actions.zones == 2 and d.actions.zones[1].id == "reset" and d.actions.zones[2].primary,
        "Edit shows Reset to defaults and Add")
    check(chipFor(d, 0.8).removable, "chips can be removed while editing")
    count = #bar.requests
    -- Remove and Reset act at once, then offer Fern's shared Undo.
    local undos = {}
    package.loaded.kobo_undo = { show = function(spec) undos[#undos + 1] = spec end }
    dirty = press(panel, center(d.chips, chipFor(d, 0.9)))
    quick = plugin.store.quick_speeds
    check(#quick == 7 and not near(quick[2], 0.9), "a tap removes 0.9")
    check(#undos == 1 and undos[1].text == "Speed removed", "removing offers the Undo")
    check(#bar.requests == count, "removing never changes the speed")
    within("remove", panel, dirty, dialArea(d))
    check(d.actions.zones[2].hidden and not has(d.actions, "Already"), "Add hides for a speed in the list")
    dirty = press(panel, center(d.actions, d.actions.zones[1]))
    check(plugin.store.quick_speeds == nil, "Reset clears the stored list")
    within("Reset", panel, dirty, dialArea(d))
    check(#undos == 2 and undos[2].text == "Speeds reset", "Reset offers the Undo")
    undos[2].undo()
    d = dial(panel)
    check(plugin.store.quick_speeds and #plugin.store.quick_speeds == 7 and #d.chips.zones == 8,
        "the Undo puts the edited list back and the chips show it (7 and Edit)")
    press(panel, center(d.actions, d.actions.zones[1]))
    d = dial(panel)
    package.loaded.kobo_undo = nil
    check(plugin.store.quick_speeds == nil, "Reset again")
    check(#d.chips.zones == 8 and d.actions.zones[1].off, "the defaults are back and Reset turns off")
    check(has(d.actions, "Add 1.25×") and not d.actions.zones[2].off, "Add offers the current speed")
    press(panel, center(d.actions, d.actions.zones[2]))
    check(plugin.store.quick_speeds and #plugin.store.quick_speeds == 8, "Add saves it")
    press(panel, center(d.chips, d.chips.zones[#d.chips.zones]))
    d = dial(panel)
    check(#panel.parts.rows == rows and #d.actions.zones == 1, "Done leaves editing")

    -- The corner switch: the plugin's own setting.
    check(d.switch.item.checked_func() == true, "the corner switch starts on")
    plugin.saved = {}
    dirty = press(panel, d.switch.dimen.x + 60, d.switch.dimen.y + math.floor(d.switch.height / 2))
    d = dial(panel)
    check(plugin.store.corner_speed_button == false, "the switch turns the plugin's setting off")
    check(#plugin.saved == 1 and plugin.saved[1] == "corner_speed_button", "and writes only that setting")
    check(bar.corner == 1, "a minified player on screen is told once")
    check(d.switch.item.checked_func() == false, "the switch reads the setting back")
    within("switch", panel, dirty, rowArea(d.switch))
    -- Changed from the plugin's General settings: the same setting.
    plugin.store.corner_speed_button = true
    check(d.switch.item.checked_func() == true, "a change made in the plugin's menu shows here")
    press(panel, d.switch.dimen.x + d.switch.width - 10, d.switch.dimen.y + math.floor(d.switch.height / 2))
    check(plugin.store.corner_speed_button == false and bar.corner == 2, "the box toggles it too")

    -- Back returns to the Audio page with the new speed on the row.
    panel:backToUpperMenu()
    panel:paintTo(bb, 0, 0)
    check(#panel.item_table_stack == 0 and rowNamed(panel, "Speed").shown_value == "1.25×",
        "Back shows the new speed on the row of Speed")

    -- After closing: nothing scheduled, and a late change repaints nothing.
    panel:onMenuSelect(rowNamed(panel, "Speed").item)
    panel:paintTo(bb, 0, 0)
    local model = dial(panel).readout.model
    panel:closeMenu()
    check(panel.closed and #UI:scheduled() == 0 and #UI:ticks() == 0, "closing leaves nothing scheduled")
    UI.dirty = {}
    model.set(panel, 1.5)
    model.toggleEdit(panel)
    UI:runTicks()
    check(#UI.dirty == 0, "a change after closing repaints nothing")
end

-- Playing with a known length: the time left at this speed under the value.
do
    local plugin = newPlugin{ path = fork, state = "playing", speed = 1.15 }
    local bar = plugin.bar
    function bar:speedTimeLeftText(speed)
        local at = label(speed)
        return string.format("%d min left in this chapter · 29 min at 1× (%s)", math.floor(29 / speed + 0.5), at)
    end
    local panel = openPage(plugin)
    local d = dial(panel)
    check(has(d.readout, "25 min left in this chapter · 29 min at 1× (1.15×)"),
        "time left under the value, got " .. texts(d.readout))
    press(panel, center(d.readout, d.readout.zones[2]))
    check(has(dial(panel).readout, "24 min left in this chapter · 29 min at 1× (1.2×)"), "time left follows the speed")
    panel:closeMenu()
end

-- Stopped: the page works, through the player, and says when it applies.
do
    local plugin = newPlugin{ path = fork, state = "stopped", speed = 1.0 }
    local panel = openPage(plugin)
    local d = dial(panel)
    check(has(d.readout, "Used the next time narration starts"), "stopped: the page says when it applies")
    local dirty = press(panel, center(d.chips, chipFor(d, 1.3)))
    check(#plugin.media_sync.sets == 1 and near(plugin.media_sync.sets[1], 1.3), "stopped: a chip goes to the player")
    check(near(plugin.store.playback_speed, 1.3), "stopped: the speed is saved")
    check(plugin.media_sync.deferred[1] == true, "stopped: no settings write per tap")
    check(not has(d.readout, "left in"), "stopped: no time-left line")
    within("stopped chip", panel, dirty, dialArea(d))
    press(panel, center(d.readout, d.readout.zones[1]))
    check(near(plugin.media_sync.sets[2], 1.25), "stopped: − steps from the saved speed")
    panel:closeMenu()
end

-- The plugin's own handler for the corner switch is the one that runs.
do
    local plugin = newPlugin{ path = fork, state = "playing", speed = 1.0, handler = true, corner = false }
    local panel = openPage(plugin)
    local d = dial(panel)
    check(d.switch.item.checked_func() == false, "the switch shows a setting that is off")
    local dirty = press(panel, d.switch.dimen.x + 60, d.switch.dimen.y + math.floor(d.switch.height / 2))
    d = dial(panel)
    check(#plugin.handled == 1 and plugin.handled[1] == true, "the switch calls the plugin's handler once")
    check(#plugin.saved == 0 and plugin.bar.corner == 0, "and leaves saving and the minified player to it")
    check(d.switch.item.checked_func() == true, "the switch shows the handler's result")
    within("switch with handler", panel, dirty, rowArea(d.switch))
    panel:closeMenu()
end

-- A list at the minimum cannot shrink; a full list cannot grow.
do
    local plugin = newPlugin{ path = fork, state = "playing", speed = 1.4, quick = { 1, 1.5 } }
    local panel = openPage(plugin)
    local d = dial(panel)
    press(panel, center(d.chips, d.chips.zones[#d.chips.zones]))
    d = dial(panel)
    check(not chipFor(d, 1).removable, "two quick speeds: no remove marks")
    plugin.saved = {}
    press(panel, center(d.chips, chipFor(d, 1)))
    check(#plugin.saved == 0 and #plugin.store.quick_speeds == 2, "two quick speeds: a tap removes nothing")
    check(#plugin.bar.requests == 0, "while editing a chip never sets the speed")
    panel:closeMenu()

    plugin = newPlugin{ path = fork, state = "playing", speed = 1.15, quick = { 0.8, 0.9, 1, 1.1, 1.25, 1.3, 1.5, 2 } }
    panel = openPage(plugin)
    d = dial(panel)
    check(has(d.actions, "Quick speeds are full") and d.actions.zones[1].off, "a full list: Save is off")
    plugin.saved = {}
    press(panel, center(d.actions, d.actions.zones[1]))
    check(#plugin.saved == 0, "a full list: Save writes nothing")
    panel:closeMenu()
end

-- ── A plugin whose speedprefs.lua has only what the page needs ───────────
-- The shared interface, and no more: the plugin's own file also has functions the panel never calls.
do
    local folder = T.folder()
    local file = assert(io.open(folder .. "/speedprefs.lua", "w"))
    file:write([[
local P = { DEFAULT = { 0.8, 0.9, 1, 1.1, 1.3, 1.5, 2 }, MIN_COUNT = 2, MAX_COUNT = 8, LOW = 0.5, HIGH = 3.0, STEP = 0.05 }
local function same(a, b) return math.abs(a - b) < 0.001 end
function P.snap(v)
    v = math.max(P.LOW, math.min(P.HIGH, math.floor(v / P.STEP + 0.5) * P.STEP))
    return math.floor(v * 100 + 0.5) / 100
end
function P.list(store)
    local out = {}
    for i, v in ipairs(store:getSetting("quick_speeds", nil) or P.DEFAULT) do out[i] = v end
    return out
end
function P.add(store, v)
    v = P.snap(v)
    local list = P.list(store)
    for _, q in ipairs(list) do if same(q, v) then return false, "duplicate" end end
    if #list >= P.MAX_COUNT then return false, "full" end
    list[#list + 1] = v
    table.sort(list)
    store:setSetting("quick_speeds", list)
    return true
end
function P.remove(store, v)
    local list = P.list(store)
    if #list <= P.MIN_COUNT then return false, "minimum" end
    for i, q in ipairs(list) do
        if same(q, v) then
            table.remove(list, i)
            store:setSetting("quick_speeds", list)
            return true
        end
    end
    return false, "missing"
end
function P.reset(store) store:setSetting("quick_speeds", nil) return true end
function P.restore(store, list)
    local copy = {}
    for i, v in ipairs(list) do copy[i] = v end
    store:setSetting("quick_speeds", copy)
    return true
end
function P.nextQuick(store, current)
    local list = P.list(store)
    for _, q in ipairs(list) do if q > current + 0.001 then return q end end
    return list[1]
end
function P.cornerShown(store) return store:getSetting("corner_speed_button", true) ~= false end
function P.setCornerShown(store, shown) store:setSetting("corner_speed_button", shown and true or false) end
return P
]])
    file:close()
    local plugin = newPlugin{ path = folder, state = "playing", speed = 1.1 }
    local panel = openPage(plugin)
    local d = dial(panel)
    check(d.readout and d.scale and d.chips and d.actions and d.switch, "smaller speedprefs.lua: the page has its controls")
    check(#d.chips.zones == 8 and chipFor(d, 1.1).selected, "smaller speedprefs.lua: its quick speeds are the chips")
    press(panel, center(d.readout, d.readout.zones[2]))
    check(near(plugin.bar.requests[1], 1.15), "smaller speedprefs.lua: + steps")
    press(panel, center(d.actions, d.actions.zones[1]))
    check(plugin.store.quick_speeds and #plugin.store.quick_speeds == 8, "smaller speedprefs.lua: Add saves a quick speed")
    press(panel, center(d.chips, d.chips.zones[#d.chips.zones]))
    d = dial(panel)
    press(panel, center(d.chips, chipFor(d, 0.9)))
    check(#plugin.store.quick_speeds == 7 and not near(plugin.store.quick_speeds[2], 0.9),
        "smaller speedprefs.lua: Edit removes one")
    press(panel, center(d.actions, d.actions.zones[1]))
    check(plugin.store.quick_speeds == nil, "smaller speedprefs.lua: Reset clears the list")
    d = dial(panel)
    press(panel, d.switch.dimen.x + 60, d.switch.dimen.y + math.floor(d.switch.height / 2))
    check(plugin.store.corner_speed_button == false, "smaller speedprefs.lua: the switch is saved")
    panel:closeMenu()
end

-- ── Without the plugin, its speedprefs.lua or its player ─────────────────
-- No plugin: the row is there, disabled, and does nothing.
do
    local panel = openAudio(nil)
    local row = rowNamed(panel, "Speed")
    check(row and not row.enabled and row.shown_value == "1×", "no plugin: the row of Speed is disabled at 1×")
    check(not row.item.kobo_chevron, "no plugin: no page to open")
    local dirty = press(panel, center(row, row.plus_box))
    check(#dirty == 0 and #panel.item_table_stack == 0 and not panel.closed, "no plugin: a tap does nothing")
    row.item.kobo_stepper.step("+")
    check(#UI:ticks() == 0, "no plugin: a step requests no refresh")
    local shown = #UI.shown
    panel:handleEvent(Event:new("Gesture", ges("hold", row.dimen.x + 60, row.dimen.y + 10)))
    check(#UI.shown == shown + 1, "no plugin: a hold explains why")
    panel:closeMenu()
end

-- A plugin without speedprefs.lua: the stepper works, the page is not offered.
do
    local plugin = newPlugin{ path = T.folder(), state = "stopped", speed = 1.0 }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    check(row.enabled and not row.item.kobo_chevron and not row.item.sub_item_table_func,
        "no speedprefs.lua: the row is a plain stepper")
    press(panel, center(row, row.plus_box))
    check(near(plugin.media_sync.sets[1], 1.05), "no speedprefs.lua: the stepper still sets the speed")
    press(panel, rowNamed(panel, "Speed").dimen.x + 60, rowNamed(panel, "Speed").dimen.y + 20)
    check(#panel.item_table_stack == 0 and not panel.closed, "no speedprefs.lua, stopped: the name does nothing")
    panel:closeMenu()

    plugin = newPlugin{ path = T.folder(), state = "playing", speed = 1.0 }
    panel = openAudio(plugin)
    row = rowNamed(panel, "Speed")
    press(panel, row.dimen.x + 60, row.dimen.y + 20)
    check(plugin.bar.dialogs == 1 and panel.closed, "no speedprefs.lua, playing: the name opens the player's dialog")
end

-- A plugin without a player: only the saved setting.
do
    local plugin = newPlugin{ path = fork, player = false, speed = 0.9 }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    check(row.enabled and row.shown_value == "0.9×", "no player: the row shows the saved speed")
    press(panel, center(row, row.plus_box))
    check(near(plugin.store.playback_speed, 0.95) and plugin.saved[1] == "playback_speed",
        "no player: the step saves the plugin's speed setting")
    check(plugin.flushed == 0, "no player: saved without a settings write per tap")
    panel:closeMenu()
end

-- A failing bar does not take the panel down.
do
    local plugin = newPlugin{ path = fork, state = "playing", speed = 1.0 }
    function plugin.bar:requestSpeed() error("boom") end
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    local ok = pcall(press, panel, center(row, row.plus_box))
    check(ok and not panel.closed, "a failing speed call is contained")
    plugin.bar.requestSpeed = nil
    ok = pcall(press, panel, center(row, row.plus_box))
    check(ok and not panel.closed and #plugin.bar.applied == 0, "requestSpeed is the only way to the bar, also without it")
    panel:closeMenu()
end

-- ── Narration that starts, stops and gives way to text-to-speech in one book ──
do
    -- Audio speed stepper: player limits, and the row value refreshes.
    local reader = newReader()
    local speeds = {}
    local bar = { tts_mode = false, playback_speed = 0.5, _speedText = function(self) return self.playback_speed .. "×" end }
    function bar:requestSpeed(speed) speeds[#speeds + 1] = speed; self.playback_speed = speed end
    reader.audiobook = { _init_ok = true, media_sync = { state = "playing", playback_bar = bar } }
    api.show("reader", reader, reader.menu)
    local panel = reader._kobo_panel
    local speed = panel.tab_item_table[3][1]
    check(speed.kobo_stepper and speed.enabled_func(), "speed stepper enabled while narration plays")
    speed.kobo_stepper.step("-")
    check(#speeds == 0, "at the player minimum a − asks for nothing")
    speed.kobo_stepper.step("+")
    check(#speeds == 1 and speeds[1] == 0.55, "speed steps by 0.05")
    check(#UI:ticks() == 1, "stepper refreshes the panel once")
    UI:runTicks()
    panel:closeMenu()
    -- Text-to-speech: its bar is the sync controller's; the row is disabled
    -- and a step does not reach either bar.
    reader.audiobook.media_sync.state = "stopped"
    local tts = { tts_mode = true, playback_speed = 0.25 }
    function tts:requestSpeed(speed) speeds[#speeds + 1] = speed end
    reader.audiobook.sync_controller = { playback_bar = tts }
    api.show("reader", reader, reader.menu)
    speed = reader._kobo_panel.tab_item_table[3][1]
    check(speed.enabled_func() == false, "speed disabled during text-to-speech")
    speed.kobo_stepper.step("-")
    check(#speeds == 1, "a step during text-to-speech sets no speed")
    reader._kobo_panel:closeMenu()
    reader.audiobook.sync_controller = nil
    reader.audiobook.media_sync.state = "stopped"
    api.show("reader", reader, reader.menu)
    check(reader._kobo_panel.tab_item_table[3][1].enabled_func() == false, "speed disabled without narration")
end

T.finish()
