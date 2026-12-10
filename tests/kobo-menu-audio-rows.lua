-- run-host: {repo} {stock}
--[[
Kobo menu panel: the Audio tab's Surrounding text and Page buttons control
audio rows (patches/kobo-menu-screens.lua), against the audiobook plugin's own
focusdim.lua.

Usage: luajit tests/kobo-menu-audio-rows.lua <repo root> <stock koreader root>

Checks, with a stand-in for the audiobook plugin:
  - the rows' order and icons: Speed, Surrounding text, Sleep timer, Chapters,
    Page buttons control audio
  - Surrounding text shows visibility (100 − the stored dim): unset reads 40 %;
    a stored dim keeps its meaning (55 → 45 %); − / + step to the next 10 %,
    store the dim, repaint only the row and repaint the narrated sentence at
    once; 100 % is labelled normal text and is the limit
  - Page buttons control audio is on by default and toggles the plugin's
    page_buttons_audio setting
  - without the plugin neither row is shown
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
local fork = root .. "/forks/audiobook.koplugin"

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
    check(texts:find("^Speed | Surrounding text | Sleep timer | Chapters | Page buttons control audio"),
        "Audio tab order, got " .. texts)
    local surround, buttons = rowNamed(panel, "Surrounding text"), rowNamed(panel, "Page buttons control audio")
    check(surround and surround.item.kobo_icon == "contrast", "Surrounding text has the contrast icon")
    check(buttons and buttons.item.kobo_icon == "volume", "Page buttons has the volume icon")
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
    check(captionOf(row) == "Volume; hold for play/pause and speed", "caption, got " .. tostring(captionOf(row)))
    press(panel, row.dimen.x + math.floor(row.width / 2), row.dimen.y + math.floor(row.height / 2))
    check(plugin.store.page_buttons_audio == false, "a tap turns it off")
    check(not panel.closed, "the panel stays open")
    row = rowNamed(panel, "Page buttons control audio")
    check(row.item.checked_func() == false, "the row shows off")
    press(panel, row.dimen.x + math.floor(row.width / 2), row.dimen.y + math.floor(row.height / 2))
    check(plugin.store.page_buttons_audio == true, "a second tap turns it on")
    panel:closeMenu()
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
    check(not rowNamed(panel, "Surrounding text") and not rowNamed(panel, "Page buttons control audio"),
        "no plugin: neither row")
    panel:closeMenu()
end

if failures > 0 then
    io.stderr:write(failures .. " check(s) failed\n")
    os.exit(1)
end
print("OK: Audio tab Surrounding text (visibility, default 40 %, migration, live repaint, 100 % normal text) and Page buttons control audio")
