-- run-host:
-- covers: forks/audiobook.koplugin/icons/kobo-menu/ink/x.svg forks/audiobook.koplugin/speeddial.lua
-- covers: forks/audiobook.koplugin/speedprefs.lua
-- tier: read-along
-- Loads the real speeddial.lua (and speedprefs.lua) with stub KOReader widgets
-- and checks the Playback speed sheet's behavior: placement above the player,
-- − / + (hold 0.1), the scale, chips, Add, Edit/Done, Reset, no messages
-- and no hint (R17, R18), the time-left line, page buttons closing it, on_change for every change, partial refresh
-- regions, and a clean close with no timers.
-- Host only (LuaJIT); widget metrics are approximations, so this proves the
-- sheet's logic, not its pixels. Pixels: the render scene (see the report).
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local W, H = 1264, 1680
-- A letter is half its size wide; sizes are the dial's own, unscaled.
local S = T.use("player"){ scale = function(n) return math.floor(n * 2.107 + 0.5) end, text = function(widget)
    local size = widget.face.size
    return math.floor(#widget.text * size * 0.5), math.floor(size * 1.4)
end }
local Screen, Text, UI, shown = S.Screen, S.TextWidget, S.UI, {}
function Screen.getWidth() return W end
function Screen.getHeight() return H end
function Screen.isColorEnabled() return false end
T.module("ui/font", { getFace = function(_, name, size) return { name = name, size = size } end })
local Box = S.class(Text)
function Box:getSize()
    local size = self.face.size
    local lines = math.max(1, math.ceil(#self.text * size * 0.5 / self.width))
    return { w = self.width, h = math.floor(lines * size * (1 + self.line_height)) }
end
T.module("ui/widget/textboxwidget", Box)

local dirty, closes, timers = {}, {}, 0
function UI:show(widget)
    shown[#shown + 1] = widget
    if widget.onShow then widget:onShow() end
end
function UI:setDirty(widget, mode, region)
    if type(mode) == "function" then mode, region = mode() end
    dirty[#dirty + 1] = { widget = widget, mode = mode, region = region }
end
function UI:close(widget)
    closes[#closes + 1] = widget
    if widget.onCloseWidget then widget:onCloseWidget() end
end
local function count() timers = timers + 1 end
UI.scheduleIn, UI.nextTick, UI.tickAfterNext = count, count, count

local SpeedDial, SpeedPrefs = S.load("speeddial.lua"), S.load("speedprefs.lua")
local u = function(n) return math.floor(n * math.min(W, H) / 568 + 0.5) end

local function store(initial)
    local s = { data = {} }
    for k, v in pairs(initial or {}) do s.data[k] = v end
    function s:getSetting(key, default)
        if self.data[key] ~= nil then return self.data[key] end
        return default
    end
    function s:setSetting(key, value) self.data[key] = value end
    return s
end

local function open(opts)
    opts = opts or {}
    local log = { changes = {}, closed = 0 }
    opts.store = opts.store or store()
    opts.speed = opts.speed or 1.1
    opts.on_change = function(v) log.changes[#log.changes + 1] = v end
    opts.on_close = function() log.closed = log.closed + 1 end
    dirty = {}
    local dial = SpeedDial:new(opts)
    return dial, log
end

local function target(dial, id)
    for _, t in ipairs(dial.targets) do if t.id == id then return t end end
    error("no target " .. id)
end
local function has_target(dial, id)
    for _, t in ipairs(dial.targets) do if t.id == id then return true end end
    return false
end
local function center(r) return { x = r.x + math.floor(r.w / 2), y = r.y + math.floor(r.h / 2) } end
local function tap(dial, id) dirty = {}; return dial:onTapDial(nil, { pos = center(target(dial, id).screen) }) end
local function hold(dial, id) dirty = {}; return dial:onHoldDial(nil, { pos = center(target(dial, id).screen) }) end
local function text(dial, pattern)
    for _, part in ipairs(dial.parts) do
        local w = part.widget
        if w and w.text and w.text:find(pattern, 1, true) then return part end
    end
end
local function section(dial, name)
    for _, s in ipairs(dial.sections) do if s.name == name then return s end end
end

do -- open: shown at once, placed above the player, regional ui refresh
    local dial = open()
    T.check(shown[#shown] == dial, "new shows the sheet")
    T.check(#dirty == 1 and dirty[1].widget == dial and dirty[1].mode == "ui", "one regional ui refresh")
    local b = dial:bounds()
    T.check(dirty[1].region.y == b.y and dirty[1].region.h == b.h, "refresh is the sheet's bounds only")
    local bar_top = H - Screen:scaleBySize(44)
    T.check(dial.frame.y + dial.frame.h <= bar_top - u(8), "sits above the classic bar with a gap")
    T.check(dial.frame.y + dial.frame.h == bar_top - u(8), "and right on it (a short sheet, not centered)")
    T.check(dial.frame.x == math.floor((W - dial.frame.w) / 2) and dial.frame.w <= u(534))
    T.check(text(dial, "Playback speed"), "title")
    T.check(text(dial, "1.1×"), "large value")
    T.check(not text(dial, "of 8"), "no count")
    T.check(text(dial, "Add 1.1×") == nil, "1.1× is quick already")
    T.check(not text(dial, "Already a quick speed") and not has_target(dial, "save"),
        "no Add at a quick speed: its chip says it (R17)")
    T.check(not text(dial, "On the player, tap the speed button"), "no hint")
    T.check(not text(dial, "0.05") and not text(dial, "min") and not text(dial, "max"), "no step captions")
    T.check(text(dial, "1.5×") and not text(dial, "1.25×") and not text(dial, "0.75×"), "scale labels on the halves only")
    T.check(text(dial, "left in") == nil, "no time-left line without the length")

    -- From the minified player: the caller passes the corner's top edge.
    local corner_top = 1500
    dial = open{ bottom = function() return corner_top end }
    T.check(dial.frame.y + dial.frame.h == corner_top - u(8), "above the corner player")
    dial = open{ bottom = 1400 }
    T.check(dial.frame.y + dial.frame.h == 1400 - u(8), "bottom as a number")
end

do -- − and +: 0.05, hold 0.1, every change reported, partial refresh
    local dial, log = open{ speed = 1.1 }
    local header_end = section(dial, "header").h
    tap(dial, "plus")
    T.check(log.changes[1] == 1.15 and dial.speed == 1.15, "+ steps 0.05")
    T.check(text(dial, "1.15×"), "value redrawn")
    T.check(#dirty == 1 and dirty[1].widget == dial and dirty[1].mode == "ui")
    local r = dirty[1].region
    T.check(r.y >= dial.frame.y + header_end, "the header is not refreshed")
    T.check(r.y + r.h < dial.frame.y + dial.frame.h, "the buttons are not refreshed")
    T.check(r.h < dial.frame.h, "a part of the sheet only")
    tap(dial, "minus")
    T.check(log.changes[2] == 1.1, "− steps 0.05")
    hold(dial, "plus")
    T.check(log.changes[3] == 1.2, "hold + steps 0.1")
    hold(dial, "minus"); hold(dial, "minus")
    T.check(log.changes[5] == 1.0, "hold − steps 0.1")
    for _ = 1, 4 do tap(dial, "plus") end
    T.check(#log.changes == 9 and log.changes[9] == 1.2, "quick repeated taps each call on_change")
end

do -- limits
    local dial, log = open{ speed = 0.55 }
    tap(dial, "minus")
    T.check(log.changes[1] == 0.5)
    local h = dial.frame.h
    tap(dial, "minus")
    T.check(#log.changes == 1, "no change below 0.5")
    T.check(text(dial, "min") and not text(dial, "slowest"), "min under the off button, no message")
    T.check(dial.frame.h == h, "the sheet keeps its height")
    hold(dial, "minus")
    T.check(#log.changes == 1)
    dial, log = open{ speed = 2.95 }
    hold(dial, "plus")
    T.check(log.changes[1] == 3, "hold near the top stops at 3×")
    tap(dial, "plus")
    T.check(#log.changes == 1 and text(dial, "max") and not text(dial, "fastest"), "max, no message")
    tap(dial, "minus")
    T.check(log.changes[2] == 2.95 and not text(dial, "max"), "max goes with the stop")
end

do -- scale
    local dial, log = open{ speed = 1 }
    local t = target(dial, "scale")
    local function tapValue(v)
        dirty = {}
        dial:onTapDial(nil, { pos = { x = dial.frame.x + dial:scaleX(v), y = center(t.screen).y } })
    end
    tapValue(2)
    T.check(log.changes[1] == 2, "tap on 2× sets 2×")
    tapValue(1.35)
    T.check(log.changes[2] == 1.35)
    dial:onTapDial(nil, { pos = { x = t.screen.x + 1, y = center(t.screen).y } })
    T.check(log.changes[3] == 0.5, "left end is 0.5×")
    dial:onTapDial(nil, { pos = { x = t.screen.x + t.screen.w - 1, y = center(t.screen).y } })
    T.check(log.changes[4] == 3, "right end is 3×")
    for i = 0, 50 do
        local v = SpeedPrefs.snap(0.5 + i * 0.05)
        T.check(dial:scaleValue(dial:scaleX(v)) == v, "every 0.05 step is reachable: " .. v)
    end
end

do -- chips
    local dial, log = open{ speed = 1.15 }
    tap(dial, "chip:1.5×")
    T.check(log.changes[1] == 1.5 and dial.speed == 1.5, "chip sets the speed")
    T.check(#closes == 0 or closes[#closes] ~= dial, "sheet stays open")
    T.check(not dial.closed)
    local before = #log.changes
    tap(dial, "chip:1.5×")
    T.check(#log.changes == before, "the current speed is no change")
end

do -- save
    local s = store()
    local dial = open{ store = s, speed = 1.15 }
    T.check(text(dial, "Add 1.15×"))
    local h = dial.frame.h
    tap(dial, "save")
    T.check(SpeedPrefs.contains(s, 1.15), "saved")
    T.check(text(dial, "1.15×") and not text(dial, "Added"), "the chip is the answer, no message")
    T.check(not has_target(dial, "save") and not text(dial, "Already a quick speed"), "Add hidden: the chip says it")
    T.check(dial.frame.h == h, "the sheet keeps its height")
    T.check(dirty[1].region.y + dirty[1].region.h <= dial.frame.y + dial.frame.h, "repaint inside the sheet")
    tap(dial, "plus")
    T.check(text(dial, "Quick speeds are full"), "full label")
    tap(dial, "save")
    T.check(#SpeedPrefs.list(s) == 8 and not text(dial, "remove one first"), "off: nothing happens")
end

do -- edit, remove, minimum, add, reset, done
    local s = store()
    local dial, log = open{ store = s, speed = 1.25 }
    tap(dial, "edit")
    T.check(dial.editing and text(dial, "Done") and text(dial, "Reset to defaults") and text(dial, "Add 1.25×"))
    T.check(not text(dial, "Tap a speed to remove it"), "no edit hint")
    local dels = 0
    for _, part in ipairs(dial.parts) do if part.kind == "del" then dels = dels + 1 end end
    T.check(dels == 7, "every chip removable")
    tap(dial, "chip:1.3×")
    T.check(not SpeedPrefs.contains(s, 1.3) and not text(dial, "Removed"))
    T.check(#log.changes == 0, "removing never changes the speed")
    for _, v in ipairs({ "0.8×", "0.9×", "1×", "1.1×" }) do tap(dial, "chip:" .. v) end
    T.check(#SpeedPrefs.list(s) == 2)
    dels = 0
    for _, part in ipairs(dial.parts) do if part.kind == "del" then dels = dels + 1 end end
    T.check(dels == 0, "no remove marks at two")
    T.check(not pcall(target, dial, "chip:2×"), "at two, the chips are not removable targets")
    T.check(#SpeedPrefs.list(s) == 2 and not text(dial, "At least two"), "minimum, no message")
    tap(dial, "save")
    T.check(SpeedPrefs.contains(s, 1.25) and not text(dial, "Added"), "Add in edit mode")
    tap(dial, "reset")
    T.check(SpeedPrefs.isDefault(s) and not text(dial, "reset to the defaults"))
    tap(dial, "edit")
    T.check(not dial.editing and text(dial, "Edit") and not text(dial, "Reset"))
    tap(dial, "chip:1.1×")
    T.check(log.changes[1] == 1.1, "chips set speeds again after Done")
end

do -- Remove and Reset offer Fern's shared Undo when it is installed
    local shown = {}
    package.loaded.kobo_undo = { show = function(spec) shown[#shown + 1] = spec end }
    local s = store()
    local dial = open{ store = s, speed = 1 }
    tap(dial, "edit")
    tap(dial, "chip:1.3×")
    T.check(#shown == 1 and shown[1].text == "Speed removed", "one Undo after a remove")
    T.check(shown[1].above == dial.frame.y, "above the dial, covering no chip")
    shown[1].undo()
    T.check(SpeedPrefs.isDefault(s) and text(dial, "1.3×"), "Undo puts the speed back and the chip shows")
    tap(dial, "chip:0.8×")
    tap(dial, "reset")
    T.check(#shown == 3 and shown[3].text == "Speeds reset" and SpeedPrefs.isDefault(s))
    shown[3].undo()
    T.check(not SpeedPrefs.contains(s, 0.8) and #SpeedPrefs.list(s) == 6, "Undo of a reset puts the edited list back")
    tap(dial, "plus") -- 1.05×, not a quick speed: Add shows again
    tap(dial, "save") -- adding offers no Undo: the chip is the answer
    T.check(#shown == 3 and SpeedPrefs.contains(s, 1.05))
    UI:close(dial)
    shown[2].undo() -- after the dial closed: the list comes back, nothing repaints
    T.check(SpeedPrefs.contains(s, 0.8))
    package.loaded.kobo_undo = nil
end

do -- the list never exceeds 8 through the dial
    local s = store()
    local dial = open{ store = s, speed = 0.5 }
    tap(dial, "save")
    T.check(#SpeedPrefs.list(s) == 8)
    tap(dial, "edit")
    tap(dial, "plus")
    T.check(text(dial, "Quick speeds are full"), "Add is off at 8, one wording in both modes")
    tap(dial, "save")
    T.check(#SpeedPrefs.list(s) == 8)
end

do -- eight chips: "1.25×" keeps clear of the pill's rounded ends
    local s = store()
    SpeedPrefs.add(s, 1.25)
    local dial = open{ store = s, speed = 1 }
    local chip = target(dial, "chip:1.25×").screen
    local label
    for _, part in ipairs(dial.parts) do
        if part.widget and part.widget.text == "1.25×" then label = part.widget end
    end
    T.check(label, "the chip's label")
    local u5 = math.floor(5 * math.min(W, H) / 568 + 0.5)
    T.check(label:getSize().w <= chip.w - 2 * u5, "label within the chip, clear of its ends")
end

do -- time left
    local dial = open{ speed = 1.5, time_left_func = function(speed) return 3 * 3600 / speed, "book" end }
    T.check(text(dial, "2 h left · 3 h at 1×"), "time-left line")
    tap(dial, "minus")
    T.check(text(dial, "2 h 4 min left · 3 h at 1×"), "follows the speed")
    dial = open{ speed = 1.15, time_left_func = function(speed) return 29 * 60 / speed, "chapter" end }
    T.check(text(dial, "25 min left · 29 min at 1×") and not text(dial, "at 1.15×"),
        "the chapter line, without repeating the speed above it")
    dial = open{ speed = 1, time_left_func = function() return 25 * 60, "chapter" end }
    T.check(text(dial, "25 min left") and not text(dial, "at 1×"), "no comparison at 1×")
    dial = open{ speed = 1.2, time_left_func = function() return 25 * 60 end }
    T.check(not text(dial, "left in"), "a length without its scope: no line")
    dial = open{ speed = 1.2, time_left_func = function() return nil end }
    T.check(not text(dial, "left in"), "unknown length: no line")
    dial = open{ speed = 1.2, time_left_func = function() error("no length") end }
    T.check(not text(dial, "left in"), "a failing length: no line")
    T.check(SpeedDial.timeLeftLine(2, function(v) return 600 / v, "chapter" end)
        == "5 min left · 10 min at 1×", "shared line for the panel")
end

do -- setSpeed from outside
    local dial, log = open{ speed = 1 }
    dirty = {}
    dial:setSpeed(1.3)
    T.check(#log.changes == 0 and dial.speed == 1.3 and text(dial, "1.3×") and #dirty == 1)
end

do -- close: ×, outside tap, Back; once; no timers
    local dial, log = open()
    dirty = {}
    tap(dial, "close")
    T.check(dial.closed and log.closed == 1 and closes[#closes] == dial)
    T.check(dirty[#dirty].mode == "flashui" and dirty[#dirty].widget == nil, "regional close refresh")
    T.check(dirty[#dirty].region.y == dial.frame.y)
    dial:onClose(); dial:close()
    T.check(log.closed == 1, "on_close once")
    T.check(dial:onTapDial(nil, { pos = { x = 1, y = 1 } }) == true)

    dial, log = open()
    local n = #closes
    T.check(dial:onTapDial(nil, { pos = { x = 5, y = 200 } }) == true, "outside tap consumed")
    T.check(#closes == n + 1 and log.closed == 1, "outside tap closes")

    dial, log = open()
    T.check(dial.key_events.Close, "Back key bound")
    dial:onClose()
    T.check(log.closed == 1)

    dial, log = open()
    T.check(dial:onHoldDial(nil, { pos = { x = 5, y = 200 } }) == true and not dial.closed,
        "hold outside is taken while the sheet is open, and does not close it")
    T.check(not dial.closed)
    T.check(dial:onHoldDial(nil, { pos = center(target(dial, "edit").screen) }) == true, "hold inside taken")
    T.check(not dial.closed and not dial.editing, "a hold on Edit does nothing")
    dial:close()
    T.check(dial.closed and log.closed == 1)

    T.check(timers == 0, "the sheet never schedules anything")
end

do -- rotation: laid out again for the new screen, above the rebuilt player
    local bar_top = 1500
    local dial, log = open{ bottom = function() return bar_top end }
    T.check(dial.modal and dial.disable_double_tap, "modal, double tap off")
    W, H = 1680, 1264
    bar_top = 1264 - 90
    dirty = {}
    dial:onSetDimensions()
    T.check(not dial.closed and log.closed == 0, "stays open")
    local f = dial.frame
    T.check(f.x == math.floor((W - f.w) / 2), "centered across the landscape screen")
    T.check(f.y + f.h <= bar_top - u(8) and f.y >= 0 and f.x + f.w <= W, "inside the screen, above the player")
    for _, t in ipairs(dial.targets) do
        T.check(t.screen.x >= f.x and t.screen.x + t.screen.w <= f.x + f.w, "targets follow the frame: " .. t.id)
    end
    T.check(#dirty == 1 and dirty[1].widget == "all" and dirty[1].mode == "ui", "one repaint of page and sheet")
    T.check(tap(dial, "plus") and #log.changes == 1, "a tap at the new place works")
    W, H = 1264, 1680
    dial:close()
end

do -- double tap on − / + steps twice; elsewhere it counts once
    local dial, log = open{ speed = 1 }
    local pos = center(target(dial, "plus").screen)
    T.check(dial:onDoubleTapDial(nil, { pos = pos }) == true and dial.speed == 1.1 and #log.changes == 2)
    pos = center(target(dial, "chip:1.5×").screen)
    T.check(dial:onDoubleTapDial(nil, { pos = pos }) == true and dial.speed == 1.5 and #log.changes == 3)
    T.check(dial:onDoubleTapDial(nil, { pos = { x = 5, y = 200 } }) == true and dial.closed, "outside closes")
end

do -- header rule and × chip match the other families
    local dial = open{ speed = 1 }
    local short = math.min(W, H)
    local rule
    for _, part in ipairs(dial.parts) do
        if part.kind == "rect" and part.color == dial.p.head_line then rule = part end
    end
    T.check(rule, "the header rule")
    -- The reader and Home sheets' rule: one unit of their 500-unit base.
    T.check(rule.h == math.max(1, math.floor(short / 500 + 0.5)), "header rule at the sheets' weight")
    T.check(rule.w == dial.width - 2 * dial.border, "full width inside the outline")
    -- The sheets' outline: 1.5 of their units (4 px at 1264 px), never thinner than before (3 px).
    T.check(dial.border == math.floor(1.5 * short / 500 + 0.5) and dial.border >= u(1.5), "the sheets' outline")
    local close = target(dial, "close")
    T.check(close.w == u(52) and close.h == u(52), "the × hit area is unchanged")
end

do -- the scale has no quick-speed marks (maintainer report, Dec 9)
    local dial = open{ speed = 1 }
    for _, part in ipairs(dial.parts) do
        T.check(part.kind ~= "triangle", "no quick-speed triangles on the scale")
    end
end

do -- landscape: fits
    W, H = 1680, 1264
    local dial = open()
    local top = math.floor(43 * 1264 / 420 + 0.5) + u(8)
    T.check(dial.frame.y >= top, "below the status bar")
    T.check(dial.frame.w <= u(534), "same width in landscape")
    W, H = 1264, 1680
end

do -- damaged stored list in the dial
    local dial = open{ store = store{ quick_speeds = "garbage" }, speed = 1 }
    T.check(text(dial, "0.8×") and text(dial, "2×") and text(dial, "Quick speeds"))
end

do -- with Fern's theme: the theme's primary fill, gray text at night
    -- A fresh copy of the dial, loaded beside a stub theme in a temporary
    -- folder.
    local dir = T.folder()
    local function write(name, body)
        local f = assert(io.open(dir .. "/" .. name, "w"))
        f:write(body)
        f:close()
    end
    write("KoboTheme.lua", [[
local state = _G.__speed_dial_theme
local Theme = {}
function Theme.resolved() return state.resolved end
function Theme.primaryFill(accent)
    state.asked = accent
    if state.fail then error("no fill") end
    return state.fill
end
return Theme
]])
    -- An older set of patches beside a newer plugin still has the press module: the dial leaves it alone.
    write("KoboPressFeedback.lua", [[
local M = { attach = function() end, paint = function() end, isDown = function() return false end }
_G.__speed_dial_press = M
return M
]])
    local state = { resolved = {}, fill = { 1, 2, 3 } }
    _G.__speed_dial_theme = state
    package.loaded.kobo_theme = dofile(dir .. "/KoboTheme.lua")
    local BBstub = package.loaded["ffi/blitbuffer"]
    BBstub.isColor8 = function(c) return #c == 1 end
    local stock_paints = 0
    local stock_paint, stock_update = Text.paintTo, Text.updateSize
    Text.paintTo = function() stock_paints = stock_paints + 1 end
    Text.updateSize = function() end
    package.loaded["ui/rendertext"] = { getGlyphByIndex = function() error("no glyphs expected") end }
    local color_enabled = Screen.isColorEnabled
    Screen.isColorEnabled = function() return true end
    local Fresh = S.load("speeddial.lua")
    local function openFresh()
        return Fresh:new{ store = store(), speed = 1.1, on_change = function() end, on_close = function() end }
    end
    local bb = { getWidth = function() return W end, colorblitFromRGB32 = function() end }
    local function paintsStock(dial)
        local w = text(dial, "Quick speeds").widget
        w.use_xtext, w._xshaping = true, {}
        stock_paints = 0
        w:paintTo(bb, 0, 0)
        return stock_paints == 1
    end

    -- D2: the theme's one primary-fill rule, asked with the accent.
    local dial = openFresh()
    T.check(state.asked and state.asked[1] == 0x3c and state.asked[2] == 0x62 and state.asked[3] == 0x52,
        "the theme is asked with the accent")
    local pr = dial.p.raw.primary
    T.check(pr[1] == 1 and pr[2] == 2 and pr[3] == 3, "the dial paints the theme's primary fill")
    T.check(_G.__speed_dial_press == nil, "a touch marks nothing: no press module is loaded")
    -- By day in color the label keeps its colored path.
    T.check(not paintsStock(dial), "colored label text by day")
    dial:close()

    -- The plugin's own rule when the theme's call fails: light accents still darken to 5:1.
    state.fail, state.resolved = true, { accent = { 0xa8, 0xc8, 0x98 } }
    dial = openFresh()
    pr = dial.p.raw.primary
    T.check(pr[1] < 0xa8 and pr[2] < 0xc8 and pr[3] < 0x98, "fallback darkens a light accent")
    dial:close()
    state.fail, state.resolved = nil, {}

    -- Without the theme transform, Night mode falls back to gray text.
    Screen.night_mode = true
    dial = openFresh()
    T.check(paintsStock(dial), "night without kept hues: gray text")
    dial:close()
    -- Night with kept hues: colored text (pre-shifted by the theme).
    state.resolved = { hues = true }
    dial = openFresh()
    T.check(not paintsStock(dial), "night with kept hues: colored text")
    dial:close()

    Screen.night_mode = nil
    Screen.isColorEnabled = color_enabled
    Text.paintTo, Text.updateSize = stock_paint, stock_update
    BBstub.isColor8 = nil
    package.loaded["ui/rendertext"] = nil
    package.loaded.kobo_theme = nil
    _G.__speed_dial_theme = nil
end

T.finish()
