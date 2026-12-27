-- Render scene: playback speed in the panel (patches/kobo-menu-screens.lua),
-- states "Audio tab" and "Speed page" of docs/menu-redesign/speed.html: the
-- Audio tab's Speed row and the Playback speed page it opens, in color,
-- grayscale and night, with narration playing and stopped, a speed that is
-- not a quick speed, a full list being edited and the corner switch
-- off. The Audio scenes also show Surrounding text, Page buttons
-- control audio, its Button press and Button hold selects (at their
-- defaults, Sentence and Volume) and Act on button down (at its default, on,
-- so Button hold is gray);
-- "audio-rows-normal-text" and its gray copy show Surrounding text at 100 %
-- and the page-button switch off (both selects disabled),
-- "audio-rows-selects-*" show press Sentence and hold Volume as saved choices,
-- "audio-rows-down-off-*" the same with Act on button down off, Button hold
-- in use,
-- "button-press-page-*" and "button-hold-page-*" show a select open (its page
-- of choices), and the "-landscape" scenes lay the panel out on a landscape
-- screen ("-page2": the Audio tab's second page there).
-- Round 4 (R18 U9), through the plugin's own main.lua and mediasync.lua:
-- "40-active-sleep-timer" (-night) the Sleep timer row tapped with a timer
-- running: the picker over the panel, with Stop timer; "40-sleep-timer-
-- stopped" after Stop timer: the row reads Off and the Undo shows the time
-- left; "25-sleep-timer-over-panel" the picker with no timer; "20-audio-
-- chapters" (-night) the chapter list over the panel.
-- Run with KOBO_RENDER_SCRIPT=scene-speed-panel.lua, KOBO_RENDER_ICONS=<repo>/icons
-- (the Status Bar's marks) and a private KOBO_RENDER_OUT.
-- The image packs only patches/. To render with the plugin's own
-- speedprefs.lua, stage it in <patches>/audiobook/ and pass that copy as
-- KOBO_PATCHES (as scene-speed-dial.lua does); without it a stand-in with the
-- same interface and defaults is used. Stage the plugin's focusdim.lua there
-- too for the Surrounding text row, and pagebuttons.lua for the Button press
-- and Button hold selects (neither has a stand-in). The narration bar is a stand-in too.
-- Each scene prints KOBO_GEOM with the panel's size and page count.
io.stdout:setvbuf("line")
local function step(msg) print("KOBO_STEP " .. msg) end
local ok, err = pcall(function()
require("setupkoenv")
step("env")
G_defaults = require("luadefaults"):open()
G_reader_settings = require("luasettings"):open("/tmp/settings.reader.lua")
KOBO_COLOR = true
local BB = require("ffi/blitbuffer")
local W, H = 1264, 1680
local PORTRAIT_W, PORTRAIT_H = W, H
local fakeDevice = { display_dpi = 300, model = "Kobo_monza" }
local screen = require("ffi/framebuffer_dummy"):new{ device = fakeDevice, debug = function() end }
screen.bb:free()
screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
screen.bb:fill(BB.COLOR_WHITE)
screen.isColorEnabled = function() return KOBO_COLOR end
fakeDevice.screen = screen
local power = { getCapacity = function() return 72 end, isCharging = function() return false end,
    isCharged = function() return false end, getBatterySymbol = function() return "" end }
local yes = { isTouchDevice = true, hasColorScreen = true, hasEinkScreen = true, hasFrontlight = true,
    canUseWAL = true, isKobo = true, hasGSensor = true }
setmetatable(fakeDevice, { __index = function(_, k)
    if k == "input" then return { group = { Back = { "Back" }, PgFwd = { "RPgFwd" }, PgBack = { "RPgBack" },
        Cursor = {}, Any = {}, }, fake_event_args = {} } end
    if k == "getPowerDevice" then return function() return power end end
    if yes[k] then return function() return true end end
    return function() return false end
end })
package.loaded.device = fakeDevice
step("device"); require("document/canvascontext"):init(fakeDevice)
local Geom = require("ui/geometry")
screen.getSize = function() return Geom:new{ w = W, h = H } end
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
step("uimanager")

local b64chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function b64(data)
    local out = {}
    for i = 1, #data, 3 do
        local a, b, c = data:byte(i, i + 2)
        local n = a * 65536 + (b or 0) * 256 + (c or 0)
        local s = ""
        for j = 3, 0, -1 do
            local idx = math.floor(n / 64 ^ j) % 64
            s = s .. b64chars:sub(idx + 1, idx + 1)
        end
        if not b then s = s:sub(1, 2) .. "==" elseif not c then s = s:sub(1, 3) .. "=" end
        out[#out + 1] = s
    end
    return table.concat(out)
end
local function emit(name)
    local path = "/tmp/" .. name .. ".png"
    screen.bb:writePNG(path)
    local f = io.open(path, "rb"); local data = f:read("*a"); f:close()
    os.remove(path)
    print("KOBO_PNG_BEGIN " .. name)
    local enc = b64(data)
    for i = 1, #enc, 4000 do print(enc:sub(i, i + 3999)) end
    print("KOBO_PNG_END " .. name)
    step("rendered " .. name)
end

-- ── Modules under test ──────────────────────────────────────────────────
local Kobo = dofile("/patches/KoboMenuPanel.lua")
Kobo.plan = dofile("/patches/kobo-menu-plan.lua")
local Theme = assert(package.loaded.kobo_theme, "the panel loads the theme")
local labels = dofile("/labels.lua")
package.loaded["ui/network/manager"] = package.loaded["ui/network/manager"] or {}
package.loaded["ui/widget/networksetting"] = package.loaded["ui/widget/networksetting"] or {}
local StatusBar = dofile("/patches/kobo-status-bar.lua")
local BAR_H = StatusBar.height()
local Screens = dofile("/patches/kobo-menu-screens.lua")(Kobo)
-- The plugin's modules translate through its own gettext.
package.loaded.audiobook_gettext = package.loaded.audiobook_gettext or require("gettext")
step("panel modules")

-- The plugin folder the panel loads speedprefs.lua from: the staged copy of
-- the plugin's file, else a stand-in with the same interface.
local plugin_path = "/patches/audiobook"
local staged = io.open(plugin_path .. "/speedprefs.lua")
if staged then
    staged:close()
else
    plugin_path = "/tmp/audiobook.koplugin"
    os.execute("mkdir -p " .. plugin_path)
    local file = assert(io.open(plugin_path .. "/speedprefs.lua", "w"))
    file:write([[
local P = { DEFAULT = { 0.8, 0.9, 1, 1.1, 1.3, 1.5, 2 }, MIN_COUNT = 2, MAX_COUNT = 8, LOW = 0.5, HIGH = 3.0, STEP = 0.05 }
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
    local list = P.list(store)
    for _, q in ipairs(list) do if math.abs(q - v) < 0.001 then return false, "duplicate" end end
    if #list >= P.MAX_COUNT then return false, "full" end
    list[#list + 1] = P.snap(v)
    table.sort(list)
    store:setSetting("quick_speeds", list)
    return true
end
function P.remove(store, v)
    local list = P.list(store)
    if #list <= P.MIN_COUNT then return false, "minimum" end
    for i, q in ipairs(list) do
        if math.abs(q - v) < 0.001 then
            table.remove(list, i)
            store:setSetting("quick_speeds", list)
            return true
        end
    end
    return false, "missing"
end
function P.reset(store) store:setSetting("quick_speeds", nil) return true end
function P.cornerShown(store) return store:getSetting("corner_speed_button", true) ~= false end
function P.setCornerShown(store, shown) store:setSetting("corner_speed_button", shown and true or false) end
return P
]])
    file:close()
end
step("speedprefs " .. (staged and "staged from the plugin" or "stand-in"))

-- ── Display mode and underlay ───────────────────────────────────────────
local function mode(opts)
    KOBO_COLOR = opts.color ~= false
    screen.night_mode = opts.night and true or false
    Theme.invalidate()
    screen.bb:setInverse(opts.night and 1 or 0)
end

local radios = { status = function() return { wifi = "connected", bluetooth = "ready" } end, open = function() end }
local body_face = Font:getFace("NotoSerif-Regular.ttf", 22)
local lines = {
    "The shore was closer than it had seemed from the hill.",
    "She folded the map into her coat and followed the path",
    "down through the long grass, past the ruined chapel",
    "and the line of stunted pines.",
    "",
    "The first lights appeared along the inlet as she reached",
    "the old road. Somewhere below, a dog barked twice and",
    "was silent.",
}
local function underlay()
    screen.bb:fill(BB.COLOR_WHITE)
    for row = 0, 17 do
        local text = TextWidget:new{ text = lines[row % #lines + 1], face = body_face }
        text:paintTo(screen.bb, 110, 330 + row * 74)
        text:free()
    end
    local window = { handleEvent = function() end }
    local bar = StatusBar:new{ width = W, host = window, show_parent = window, popups = radios, reader = true,
        back = function() end, search = function() end }
    bar:paintTo(screen.bb, 0, 0)
    bar:free()
end

-- ── The reader with a stand-in plugin ───────────────────────────────────
local function fakeTree()
    local ids = {}
    for id in pairs(labels) do ids[#ids + 1] = id end
    table.sort(ids)
    local tab = {}
    for _, id in ipairs(ids) do
        tab[#tab + 1] = { id = id, text = labels[id], callback = function() end }
    end
    tab[#tab + 1] = { id = "exit", text = "Exit", callback = function() end }
    return { tab }
end

local Configurable = require("frontend/configurable")
local CreOptions = require("ui/data/creoptions")
local configurable = Configurable:new()
configurable:loadDefaults(CreOptions)
function configurable:getValue(name) return self[name] end

-- opts: state ("playing", "stopped"), speed, quick, corner, dim (the stored
-- Surrounding text dim), buttons (false: page buttons control audio off),
-- press_choice and hold_choice (the page-button selects' saved choices),
-- on_down (false: Act on button down off),
-- timer (seconds left on a running sleep timer), real (the plugin's own
-- main.lua sleep timer and mediasync.lua chapter list, staged in
-- /patches/audiobook/, see `realPlugin` below).
local realPlugin
local function reader(opts)
    local store = { playback_speed = opts.speed or 1.1, quick_speeds = opts.quick,
        corner_speed_button = opts.corner, aligned_focus_dim = opts.dim, page_buttons_audio = opts.buttons,
        page_buttons_press = opts.press_choice, page_buttons_hold = opts.hold_choice,
        page_buttons_on_down = opts.on_down }
    local plugin = { _init_ok = true, path = plugin_path, _hasMediaOverlays = function() return false end,
        getSleepTimerRemaining = function() return opts.timer or 0 end }
    function plugin:getSetting(key, default)
        if store[key] ~= nil then return store[key] end
        return default
    end
    function plugin:setSetting(key, value) store[key] = value end
    local bar = { chapter_title = "Chapter eight", playback_speed = store.playback_speed }
    function bar:_speedText()
        return (string.format("%.2f", self.playback_speed):gsub("0+$", ""):gsub("%.$", "")) .. "×"
    end
    function bar:requestSpeed(value) self.playback_speed = value end
    -- As the player's: the chapter's remainder (29 min 6 s at 1×).
    function bar:speedTimeLeftText(speed)
        local text = string.format("%d min left", math.floor(1746 / speed / 60 + 0.5))
        if math.abs(speed - 1) > 0.001 then text = text .. " · 29 min at 1×" end
        return text
    end
    plugin.media_sync = { state = opts.state or "playing", playback_bar = bar,
        getSpeed = function() return store.playback_speed end,
        setSpeed = function(_, value) store.playback_speed = value end }
    if opts.real then realPlugin(plugin, bar, opts) end
    return {
        document = { configurable = configurable, file = "/cover.jpg" },
        config = { options = CreOptions },
        font = { font_face = "Bookerly" },
        doc_props = { display_title = "Tides of Verdance" },
        audiobook = plugin,
    }
end

local AUDIO_TAB = 3
local function widgetWith(panel, field)
    for _, widget in ipairs(panel.widgets) do
        if widget[field] ~= nil then return widget end
    end
    error("no widget with " .. field)
end

-- The screen's size: portrait, or landscape (the same panel, rotated screen).
local function orient(landscape)
    local w, h = PORTRAIT_W, PORTRAIT_H
    if landscape then w, h = PORTRAIT_H, PORTRAIT_W end
    if w == W and h == H then return end
    W, H = w, h
    screen.bb:free()
    screen.bb = BB.new(W, H, BB.TYPE_BBRGB32)
end

-- Round 4 (R18 U9): the Audio tab's Sleep timer and Chapters rows open over
-- the panel through the plugin's real code: main.lua's sleep timer picker
-- (with Stop timer while a timer runs) and its stop with the shared Undo, and
-- mediasync.lua's chapter list (the Fern list rows, at least 9 mm tall). The
-- Fern dialog and list restyles and the Undo are loaded for these shots
-- only, after every other shot.
local App, MediaSync, Undo
local function loadReal()
    if App then return end
    -- As scene-dialogs-shared.lua loads them, in the device's name order.
    dofile("/patches/KoboThemeLoad.lua")
    for _, name in ipairs{ "2-kobo-theme", "2-fern-consistency-chrome", "2-fern-dialogs-lists",
            "2-fern-dialogs-shared", "2-fern-dialogs-quiet" } do
        local loaded, why = pcall(dofile, "/patches/" .. name .. ".lua")
        step((loaded and "patch loaded " or "patch failed ") .. name .. (loaded and "" or (": " .. tostring(why))))
    end
    Undo = dofile("/patches/KoboUndo.lua")
    package.loaded.kobo_undo = Undo
    App = dofile("/patches/audiobook/main.lua")
    -- Module locals Audiobook:init() sets; every function shares them.
    local values = { UIManager = require("ui/uimanager"), T = require("ffi/util").template,
        InfoMessage = require("ui/widget/infomessage"), Device = require("device") }
    for _, fn in ipairs{ App._showSleepTimerDialog, App._stopSleepTimerWithUndo, App._cancelSleepTimer } do
        for i = 1, 80 do
            local name = debug.getupvalue(fn, i)
            if not name then break end
            if values[name] then debug.setupvalue(fn, i, values[name]) end
        end
    end
    MediaSync = dofile("/patches/audiobook/mediasync.lua")
end
-- Chapter titles made up for the render (no book's own).
local CHAPTERS = { "Low Tide", "The Pier", "Weed and Rope", "Gulls", "The Harbour Wall", "Lanterns",
    "The Inlet", "Chapter Eight", "Stunted Pines", "The Old Road", "Coat Pockets", "Morning" }
function realPlugin(plugin, bar, opts)
    loadReal()
    setmetatable(plugin, { __index = App })
    plugin.getSleepTimerRemaining = nil
    if opts.timer and opts.timer > 0 then plugin._sleep_timer_end = os.time() + opts.timer end
    plugin._scheduleSleepTimerCheck = function() end
    local engine = { getPosition = function() return 7 * 1500 + 600 end, getDuration = function() return 12 * 1500 end,
        getSpeed = function() return plugin:getSetting("playback_speed", 1.1) end }
    local ms = MediaSync:new{ media_engine = engine }
    ms.plugin, ms.state, ms.playback_bar = plugin, "playing", bar
    ms.chapters = {}
    for i, title in ipairs(CHAPTERS) do ms.chapters[i] = { title = title, start_time = (i - 1) * 1500 + (i % 3) * 70 } end
    local speed = plugin.media_sync
    ms.getSpeed, ms.setSpeed = speed.getSpeed, speed.setSpeed
    plugin.media_sync = ms
end

-- opts: the reader's, plus page (open Playback speed), select (open the row
-- of that name: a select's page of choices), next_page (the tab's second
-- page), edit, color, night, landscape.
local function panelScene(name, opts)
    opts = opts or {}
    Theme.reset()
    orient(opts.landscape)
    mode(opts)
    local ui = reader(opts)
    local holder = {}
    local tabs, exit_item = Kobo.build("reader", ui, fakeTree(), {
        tabs = Screens.reader(ui, function() return holder.panel end),
        panel_ref = function() return holder.panel end })
    local panel = Kobo.Panel:new{ host = "reader", ui = ui, top = BAR_H, tab_item_table = tabs,
        exit_item = exit_item, last_index = AUDIO_TAB, not_shown = true }
    holder.panel = panel
    panel.not_shown = nil
    panel.visible = true
    panel:switchMenuTab(AUDIO_TAB)
    if opts.page then
        local speed
        for _, item in ipairs(panel.item_table) do
            if item.text == "Speed" then speed = item end
        end
        panel:onMenuSelect(assert(speed, "no Speed row"))
        assert(#panel.item_table_stack == 1, "the Speed row did not open its page")
    end
    if opts.select then
        local row
        for _, item in ipairs(panel.item_table) do
            if item.text == opts.select then row = item end
        end
        panel:onMenuSelect(assert(row, "no " .. opts.select .. " row"))
        assert(#panel.item_table_stack == 1, "the " .. opts.select .. " row did not open its page")
    end
    if opts.next_page then
        panel:onNextPage()
        assert(panel.page == 2, "no second page")
    end
    if opts.edit then
        widgetWith(panel, "zones").model.toggleEdit(nil)
        panel:updateItems()
    end
    underlay()
    panel:paintTo(screen.bb, 0, 0)
    if opts.over then
        -- What the row opens, painted over the panel as the window stack would.
        for _, widget in ipairs(opts.over(panel, ui) or {}) do widget:paintTo(screen.bb, 0, 0) end
    end
    screen.bb:setInverse(0)
    local d = panel.dimen
    print(string.format("KOBO_GEOM %s panel=%d,%d,%d,%d pages=%s/%s rows=%d", name, d.x, d.y, d.w, d.h,
        tostring(panel.page), tostring(panel.page_num), #panel.parts.rows))
    if d.y + d.h > H then error(name .. ": panel taller than the screen") end
    emit(name)
    panel:freeWidgets()
end
local function scene(name, opts)
    local done, failure = xpcall(panelScene, function(e)
        return tostring(e) .. " | " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 500)
    end, name, opts)
    orient(false)
    screen.bb:setInverse(0)
    screen.night_mode = false
    KOBO_COLOR = true
    if not done then print("KOBO_SCENE_ERROR " .. name .. " " .. tostring(failure)) end
end

local FULL = { 0.8, 0.9, 1, 1.1, 1.25, 1.3, 1.5, 2 }

scene("speed-audio-tab", {})
scene("speed-audio-tab-stopped", { state = "stopped" })
scene("speed-audio-tab-gray", { color = false })
scene("speed-audio-tab-night", { night = true })
scene("audio-rows-normal-text", { dim = 0, buttons = false })
-- A running timer: the Sleep timer row shows the time left without stopping it.
scene("audio-rows-timer-running", { timer = 754 })
scene("audio-rows-gray", { dim = 0, buttons = false, color = false })
local SELECTS = { press_choice = "sentence", hold_choice = "volume" }
local function with(base, extra)
    local t = {}
    for k, v in pairs(base) do t[k] = v end
    for k, v in pairs(extra) do t[k] = v end
    return t
end
scene("audio-rows-selects", SELECTS)
scene("audio-rows-selects-gray", with(SELECTS, { color = false }))
scene("audio-rows-selects-night", with(SELECTS, { night = true }))
scene("audio-rows-selects-landscape", with(SELECTS, { landscape = true }))
scene("audio-rows-selects-landscape-page2", with(SELECTS, { landscape = true, next_page = true }))
local DOWN_OFF = with(SELECTS, { on_down = false })
scene("audio-rows-down-off", DOWN_OFF)
scene("audio-rows-down-off-gray", with(DOWN_OFF, { color = false }))
scene("audio-rows-down-off-night", with(DOWN_OFF, { night = true }))
scene("audio-rows-down-off-landscape", with(DOWN_OFF, { landscape = true }))
scene("audio-rows-down-off-landscape-page2", with(DOWN_OFF, { landscape = true, next_page = true }))
scene("button-press-page", { select = "Button press" })
scene("button-press-page-gray", { select = "Button press", color = false })
scene("button-press-page-night", { select = "Button press", night = true })
scene("button-press-page-landscape", { select = "Button press", landscape = true })
scene("button-hold-page", with(SELECTS, { select = "Button hold" }))
scene("button-hold-page-gray", with(SELECTS, { select = "Button hold", color = false }))
scene("button-hold-page-night", with(SELECTS, { select = "Button hold", night = true }))
scene("button-hold-page-landscape", with(SELECTS, { select = "Button hold", landscape = true }))
scene("speed-audio-tab-landscape", { landscape = true })
scene("speed-audio-tab-landscape-page2", { landscape = true, next_page = true })
scene("speed-page", { page = true })
scene("speed-page-gray", { page = true, color = false })
scene("speed-page-night", { page = true, night = true })
scene("speed-page-not-quick", { page = true, speed = 1.15 })
scene("speed-page-stopped", { page = true, state = "stopped", speed = 1.3 })
scene("speed-page-slowest", { page = true, speed = 0.5, corner = false })
scene("speed-page-edit", { page = true, edit = true, speed = 1.25, quick = FULL })
scene("speed-page-edit-gray", { page = true, edit = true, speed = 1.25, quick = FULL, color = false })
scene("speed-page-edit-night", { page = true, edit = true, speed = 1.25, quick = FULL, night = true })
scene("speed-page-edit-two", { page = true, edit = true, speed = 1.4, quick = { 1, 1.5 } })

-- ── Round 4: over the panel (R18 U9) ────────────────────────────────────
local function rowItem(panel, text)
    for _, item in ipairs(panel.item_table) do
        if item.text == text then return item end
    end
    error("no " .. text .. " row")
end
-- Taps the row and returns the windows it opened (shown later, on top).
local function tapRow(panel, text)
    local UIManager = require("ui/uimanager")
    local opened, show, schedule = {}, UIManager.show, UIManager.scheduleIn
    UIManager.show = function(self, widget, ...)
        opened[#opened + 1] = widget
        return show(self, widget, ...)
    end
    -- The chapter list shows on the next tick: here, at once.
    UIManager.scheduleIn = function(_, _delay, fn) fn() end
    local done, why = xpcall(panel.onMenuSelect, function(e)
        return tostring(e) .. " | " .. debug.traceback("", 2):gsub("\n%s*", " < "):sub(1, 900)
    end, panel, rowItem(panel, text))
    UIManager.show, UIManager.scheduleIn = show, schedule
    assert(done, why)
    assert(not panel.closed, text .. ": the panel stays open")
    return opened
end
local function repaint(panel)
    -- The row's new value (the picker asks the panel to redraw its rows when
    -- it closes; here the panel is painted directly, not from the stack).
    panel:updateItems()
    underlay()
    panel:paintTo(screen.bb, 0, 0)
end
-- 40 Active sleep timer: the Audio tab row shows the time left; a tap opens
-- the picker over the panel, at the last value, with Stop timer.
scene("40-active-sleep-timer", { real = true, timer = 23 * 60 + 40, over = function(panel)
    return tapRow(panel, "Sleep timer")
end })
scene("40-active-sleep-timer-night", { real = true, timer = 23 * 60 + 40, night = true, over = function(panel)
    return tapRow(panel, "Sleep timer")
end })
-- After Stop timer: the picker closes, the row reads Off, the Undo shows
-- what stopped and the time left.
scene("40-sleep-timer-stopped", { real = true, timer = 23 * 60 + 40, over = function(panel)
    local picker = tapRow(panel, "Sleep timer")[1]
    picker.extra_callback(picker)
    repaint(panel)
    local bar = assert(Undo.current(), "the Undo")
    return { bar }
end })
-- No timer: the same picker without Stop timer.
scene("25-sleep-timer-over-panel", { real = true, over = function(panel)
    return tapRow(panel, "Sleep timer")
end })
-- 20 Audio chapters: the list over the panel, the current chapter checked.
scene("20-audio-chapters", { real = true, over = function(panel, ui)
    tapRow(panel, "Chapters")
    local list = assert(ui.audiobook.media_sync._chapter_menu_window, "the chapter list")
    return { list }
end })
scene("20-audio-chapters-night", { real = true, night = true, over = function(panel, ui)
    tapRow(panel, "Chapters")
    local list = assert(ui.audiobook.media_sync._chapter_menu_window, "the chapter list")
    return { list }
end })
Theme.reset()
end)
print(ok and "KOBO_TEST_EXIT=0" or ("KOBO_ERROR " .. tostring(err)))
