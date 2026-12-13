-- run-host: {repo} {stock} {tmp}
--[[
Kobo menu panel: playback speed (the Audio tab's Speed row and the Playback
speed page it opens, patches/kobo-menu-screens.lua).

Usage: luajit tests/kobo-menu-speed.lua <repo root> <stock koreader root> <empty temp dir>

Checks, with a stand-in for the audiobook plugin:
  - the Speed row works while narration is stopped: the change goes through
    the plugin's player (which saves it and uses it at the next start), and
    only the Speed row repaints
  - with narration on screen every change is the bar's requestSpeed, never a
    second path; a bar without it (an older plugin) keeps its on_speed
  - the name opens the Playback speed page; − / +, a hold, the scale, a chip,
    Save, Edit, remove, Reset and Done call the plugin's speedprefs interface
    and repaint only the rows that changed, never the whole panel
  - "Show on the corner player" is the plugin's own setting and tells a
    corner player on screen
  - no plugin, a plugin without speedprefs.lua, and a plugin without a player
  - nothing is scheduled or repainted after the panel closes

The page runs twice: against a stand-in speedprefs.lua written from the shared
interface, and against the plugin's own file when the checkout has it.
]]
local root, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root"), assert(arg[3], "temp dir")
local env = dofile(root .. "/tests/kobo-menu-panel-env.lua")(root, stock)
local UI, Event, Geom = env.UI, env.Event, env.Geom

local failures = 0
local function check(cond, msg)
    if not cond then
        failures = failures + 1
        io.stderr:write("FAIL: " .. msg .. "\n")
    end
end
local function near(a, b) return type(a) == "number" and type(b) == "number" and math.abs(a - b) < 1e-6 end

local Kobo = env.load("KoboMenuPanel.lua")
Kobo.plan = env.load("kobo-menu-plan.lua")
local Screens = env.load("kobo-menu-screens.lua")(Kobo)
local TOP = 129

-- ── A stand-in speedprefs.lua, from the shared interface ─────────────────
local function writeFile(path, text)
    local file = assert(io.open(path, "w"))
    file:write(text)
    file:close()
end
os.execute('mkdir -p "' .. tmp .. '/standin" "' .. tmp .. '/bare"')
writeFile(tmp .. "/standin/speedprefs.lua", [[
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

-- ── Stand-ins for the plugin, its player and its bar ─────────────────────
local function label(speed)
    return (string.format("%.2f", speed):gsub("0+$", ""):gsub("%.$", "")) .. "×"
end

-- The bar of the speed dial build: requestSpeed shows the speed at once.
local function newBar(speed, legacy)
    local bar = { playback_speed = speed, requests = {}, applied = {}, corner = 0, dialogs = 0 }
    function bar:_speedText() return label(self.playback_speed) end
    function bar:refreshCornerSpeed() self.corner = self.corner + 1 end
    function bar:onSpeed() self.dialogs = self.dialogs + 1 end
    bar.on_speed = function(value)
        bar.applied[#bar.applied + 1] = value
        bar.playback_speed = value
    end
    if not legacy then
        function bar:requestSpeed(value)
            self.requests[#self.requests + 1] = value
            self.playback_speed = value
        end
    end
    return bar
end

-- opts: path (the plugin folder), state, speed, legacy (bar without
-- requestSpeed), player = false (no media_sync), quick, corner, handler (the
-- plugin has its own corner switch handler).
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
        local bar = state ~= "stopped" and newBar(store.playback_speed, opts.legacy) or nil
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

-- ── The panel on its Audio tab ───────────────────────────────────────────
local bb = setmetatable({}, { __index = function() return function() end end })
local AUDIO = 3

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

local function ges(kind, x, y)
    return { ges = kind, pos = Geom:new{ x = x, y = y, w = 0, h = 0 }, time = 0 }
end

-- A press and its release (a tap or a hold) at a point, then the queued
-- updates and a repaint. Returns the refresh requests it caused.
local function press(panel, x, y, kind)
    UI.dirty = {}
    panel:handleEvent(Event:new("Gesture", ges("touch", x, y)))
    local tinted = #UI.dirty
    panel:handleEvent(Event:new("Gesture", ges(kind or "tap", x, y)))
    UI:runTicks()
    local after = {}
    for i = tinted + 1, #UI.dirty do after[#after + 1] = UI.dirty[i] end
    if not panel.closed then panel:paintTo(bb, 0, 0) end
    return after, tinted
end

local function center(widget, zone)
    return widget.dimen.x + zone.x + math.floor(zone.w / 2), widget.dimen.y + zone.y + math.floor(zone.h / 2)
end

local function wholePanel(panel, entry)
    return entry.region == nil or entry.region.h >= panel.dimen.h
end

-- Every refresh after the press is a "ui" refresh inside `area`.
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

-- ── The Speed row ────────────────────────────────────────────────────────
-- Stopped: enabled, shows the saved speed, and a step goes to the player.
do
    local plugin = newPlugin{ path = tmp .. "/standin", state = "stopped", speed = 1.2 }
    local panel = openAudio(plugin)
    local row, timer = rowNamed(panel, "Speed"), rowNamed(panel, "Sleep timer")
    check(row and row.enabled, "stopped: the Speed row is enabled")
    check(timer and not timer.enabled, "stopped: Sleep timer still needs narration")
    check(row.shown_value == "1.2×", "stopped: the row shows the saved speed, got " .. tostring(row.shown_value))
    check(row.item.kobo_chevron and not row.item.kobo_caption, "the row has its chevron and no caption (R17)")
    local dirty, tinted = press(panel, center(row, row.plus_box))
    check(tinted == 1, "stopped +: the press tints once")
    check(#plugin.media_sync.sets == 1 and near(plugin.media_sync.sets[1], 1.25),
        "stopped +: the player takes 1.25 once")
    check(near(plugin.store.playback_speed, 1.25), "stopped +: the speed is saved for the next start")
    check(plugin.media_sync.deferred[1] == true, "stopped +: saved without a settings write per tap")
    check(#dirty == 1, "stopped +: one refresh, got " .. #dirty)
    row = rowNamed(panel, "Speed")
    within("stopped +", panel, dirty, rowArea(row))
    check(dirty[1] and dirty[1].region.h == row.height, "stopped +: only the Speed row repaints")
    check(row.shown_value == "1.25×", "stopped +: the row shows 1.25×")
    check(#UI.scheduled == 0 and #UI.ticks == 0, "stopped +: nothing is left scheduled")
    panel:closeMenu()
end

-- Stopped at the slowest speed: − sends nothing and repaints only the press.
do
    local plugin = newPlugin{ path = tmp .. "/standin", state = "stopped", speed = 0.5 }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    local dirty = press(panel, center(row, row.minus_box))
    check(#plugin.media_sync.sets == 0 and #plugin.saved == 0, "at 0.5× a − sends and saves nothing")
    check(#dirty == 1 and dirty[1].region.h == row.minus_box.h, "at 0.5× only the pressed box untints")
    check(panel.refresh_row == nil, "at 0.5× no row refresh is left pending")
    panel:closeMenu()
end

-- Playing: the bar's requestSpeed, and nothing else.
do
    local plugin = newPlugin{ path = tmp .. "/standin", state = "playing", speed = 1.1 }
    local bar = plugin.bar
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    check(row.enabled and row.shown_value == "1.1×", "playing: the row shows the bar's label")
    local dirty = press(panel, center(row, row.plus_box))
    check(#bar.requests == 1 and near(bar.requests[1], 1.15), "playing +: requestSpeed(1.15) once")
    check(#bar.applied == 0 and #plugin.media_sync.sets == 0 and #plugin.saved == 0,
        "playing +: no second speed path (on_speed, the player or the setting)")
    row = rowNamed(panel, "Speed")
    check(#dirty == 1 and dirty[1].region.h == row.height, "playing +: only the Speed row repaints")
    check(row.shown_value == "1.15×", "playing +: the row follows the label at once")
    press(panel, center(row, row.minus_box))
    press(panel, center(rowNamed(panel, "Speed"), rowNamed(panel, "Speed").minus_box))
    check(#bar.requests == 3 and near(bar.requests[3], 1.05), "playing − −: 1.1 then 1.05")
    -- Paused is the same path.
    plugin.media_sync.state = "paused"
    press(panel, center(rowNamed(panel, "Speed"), rowNamed(panel, "Speed").plus_box))
    check(#bar.requests == 4 and near(bar.requests[4], 1.1), "paused +: requestSpeed again")
    check(#UI.scheduled == 0, "the panel schedules nothing for a speed change")
    -- The chevron after the stepper opens the page, as the name does; it is not part of +.
    local row = rowNamed(panel, "Speed")
    check(row.plus_hit.x + row.plus_hit.w < row.width - 10, "the + zone ends before the chevron")
    check(row.plus_hit.w >= Kobo.u(44), "the + zone is still 44 design px wide")
    press(panel, row.dimen.x + row.width - 5, row.dimen.y + math.floor(row.height / 2))
    check(#bar.requests == 4 and #panel.item_table_stack == 1, "a tap on the chevron opens the page and steps nothing")
    panel:closeMenu()
end

-- An older plugin's bar (no requestSpeed): its on_speed, as before.
do
    local plugin = newPlugin{ path = tmp .. "/standin", state = "playing", speed = 1.0, legacy = true }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    press(panel, center(row, row.plus_box))
    check(#plugin.bar.applied == 1 and near(plugin.bar.applied[1], 1.05), "older bar +: on_speed(1.05)")
    check(#plugin.media_sync.sets == 0, "older bar +: the player is not called a second time")
    panel:closeMenu()
end

-- Text-to-speech: its bar is the sync controller's (media_sync stays
-- stopped), with its own rate. The row is disabled, as before the speed
-- page, and a step changes neither the saved narration speed nor its bar.
do
    local plugin = newPlugin{ path = tmp .. "/standin", state = "stopped", speed = 1.0 }
    local tts = newBar(1.33, true)
    tts.tts_mode = true
    plugin.sync_controller = { playback_bar = tts }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    check(row and not row.enabled, "text-to-speech: the Speed row is disabled")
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
    check(row.enabled, "text-to-speech stopped: the Speed row is enabled again")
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

local function pageSuite(path, name)
    local function note(msg) return name .. ": " .. msg end

    -- Playing, at a quick speed.
    do
        local plugin = newPlugin{ path = path, state = "playing", speed = 1.1 }
        local bar = plugin.bar
        local panel = openPage(plugin)
        local d = dial(panel)
        check(d.readout and d.scale and d.chips and d.actions and d.switch, note("the page has its controls"))
        check(has(d.readout, "1.1×"), note("the current speed is shown"))
        check(#d.chips.zones == 8, note("seven quick speeds and Edit"))
        check(chipFor(d, 1.1).selected and not chipFor(d, 1.3).selected, note("the current quick speed is marked"))
        check(not has(d.actions, "Add") and d.actions.zones[1].hidden and d.actions.zones[1].off,
            note("no Add at a quick speed: its chip says it (R17)"))
        check(not has(d.readout, "next time"), note("no stopped note while narration plays"))
        check(not has(d.readout, "left in"), note("length unknown: no time-left line"))

        -- + steps 0.05.
        local dirty = press(panel, center(d.readout, d.readout.zones[2]))
        check(#bar.requests == 1 and near(bar.requests[1], 1.15), note("+ requests 1.15"))
        check(#bar.applied == 0 and #plugin.media_sync.sets == 0, note("+ uses only requestSpeed"))
        within(note("+"), panel, dirty, dialArea(d))
        check(d.switch.dimen.y >= dialArea(d).y + dialArea(d).h, note("the switch row is outside the repainted rows"))
        check(has(d.readout, "1.15×") and not chipFor(d, 1.1).selected, note("the value and the chips follow"))
        check(has(d.actions, "Add 1.15×") and not d.actions.zones[1].off, note("Add names the speed"))
        check(part(panel, "content_h") == d.readout, note("the rows update in place (no rebuild)"))

        -- A hold steps 0.1.
        press(panel, center(d.readout, d.readout.zones[2]))
        local x, y = center(d.readout, d.readout.zones[1])
        press(panel, x, y, "hold")
        check(#bar.requests == 3 and near(bar.requests[2], 1.2) and near(bar.requests[3], 1.1),
            note("+ to 1.2, then a hold on − steps 0.1 to 1.1"))

        -- The scale.
        local scale = d.scale
        local sx = scale.dimen.x + scale.x0 + math.floor((2.0 - 0.5) / 2.5 * scale.track_w + 0.5)
        dirty = press(panel, sx, scale.dimen.y + math.floor(scale.height / 2))
        check(near(bar.requests[#bar.requests], 2.0), note("a tap on the scale at 2× requests 2"))
        within(note("scale"), panel, dirty, dialArea(d))
        press(panel, scale.dimen.x + scale.x0 + math.floor((1.62 - 0.5) / 2.5 * scale.track_w + 0.5),
            scale.dimen.y + math.floor(scale.height / 2))
        check(near(bar.requests[#bar.requests], 1.6), note("the scale snaps to 0.05"))
        press(panel, scale.dimen.x + scale.width - 1, scale.dimen.y + 5)
        check(near(bar.requests[#bar.requests], 3.0), note("past the end of the scale is 3×"))
        check(d.readout.zones[2].off, note("+ is off at 3×"))
        local count = #bar.requests
        press(panel, center(d.readout, d.readout.zones[2]))
        check(#bar.requests == count, note("+ at 3× requests nothing"))
        -- The end stop says why under the disabled button, as on the speed dial.
        check(has(d.readout, "max") and not has(d.readout, "min") and not has(d.readout, "0.05"),
            note("at 3× the + caption reads max and − has none"))
        press(panel, scale.dimen.x + scale.x0, scale.dimen.y + math.floor(scale.height / 2))
        check(near(bar.requests[#bar.requests], 0.5) and d.readout.zones[1].off, note("the scale's start is 0.5×"))
        check(has(d.readout, "min") and not has(d.readout, "max") and not has(d.readout, "0.05"),
            note("at 0.5× the − caption reads min and + has none"))

        -- Chips.
        dirty = press(panel, center(d.chips, chipFor(d, 1.5)))
        check(near(bar.requests[#bar.requests], 1.5), note("a chip requests its speed"))
        within(note("chip"), panel, dirty, dialArea(d))
        check(#panel.item_table_stack == 1 and not panel.closed, note("the page stays open after a chip"))
        count = #bar.requests
        dirty = press(panel, center(d.chips, chipFor(d, 1.5)))
        check(#bar.requests == count, note("the chip of the current speed requests nothing"))
        check(#dirty == 1 and dirty[1].region.h == chipFor(d, 1.5).h, note("and only its press untints"))

        -- Save as a quick speed.
        press(panel, center(d.scale, { x = d.scale.x0 + math.floor((1.25 - 0.5) / 2.5 * d.scale.track_w + 0.5), y = 0,
            w = 0, h = d.scale.height }))
        check(near(bar.requests[#bar.requests], 1.25), note("the scale sets 1.25"))
        plugin.saved = {}
        dirty = press(panel, center(d.actions, d.actions.zones[1]))
        local quick = plugin.store.quick_speeds
        check(type(quick) == "table" and #quick == 8 and near(quick[5], 1.25), note("Save adds 1.25, sorted"))
        check(#plugin.saved == 1 and plugin.saved[1] == "quick_speeds", note("Save writes the quick speeds once"))
        within(note("Save"), panel, dirty, dialArea(d))
        check(#d.chips.zones == 9 and chipFor(d, 1.25).selected, note("the new chip is there and marked"))
        check(d.actions.zones[1].hidden and not has(d.actions, "Already"), note("Add hides: the chip says it"))
        check(has(d.chips, "1.25×"), note("the chip is labeled"))
        plugin.saved = {}
        press(panel, center(d.actions, d.actions.zones[1]))
        check(#plugin.saved == 0, note("a Save that is off writes nothing"))
        check(#bar.requests == count + 1, note("saving never changes the speed"))

        -- Edit: remove, Reset, Done.
        local rows = #panel.parts.rows
        local edit = d.chips.zones[#d.chips.zones]
        dirty = press(panel, center(d.chips, edit))
        d = dial(panel)
        check(#panel.parts.rows == rows, note("Edit adds no hint row"))
        for _, entry in ipairs(dirty) do check(entry.mode == "ui", note("Edit does not flash")) end
        check(#d.actions.zones == 2 and d.actions.zones[1].id == "reset" and d.actions.zones[2].primary,
            note("Edit shows Reset to defaults and Add"))
        check(chipFor(d, 0.8).removable, note("chips can be removed while editing"))
        count = #bar.requests
        -- Remove and Reset act at once, then offer Fern's shared Undo.
        local undos = {}
        package.loaded.kobo_undo = { show = function(spec) undos[#undos + 1] = spec end }
        dirty = press(panel, center(d.chips, chipFor(d, 0.9)))
        quick = plugin.store.quick_speeds
        check(#quick == 7 and not near(quick[2], 0.9), note("a tap removes 0.9"))
        check(#undos == 1 and undos[1].text == "Speed removed", note("removing offers the Undo"))
        check(#bar.requests == count, note("removing never changes the speed"))
        within(note("remove"), panel, dirty, dialArea(d))
        check(d.actions.zones[2].hidden and not has(d.actions, "Already"), note("Add hides for a speed in the list"))
        dirty = press(panel, center(d.actions, d.actions.zones[1]))
        check(plugin.store.quick_speeds == nil, note("Reset clears the stored list"))
        within(note("Reset"), panel, dirty, dialArea(d))
        check(#undos == 2 and undos[2].text == "Speeds reset", note("Reset offers the Undo"))
        undos[2].undo()
        d = dial(panel)
        check(plugin.store.quick_speeds and #plugin.store.quick_speeds == 7 and #d.chips.zones == 8,
            note("the Undo puts the edited list back and the chips show it (7 and Edit)"))
        press(panel, center(d.actions, d.actions.zones[1]))
        d = dial(panel)
        package.loaded.kobo_undo = nil
        check(plugin.store.quick_speeds == nil, note("Reset again"))
        check(#d.chips.zones == 8 and d.actions.zones[1].off, note("the defaults are back and Reset turns off"))
        check(has(d.actions, "Add 1.25×") and not d.actions.zones[2].off, note("Add offers the current speed"))
        press(panel, center(d.actions, d.actions.zones[2]))
        check(plugin.store.quick_speeds and #plugin.store.quick_speeds == 8, note("Add saves it"))
        press(panel, center(d.chips, d.chips.zones[#d.chips.zones]))
        d = dial(panel)
        check(#panel.parts.rows == rows and #d.actions.zones == 1, note("Done leaves editing"))

        -- The corner switch: the plugin's own setting.
        check(d.switch.item.checked_func() == true, note("the corner switch starts on"))
        plugin.saved = {}
        dirty = press(panel, d.switch.dimen.x + 60, d.switch.dimen.y + math.floor(d.switch.height / 2))
        d = dial(panel)
        check(plugin.store.corner_speed_button == false, note("the switch turns the plugin's setting off"))
        check(#plugin.saved == 1 and plugin.saved[1] == "corner_speed_button", note("and writes only that setting"))
        check(bar.corner == 1, note("a corner player on screen is told once"))
        check(d.switch.item.checked_func() == false, note("the switch reads the setting back"))
        within(note("switch"), panel, dirty, rowArea(d.switch))
        -- Changed from the plugin's General settings: the same setting.
        plugin.store.corner_speed_button = true
        check(d.switch.item.checked_func() == true, note("a change made in the plugin's menu shows here"))
        press(panel, d.switch.dimen.x + d.switch.width - 10, d.switch.dimen.y + math.floor(d.switch.height / 2))
        check(plugin.store.corner_speed_button == false and bar.corner == 2, note("the box toggles it too"))

        -- Back returns to the Audio tab with the new speed on the row.
        panel:backToUpperMenu()
        panel:paintTo(bb, 0, 0)
        check(#panel.item_table_stack == 0 and rowNamed(panel, "Speed").shown_value == "1.25×",
            note("Back shows the new speed on the Speed row"))

        -- After closing: nothing scheduled, and a late change repaints nothing.
        panel:onMenuSelect(rowNamed(panel, "Speed").item)
        panel:paintTo(bb, 0, 0)
        local model = dial(panel).readout.model
        panel:closeMenu()
        check(panel.closed and #UI.scheduled == 0 and #UI.ticks == 0, note("closing leaves nothing scheduled"))
        UI.dirty = {}
        model.set(panel, 1.5)
        model.toggleEdit(panel)
        UI:runTicks()
        check(#UI.dirty == 0, note("a change after closing repaints nothing"))
    end

    -- Playing with a known length: the time left at this speed under the value.
    do
        local plugin = newPlugin{ path = path, state = "playing", speed = 1.15 }
        local bar = plugin.bar
        function bar:speedTimeLeftText(speed)
            local at = label(speed)
            return string.format("%d min left in this chapter · 29 min at 1× (%s)", math.floor(29 / speed + 0.5), at)
        end
        local panel = openPage(plugin)
        local d = dial(panel)
        check(has(d.readout, "25 min left in this chapter · 29 min at 1× (1.15×)"),
            note("time left under the value, got " .. texts(d.readout)))
        press(panel, center(d.readout, d.readout.zones[2]))
        check(has(dial(panel).readout, "24 min left in this chapter · 29 min at 1× (1.2×)"), note("time left follows the speed"))
        panel:closeMenu()
    end

    -- Stopped: the page works, through the player, and says when it applies.
    do
        local plugin = newPlugin{ path = path, state = "stopped", speed = 1.0 }
        local panel = openPage(plugin)
        local d = dial(panel)
        check(has(d.readout, "Used the next time narration starts"), note("stopped: the page says when it applies"))
        local dirty = press(panel, center(d.chips, chipFor(d, 1.3)))
        check(#plugin.media_sync.sets == 1 and near(plugin.media_sync.sets[1], 1.3), note("stopped: a chip goes to the player"))
        check(near(plugin.store.playback_speed, 1.3), note("stopped: the speed is saved"))
        check(plugin.media_sync.deferred[1] == true, note("stopped: no settings write per tap"))
        check(not has(d.readout, "left in"), note("stopped: no time-left line"))
        within(note("stopped chip"), panel, dirty, dialArea(d))
        press(panel, center(d.readout, d.readout.zones[1]))
        check(near(plugin.media_sync.sets[2], 1.25), note("stopped: − steps from the saved speed"))
        panel:closeMenu()
    end

    -- The plugin's own handler for the corner switch is the one that runs.
    do
        local plugin = newPlugin{ path = path, state = "playing", speed = 1.0, handler = true, corner = false }
        local panel = openPage(plugin)
        local d = dial(panel)
        check(d.switch.item.checked_func() == false, note("the switch shows a setting that is off"))
        local dirty = press(panel, d.switch.dimen.x + 60, d.switch.dimen.y + math.floor(d.switch.height / 2))
        d = dial(panel)
        check(#plugin.handled == 1 and plugin.handled[1] == true, note("the switch calls the plugin's handler once"))
        check(#plugin.saved == 0 and plugin.bar.corner == 0, note("and leaves saving and the corner player to it"))
        check(d.switch.item.checked_func() == true, note("the switch shows the handler's result"))
        within(note("switch with handler"), panel, dirty, rowArea(d.switch))
        panel:closeMenu()
    end

    -- A list at the minimum cannot shrink; a full list cannot grow.
    do
        local plugin = newPlugin{ path = path, state = "playing", speed = 1.4, quick = { 1, 1.5 } }
        local panel = openPage(plugin)
        local d = dial(panel)
        press(panel, center(d.chips, d.chips.zones[#d.chips.zones]))
        d = dial(panel)
        check(not chipFor(d, 1).removable, note("two quick speeds: no remove marks"))
        plugin.saved = {}
        press(panel, center(d.chips, chipFor(d, 1)))
        check(#plugin.saved == 0 and #plugin.store.quick_speeds == 2, note("two quick speeds: a tap removes nothing"))
        check(#plugin.bar.requests == 0, note("while editing a chip never sets the speed"))
        panel:closeMenu()

        plugin = newPlugin{ path = path, state = "playing", speed = 1.15, quick = { 0.8, 0.9, 1, 1.1, 1.25, 1.3, 1.5, 2 } }
        panel = openPage(plugin)
        d = dial(panel)
        check(has(d.actions, "Quick speeds are full") and d.actions.zones[1].off, note("a full list: Save is off"))
        plugin.saved = {}
        press(panel, center(d.actions, d.actions.zones[1]))
        check(#plugin.saved == 0, note("a full list: Save writes nothing"))
        panel:closeMenu()
    end
end

pageSuite(tmp .. "/standin", "stand-in speedprefs")
local own = root .. "/forks/audiobook.koplugin"
local probe = io.open(own .. "/speedprefs.lua")
if probe then
    probe:close()
    pageSuite(own, "the plugin's speedprefs")
else
    print("note: forks/audiobook.koplugin/speedprefs.lua is absent; the page ran against the stand-in only")
end

-- ── Without the plugin, its speedprefs.lua or its player ─────────────────
-- No plugin: the row is there, disabled, and does nothing.
do
    local panel = openAudio(nil)
    local row = rowNamed(panel, "Speed")
    check(row and not row.enabled and row.shown_value == "1×", "no plugin: the Speed row is disabled at 1×")
    check(not row.item.kobo_chevron, "no plugin: no page to open")
    local dirty = press(panel, center(row, row.plus_box))
    check(#dirty == 0 and #panel.item_table_stack == 0 and not panel.closed, "no plugin: a tap does nothing")
    row.item.kobo_stepper.step("+")
    check(#UI.ticks == 0, "no plugin: a step requests no refresh")
    local shown = #UI.shown
    panel:handleEvent(Event:new("Gesture", ges("hold", row.dimen.x + 60, row.dimen.y + 10)))
    check(#UI.shown == shown + 1, "no plugin: a hold explains why")
    panel:closeMenu()
end

-- A plugin without speedprefs.lua: the stepper works, the page is not offered.
do
    local plugin = newPlugin{ path = tmp .. "/bare", state = "stopped", speed = 1.0 }
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    check(row.enabled and not row.item.kobo_chevron and not row.item.sub_item_table_func,
        "no speedprefs.lua: the row is a plain stepper")
    press(panel, center(row, row.plus_box))
    check(near(plugin.media_sync.sets[1], 1.05), "no speedprefs.lua: the stepper still sets the speed")
    press(panel, rowNamed(panel, "Speed").dimen.x + 60, rowNamed(panel, "Speed").dimen.y + 20)
    check(#panel.item_table_stack == 0 and not panel.closed, "no speedprefs.lua, stopped: the name does nothing")
    panel:closeMenu()

    plugin = newPlugin{ path = tmp .. "/bare", state = "playing", speed = 1.0, legacy = true }
    panel = openAudio(plugin)
    row = rowNamed(panel, "Speed")
    press(panel, row.dimen.x + 60, row.dimen.y + 20)
    check(plugin.bar.dialogs == 1 and panel.closed, "no speedprefs.lua, playing: the name opens the player's dialog")
end

-- A plugin without a player: only the saved setting.
do
    local plugin = newPlugin{ path = tmp .. "/standin", player = false, speed = 0.9 }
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
    local plugin = newPlugin{ path = tmp .. "/standin", state = "playing", speed = 1.0 }
    function plugin.bar:requestSpeed() error("boom") end
    local panel = openAudio(plugin)
    local row = rowNamed(panel, "Speed")
    local ok = pcall(press, panel, center(row, row.plus_box))
    check(ok and not panel.closed, "a failing speed call is contained")
    panel:closeMenu()
end

if failures > 0 then
    io.stderr:write(failures .. " failure(s)\n")
    os.exit(1)
end
print("Panel playback speed passed: the Speed row stopped and playing, the page's dial, quick speeds and corner switch, partial refreshes, and the plugin-absent cases")
