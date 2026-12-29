local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local Network = require("ui/network/manager")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local bit = require("bit")
local ffi = require("ffi")
local logger = require("logger")
local _ = require("gettext")

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Press = dofile(directory .. "KoboPressFeedback.lua")
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")
-- The painted battery is optional. If its file fails to load, or a mark
-- cannot be made, the bar shows the plain percentage instead.
local battery_loaded, Battery = pcall(dofile, directory .. "KoboBatteryIcon.lua")
if not battery_loaded or type(Battery) ~= "table" or type(Battery.new) ~= "function" then Battery = nil end
local Screen = Device.screen

-- On the Libra Colour, finish the preceding display update before a
-- status-driven repaint. A narrow refresh can overlap a popup or Home paint.
local function finishScreenUpdate()
    if Device.model == "Kobo_monza" and Screen.isColorEnabled and Screen:isColorEnabled()
            and UIManager.waitForVSync then
        UIManager:waitForVSync()
    end
end

-- The status bar's refresh on Home. The Kobo dithers the Home background again in the area of every update that asks
-- for dithering. The background's dots move beside whatever changed there and show as streaks, most of all when the
-- time also shifts sideways. So the status bar's own updates on Home in Light mode go out without dithering: the
-- clock and every other mark.
-- It keeps the color strength KOReader gives dithered updates, because without it the area turns visibly lighter
-- or darker. A Bluetooth update shared with ribbons keeps their dithering but uses the same partial UI update.
-- KOReader sends a dithered "partial" as GLRC16 in full mode, which darkened the whole rectangle on film.
-- Its former switch is gone, and a value saved for it goes at the next start.
if G_reader_settings:readSetting("fern_clock_calm_trial") ~= nil then
    G_reader_settings:delSetting("fern_clock_calm_trial")
end
local calm_updates = {} -- the status bar's own updates waiting in KOReader's queue: by their place, the repaint
local calm_repaint -- stands for the next repaint, once an update waits for it
local calm_ended -- KOReader's code did not do what this expects: its own refresh until the next start
local hooks = {} -- temporary replacements for KOReader’s UI and color refreshes
local function place(x, y, w, h) return table.concat({ x, y, w, h }, ",") end

local function takeSquare(bb, x, y, box, square)
    square = square or Blitbuffer.new(box.w, box.h, bb:getType())
    square:setInverse(bb:getInverse())
    square:blitFrom(bb, 0, 0, x + box.x, y + box.y, box.w, box.h)
    return square
end

-- Compare only a clock or Bluetooth rectangle, once the final picture is on the framebuffer.
-- Work in screen coordinates before KOReader rounds out to 16 pixels and applies rotation.
local function changedInk(before, bb, x, y, w, h)
    local left, top, right, bottom = w, h, -1, -1
    for row = 0, h - 1 do
        for col = 0, w - 1 do
            if before:getPixel(col, row) ~= bb:getPixel(x + col, y + row) then
                left, right = math.min(left, col), math.max(right, col)
                top, bottom = math.min(top, row), row
            end
        end
    end
    if right < 0 then return x, y, w, h end
    return x + left, y + top, right - left + 1, bottom - top + 1
end

-- After a repaint: what was asked for since then still waits for its own. Without a repaint: nothing waits any more.
local function endCalmUpdates(repaint)
    for at, waits_for in pairs(calm_updates) do
        if not repaint or waits_for.repaint == repaint then
            if waits_for.before then waits_for.before:free() end
            calm_updates[at] = nil
        end
    end
    if next(calm_updates) then return end
    for method, hook in pairs(hooks) do
        if rawget(Screen, method) == hook.send then
            Screen[method], hooks[method] = hook.previous, nil
        end
    end
end

-- Home queues its usual dithered partial refresh. Only switch to AUTO here, after
-- KOReader has merged rectangles. A larger update keeps Home's GLRC16 and strong color.
local function takeRefresh(method)
    local stock = Screen[method]
    local ui = hooks.refreshUIImp and hooks.refreshUIImp.stock or Screen.refreshUIImp
    local hook = { previous = rawget(Screen, method), stock = stock }
    function hook.send(fb, x, y, w, h, dither)
        local at = place(x, y, w, h)
        local update = calm_updates[at]
        if not (dither and update and update.method == method) then return stock(fb, x, y, w, h, dither) end
        calm_updates[at] = nil
        -- KOReader ties the color strength to dithering and to its color waveforms. For this one update it
        -- sees a color waveform at the first question, which only decides the color strength.
        -- The later ones decide Night mode and flashing and get the true answer.
        local asked = false
        local calm_fb = setmetatable({
            device = update.ribbons and fb.device
                or setmetatable({ canHWDither = function() return false end }, { __index = fb.device }),
            _isKaleidoWaveFormMode = function(_, waveform)
                if not asked then
                    asked = true
                    return true
                end
                return fb:_isKaleidoWaveFormMode(waveform)
            end,
        }, { __index = fb, __newindex = fb })
        local data = fb.update_data
        local flags, marker = data.flags, fb.marker
        local ok, err = pcall(function()
            -- Keep the original coordinates for stock if comparison or submission fails.
            if update.before and x + w <= fb.bb:getWidth() and y + h <= fb.bb:getHeight() then
                local left, top, width, height = changedInk(update.before, fb.bb, x, y, w, h)
                return ui(calm_fb, left, top, width, height, dither)
            end
            return ui(calm_fb, x, y, w, h, dither)
        end)
        if update.before then update.before:free() end
        local sent = fb.marker ~= marker -- each update KOReader sends takes a new marker
        local expected = ok and sent and data.update_mode == 0 and (update.ribbons
            and bit.band(data.flags, fb.CFA_PROCESSING_FLAG) ~= 0 and data.dither_mode ~= 0
            or not update.ribbons and data.flags == fb.CFA_PROCESSING_FLAG and data.dither_mode == 0)
        data.flags = flags -- the next update has the color strength it would have had
        if expected then return end
        calm_ended = true
        endCalmUpdates()
        logger.warn("Status bar: KOReader's own refresh until restart:", ok and "an unexpected update" or err)
        if not sent then return stock(fb, x, y, w, h, dither) end
    end
    hooks[method], Screen[method] = hook, hook.send
end

-- Before each update the status bar asks for.
local function calmUpdate(bar, region, trim, color)
    if bar.reader or Screen.night_mode then return end
    if calm_ended or Device.model ~= "Kobo_monza" or type(Screen.refreshUIImp) ~= "function"
            or type(Screen._isKaleidoWaveFormMode) ~= "function" or not Screen.update_data
            or (Screen.CFA_PROCESSING_FLAG or 0) == 0 or not Screen:isColorEnabled() then
        return
    end
    local method = color and "refreshPartialImp" or "refreshUIImp"
    if type(Screen[method]) ~= "function" then return end
    local at = place(region.x, region.y, region.w, region.h)
    local update = calm_updates[at] or {}
    if trim and not update.before then
        local ok, before = pcall(function()
            if region.x >= 0 and region.y >= 0 and region.x + region.w <= Screen.bb:getWidth()
                    and region.y + region.h <= Screen.bb:getHeight() then
                return takeSquare(Screen.bb, 0, 0, region)
            end
        end)
        if not ok or not before then return end
        update.before = before
    end
    if not hooks[method] then takeRefresh(method) end
    -- KOReader calls this function in the repaint that sends the waiting updates, so the next tick comes after it.
    -- A task that was due earlier runs before that tick and can ask for an update of the repaint after this one.
    if not calm_repaint then
        local repaint = {}
        calm_repaint = repaint
        UIManager:setDirty(nil, function()
            calm_repaint = nil
            UIManager:nextTick(endCalmUpdates, repaint)
        end)
    end
    update.repaint, update.method, update.ribbons = calm_repaint, method, color == "ribbons"
    calm_updates[at] = update
end

local StatusBar = InputContainer:extend{}
local wifi_icons = { connected = "wifi", joining = "wifi-idle", idle = "wifi-idle", off = "wifi-off" }
local bluetooth_icons = { ready = "bluetooth", linked = "bluetooth", connected = "bluetooth",
    routing = "bluetooth-idle", idle = "bluetooth-idle", off = "bluetooth-off", unavailable = "bluetooth-off" }
local BACK, BATTERY, WIFI, BLUETOOTH, CLOCK, SCREEN, ROTATION, SEARCH, SIGN = 1, 2, 3, 4, 5, 6, 7, 8, 9
local icon_bounds = {}

-- A transient status icon has one fixed position beside the clock. Start its
-- timer on the first visible paint. A pending USB sharing prompt occupies the
-- same position when there is no transient notice.
local SIGN_SECONDS = 5
local signGlyph -- defined below, with the sign's font size
-- While a Sync the reader asked for works, its sign turns: four pictures, each 45° further, after which the two
-- arrows look the same again. The time is what the screen needs for one of them, so that two never overlap.
local TURN_SECONDS, TURN_STEPS = 0.4, 4
local Sign = package.loaded.kobo_status_sign
if not Sign then
    Sign = { bars = setmetatable({}, { __mode = "k" }) }
    Sign.kinds = {
        sync = { glyph = "book-action-sync", text = _("Synced") },
        ["sync-failed"] = { glyph = "sync-warning", text = _("Sync failed"), seconds = 10 },
        download = { glyph = "book-action-download", text = _("Downloaded") },
        timer = { glyph = "menu/timer", text = _("Timer ended") },
        ["ssh-on"] = { glyph = "ssh-terminal", text = _("SSH on") },
    }
    local function notify()
        for bar in pairs(Sign.bars) do
            if bar.signChanged then bar:signChanged() end
        end
    end
    function Sign.show(spec)
        spec = spec or {}
        local kind = Sign.kinds[spec.kind] or {}
        local text = spec.text or kind.text
        if not text then return end
        local sign = { kind = spec.kind, glyph = spec.glyph or kind.glyph, badge = spec.badge or kind.badge,
            text = text, detail = spec.detail, on_tap = spec.on_tap, seconds = kind.seconds or SIGN_SECONDS }
        if spec.persistent then
            Sign.persistent = sign
        else
            if Sign.current and Sign.current.expire then UIManager:unschedule(Sign.current.expire) end
            Sign.current = sign
        end
        notify()
    end
    function Sign.clear(kind)
        if kind and Sign.persistent and Sign.persistent.kind == kind then
            Sign.persistent = nil
            notify()
        elseif Sign.current and (kind == nil or Sign.current.kind == kind) then
            if Sign.current.expire then UIManager:unschedule(Sign.current.expire) end
            Sign.current = nil
            notify()
        end
    end
    -- The sync sign turns from here on, its first picture on the way to the screen before this returns. A notice
    -- that comes meanwhile shows for its time. working: says whether Sync still works, asked before each picture.
    -- Without it the turning ends. quiet: and nothing is painted, because Home is leaving the screen.
    function Sign.turn(working, quiet, reader)
        local key = reader and "book_turn" or "turning"
        if working and Sign[key] then
            Sign[key].working = working
        elseif working then
            local bar
            for candidate in pairs(Sign.bars) do
                if candidate.startTurn and (not not candidate.reader) == (not not reader) and candidate:isShown() then bar = candidate end
            end
            local before = bar and bar:picture()
            if Sign.current and Sign.current.expire then UIManager:unschedule(Sign.current.expire) end
            Sign.current = nil
            local kind = Sign.kinds.sync
            Sign[key] = { kind = "sync", glyph = kind.glyph, text = kind.text, working = working }
            if bar then bar:startTurn(before) end
        elseif Sign[key] then
            Sign[key] = nil
            for bar in pairs(Sign.bars) do
                if bar.endTurn and (not not bar.reader) == (not not reader) then bar:endTurn(quiet) end
            end
        end
    end
    -- Sync now owns its own lifetime. A result from an earlier book
    -- cannot stop a new request, or a catalog refresh on Home.
    function Sign.turnBook(working)
        local function current() return working() end
        Sign.turn(current, false, true)
        return function()
            if Sign.book_turn and Sign.book_turn.working == current then Sign.turn(nil, false, true) end
        end
    end
    package.loaded.kobo_status_sign = Sign
end
StatusBar.Sign = Sign

local function activeTurn(bar)
    if bar.reader then return Sign.book_turn end
    return Sign.turning
end

function Sign.canShow()
    if not UIManager.getTopmostVisibleWidget then return false end
    local top = UIManager:getTopmostVisibleWidget()
    if not top then return false end
    for bar in pairs(Sign.bars) do
        -- The turning sync sign would hide a lasting one until the Sync ends.
        if bar:isShown() and not bar.date_sign and not activeTurn(bar) and (bar.sign_room or 0) > 0 then
            local panel = bar.host._kobo_panel
            -- The Home menu forwards header taps to the underlying bar.
            if top == bar.show_parent or (panel and panel.forward_outside and top == panel.show_parent) then
                return true
            end
        end
    end
    return false
end

local observed = {}

local function observe(source, methods, bar)
    local watch = observed[source]
    if not watch then
        watch = { bars = {}, methods = {} }
        observed[source] = watch
        for _, method in ipairs(methods) do
            local original = source[method]
            if type(original) == "function" then
                local function changed(...)
                    for listener in pairs(watch.bars) do
                        listener:radioChanged(source, method)
                    end
                    return ...
                end
                local function wrapper(instance, ...)
                    return changed(original(instance, ...))
                end
                watch.methods[method] = { original = rawget(source, method), wrapper = wrapper }
                source[method] = wrapper
            end
        end
    end
    watch.bars[bar] = true
end

local function unobserve(source, bar)
    local watch = observed[source]
    if not watch then return end
    watch.bars[bar] = nil
    if next(watch.bars) then return end
    for method, hook in pairs(watch.methods) do
        if source[method] == hook.wrapper then source[method] = hook.original end
    end
    observed[source] = nil
end

function StatusBar.pixels(units)
    return math.floor(units * math.min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5)
end

function StatusBar.height()
    return StatusBar.pixels(39)
end

local function referencePixels(n)
    return StatusBar.pixels(n * 420 / 1264)
end

function StatusBar.iconSize()
    return referencePixels(59)
end

-- The folder panel has its own divider.
function StatusBar.paintDivider(bb, x, y, width, height)
    local line = math.max(1, StatusBar.pixels(1))
    if not Theme.paintBarLine(bb, x, y + height - line, width, line) then
        bb:paintRect(x, y + height - line, width, line, Blitbuffer.COLOR_GRAY)
    end
end

local function rotationLocked()
    return G_reader_settings:isTrue("input_lock_gsensor") or G_reader_settings:isTrue("input_ignore_gsensor")
end

local function toggleRotation()
    if not Device:hasGSensor() then return end
    if G_reader_settings:isTrue("input_ignore_gsensor") then
        UIManager:broadcastEvent(Event:new("ToggleGSensor"))
        if G_reader_settings:isTrue("input_lock_gsensor") then
            UIManager:broadcastEvent(Event:new("LockGSensor"))
        end
    else
        UIManager:broadcastEvent(Event:new("LockGSensor"))
    end
    G_reader_settings:flush()
end

local inkBounds = Press.inkBounds

local function setIcon(slot, name)
    if slot.icon_name == name then return false end
    if slot.icon then slot.icon:free() end
    slot.icon_name = name
    local size = slot.icon_size
    slot.icon = IconWidget:new{icon = "lucide-fine/" .. name, width = size, height = size, alpha = true}
    local key = name .. ":" .. size
    if not icon_bounds[key] then icon_bounds[key] = inkBounds(slot.icon) end
    slot.icon_ink = icon_bounds[key]
    return true
end

local function setLabel(slot, text, max_width, size)
    if slot.label and slot.label.text == text then return false end
    if slot.label then slot.label:free() end
    local font_size = size or 17
    repeat
        local label = TextWidget:new{
            text = text, face = Font:getFace("cfont", font_size), padding = 0,
            max_width = font_size == 8 and max_width or nil,
        }
        if label:getSize().w <= max_width then
            slot.label = label
            slot.label_ink = inkBounds(label)
            break
        end
        label:free()
        font_size = font_size - 1
    until false
    return true
end

local function clockText(text, font, size, limit, bold)
    local scale = Screen:scaleBySize(1000) / 1000
    for font_size = size, 8, -1 do
        local widget = TextWidget:new{
            text = text, padding = 0, bold = bold,
            face = Font:getFace(font, (font_size - 0.5) / scale),
            max_width = font_size == 8 and limit or nil,
        }
        if widget:getSize().w <= limit or font_size == 8 then return widget end
        widget:free()
    end
end

local function setClock(slot, time, show_period)
    if slot.time == time and slot.show_period == show_period then return false end
    if slot.label then slot.label:free() end
    if slot.period then slot.period:free() end
    local digits, period
    if show_period then digits, period = time:match("^%s*(%d%d?[:%.]%d%d)(%D.*)$") end
    if period then period = period:gsub("^%s+", "") end
    -- Keep prefix-based and other localized time formats whole.
    local width = show_period and not period and 210 or 168
    local label = clockText(digits or time, "noto/NotoSerif-Bold.ttf", referencePixels(53),
        referencePixels(width), true)
    local suffix
    if period then
        suffix = clockText(period, "cfont", referencePixels(37), referencePixels(65))
        slot.period_y = label:getBaseline() - suffix:getBaseline()
        slot.period_ink = inkBounds(suffix, 255, math.ceil(suffix:getSize().h / 2))
    else
        slot.period_ink = nil
    end
    slot.label, slot.period, slot.label_ink = label, suffix, inkBounds(label)
    slot.refresh_ink = inkBounds(label, 255, math.ceil(label:getSize().h / 2))
    slot.period_text = period

    slot.time, slot.show_period = time, show_period
    return true
end

local function union(a, b)
    if not a then return b end
    if not b then return a end
    local x, y = math.min(a.x, b.x), math.min(a.y, b.y)
    return { x = x, y = y, w = math.max(a.x + a.w, b.x + b.w) - x,
        h = math.max(a.y + a.h, b.y + b.h) - y }
end

function StatusBar:layout(changed)
    local slots = self.slots
    -- Measure the approved centers from the nearer edge. Landscape gains space
    -- beside the clock. A change of radio state never moves a neighbor.
    local px = self.pixels
    local reference = referencePixels
    local centers = {
        reference(68), reference(self.reader and 231 or 110), reference(self.reader and 365 or 266),
        reference(self.reader and 456 or 378), math.floor(self.width / 2),
        self.width - reference(378), self.width - reference(244), self.width - reference(110),
    }
    local function center(slot, x)
        local ink = slot.icon_ink or slot.label_ink
        local start = math.floor(x - (ink.left + ink.right) / 2)
        if slot.icon then slot.icon_x = start else slot.label_x = start end
    end
    for i = self.first_slot, SEARCH do center(slots[i], centers[i]) end
    local sign = slots[SIGN]
    local clock = slots[CLOCK]
    local middle = centers[CLOCK]
    local clock_left = math.max(middle - reference(124), centers[BLUETOOTH] + px(18))
    local clock_end = middle + reference(124)
    local screen_start = centers[SCREEN] - px(11)
    local sign_from, sign_to = clock_end + px(0.5), screen_start - px(0.5)
    local clock_center = middle - reference(5)
    local top, bottom = clock.refresh_ink.top, clock.refresh_ink.bottom
    if clock.period then
        -- Home's tabular digits stay put when the last digit has a different right bearing.
        local right = not self.reader and Device.model == "Kobo_monza" and not Screen.night_mode and Screen:isColorEnabled()
            and clock.label:getSize().w or clock.label_ink.right
        clock.label_x = clock_center + reference(34) - right
        clock.period_x = clock_center + reference(46)
        top = math.min(top, clock.period_y + clock.period_ink.top)
        bottom = math.max(bottom, clock.period_y + clock.period_ink.bottom)
    else
        center(clock, clock_center)
    end
    clock.label_y = math.floor((self.dimen.h - top - bottom) / 2)
    local previous_ink, refresh_ink = clock.ink_region, clock.refresh_ink
    clock.ink_region = { x = clock.label_x + refresh_ink.left, y = clock.label_y + refresh_ink.top,
        w = refresh_ink.right - refresh_ink.left, h = refresh_ink.bottom - refresh_ink.top }
    local clock_redraw = changed and changed[CLOCK] and union(previous_ink, clock.ink_region)
    local old_period, old_period_ink = clock.drawn_period, clock.period_region
    local period_ink = clock.period_ink
    clock.drawn_period = clock.period_text
    clock.period_region = period_ink and {
        x = clock.period_x + period_ink.left, y = clock.label_y + clock.period_y + period_ink.top,
        w = period_ink.right - period_ink.left, h = period_ink.bottom - period_ink.top,
    }
    local period_moved = old_period_ink and clock.period_region and old_period_ink.y ~= clock.period_region.y
    local period_redraw = changed and (old_period ~= clock.period_text or period_moved)
        and union(old_period_ink, clock.period_region)
    self.sign_room = math.max(0, sign_to - sign_from)
    -- A sign made before the first layout (or before a rotation) is sized
    -- again for the room it really has.
    if sign.key and sign.built_room ~= self.sign_room then
        sign.key = nil
        self:updateSign(changed or {})
    end
    sign.icon_x, sign.label_x = nil, nil
    local previous_sign, sign_edge = sign.ink_region, clock_end
    sign.ink_region, sign.turn_box = nil, nil
    if sign.icon and not sign.label then
        local ink = sign.icon_ink
        local time_ink = clock.period_region or clock.ink_region
        sign.icon_x = math.max(
            middle + reference(138) - math.floor((ink.left + ink.right + 1) / 2),
            time_ink.x + time_ink.w + reference(3))
        sign_edge = math.min(clock_end, sign.icon_x)
        local pad = px(2)
        sign.ink_region = { x = sign.icon_x,
            y = math.floor((self.dimen.h - sign.icon_size) / 2) - pad,
            w = sign.icon_size + pad, h = sign.icon_size + 2 * pad }
        if sign.sign.working then
            -- Turned, the arrow tips reach a little further on every side.
            local tips = reference(3)
            local side = sign.icon_size + 2 * tips
            sign.turn_box = { x = sign.icon_x - tips, y = math.floor((self.dimen.h - sign.icon_size) / 2) - tips,
                w = side, h = side }
            sign.ink_region = union(sign.ink_region, sign.turn_box)
        end
    elseif sign.stacked and sign.icon and sign.label then
        local middle = math.floor((sign_from + sign_to) / 2)
        sign.icon_x = middle - math.floor(sign.icon_size / 2)
        sign.label_x = middle - math.floor((sign.label_ink.left + sign.label_ink.right) / 2)
    else
        if sign.icon then sign.icon_x = sign_from end
        if sign.label then
            sign.label_x = sign_from + (sign.icon and sign.icon_size + px(4) or 0) - sign.label_ink.left
        end
    end

    -- Touch edges split the space between neighboring marks. Leave blank space
    -- around the centered clock so taps there cannot trigger the radio or screen.
    local function midpoint(a, b) return math.floor((a + b) / 2) end
    -- Slots redrawn by this layout that touch join one rectangle: one "ui"
    -- refresh, never two side by side (the clock and the sign on the tick).
    -- Slots apart (the battery and the clock) keep their own rectangles, so
    -- no refresh spans the marks between them (Wi-Fi, Bluetooth).
    local spans = {}
    local function region(i, from, to)
        local slot = slots[i]
        local previous = slot.region
        local moved = previous.x ~= from or previous.w ~= to - from
            or i == SIGN and previous_sign and sign.ink_region and previous_sign.x ~= sign.ink_region.x
        local redraw = changed and (changed[i] or moved)
        if i ~= CLOCK and redraw and (previous.w > 0 or to > from) then
            local x = math.min(previous.x, from)
            local rect = { x = x, y = 0, w = math.max(previous.x + previous.w, to) - x, h = previous.h }
            if i == SIGN and (not sign.label) and not sign.was_text then
                rect = union(previous_sign, sign.ink_region) or rect
            end
            spans[#spans + 1] = rect
        end
        previous.x, previous.w = from, to - from
    end
    local edge = 0
    for i = self.first_slot, BLUETOOTH do
        local ending = i == BLUETOOTH and centers[i] + px(18) or midpoint(centers[i], centers[i + 1])
        -- The battery indicator is twice as wide as the neighboring icons.
        if i == BACK then ending = ending - px(5) end
        if i == BATTERY then ending = ending + px(5) end
        region(i, edge, ending)
        edge = ending
    end
    region(CLOCK, clock_left, sign_edge)
    -- An empty sign has no touch area.
    region(SIGN, sign_edge, (sign.icon or sign.label) and screen_start or sign_edge)
    sign.was_text = sign.label ~= nil
    if clock_redraw then spans[#spans + 1] = clock_redraw end
    if period_redraw then spans[#spans + 1] = period_redraw end
    edge = screen_start
    for i = SCREEN, SEARCH do
        local ending = i == SEARCH and self.width or midpoint(centers[i], centers[i + 1])
        region(i, edge, ending)
        edge = ending
    end
    -- Save battery under a full-screen list. KOReader skips this paint but
    -- would still refresh the screen. Keep the layout ready for its return.
    if #spans > 0 and not self.reader and UIManager.topdown_widgets_iter then
        for window in UIManager:topdown_widgets_iter() do
            if window == self.show_parent then break end
            if window.covers_fullscreen and not window.invisible then return end
        end
    end
    table.sort(spans, function(a, b) return a.x < b.x end)
    local merged = {}
    for _, span in ipairs(spans) do
        local last = merged[#merged]
        if last and span.x <= last.x + last.w + 1 then
            merged[#merged] = union(last, span)
        else
            merged[#merged + 1] = span
        end
    end
    if #merged > 0 then finishScreenUpdate() end
    local progress = not self.reader and package.loaded.fern_home_progress
    local bluetooth = slots[BLUETOOTH].region
    for _, span in ipairs(merged) do
        local region = Geom:new{
            x = self.dimen.x + span.x, y = self.dimen.y + span.y, w = span.w, h = span.h,
        }
        local is_bluetooth = changed and changed[BLUETOOTH] and #merged == 1
            and span.x == bluetooth.x and span.y == 0 and span.w == bluetooth.w and span.h == bluetooth.h
        if is_bluetooth and progress and progress.queueHomeColorRefresh
                and progress.queueHomeColorRefresh(self.host.file_chooser, self.show_parent, function() return region end,
                    function(combined)
                        if combined.h > region.h or combined.w > region.w then
                            calmUpdate(self, combined, false, "ribbons")
                        end
                    end) then
            -- During paint the old pixels may already be gone from the framebuffer.
            calmUpdate(self, region, not changed.painting, "bluetooth")
            return
        end
        calmUpdate(self, region, span == clock_redraw)
        UIManager:setDirty(self.show_parent, "ui", region)
    end
end

function StatusBar:init()
    self.dimen = Geom:new{w = self.width, h = self.height()}
    self.power = Device:getPowerDevice()
    self.first_slot = self.reader and BACK or BATTERY
    self.slots = {}
    for i = BACK, SIGN do
        self.slots[i] = {
            region = Geom:new{x = 0, y = 0, w = 0, h = self.dimen.h - 1},
            icon_size = i == BATTERY and self.pixels(18) or i == SIGN and referencePixels(41) or self.iconSize(),
        }
    end
    -- The battery is painted at its slot size with the percentage inside
    -- (KoboBatteryIcon.lua). Its width is fixed, so a new level never moves
    -- the radio marks. It stays within the 62 units the icon and label used.
    local battery_slot = self.slots[BATTERY]
    local made, mark = pcall(function() return Battery:new{height = battery_slot.icon_size} end)
    if made and type(mark) == "table" and mark.width then
        battery_slot.icon = mark
        battery_slot.icon_ink = {left = 0, right = mark.width}
    end
    self.ges_events = {
        StatusTap = {GestureRange:new{ges = "tap", range = self.dimen}},
        StatusHold = {GestureRange:new{ges = "hold", range = self.dimen}},
    }
    local function open(action)
        self.popups.open(action, self.host, function()
            if action == "screen" then
                if self:isShown() then self:refresh(true) end
            else
                self:radioChanged()
            end
        end)
    end
    local actions = {
        self.back,
        function()
            -- Only this slot opens the summary. Settings still opens the table directly.
            if self.power.batt_capacity_file and self.power.is_charging_file then
                local ok, window = pcall(function()
                    local B = package.loaded.fern_battery_window or dofile(directory .. "FernBatteryWindow.lua")
                    return B.open(self.host, self.power)
                end)
                if ok and window then return end
            end
            self.host:handleEvent(Event:new("ShowBatteryStatistics"))
        end,
        function() open("wifi") end, function() open("bluetooth") end,
        function()
            if not self:isShown() or self.clock_popup then return end
            -- The calendar is optional. Keep the date sign on partial installs.
            local ok, popup = pcall(function()
                local Clock = dofile(directory .. "KoboClockPopup.lua")
                return Clock.open(self.dimen.y + self.dimen.h, function() self.clock_popup = nil end)
            end)
            if ok and popup then
                self.clock_popup = popup
                return
            end
            self.date_sign = { text = datetime.secondsToDate(nil, false) }
            self:signChanged()
        end,
        function() open("screen") end,
        function()
            toggleRotation()
            if self:isShown() then self:refresh(true) end
        end,
        self.search,
        function()
            if self.date_sign then
                self.date_sign = nil
                self:signChanged()
                return
            end
            local sign = Sign.current or Sign.persistent -- also while the turning sync sign covers that one
            if not sign then return end
            if sign == Sign.current then Sign.clear() end
            if sign.on_tap then
                sign.on_tap()
            elseif sign.detail then
                local ok = pcall(function()
                    local W = package.loaded.fern_window or dofile(directory .. "FernWindow.lua")
                    local sync = sign.kind == "sync-failed" or sign.kind == "sync"
                    W.notice{ title = sync and _("Storyteller") or sign.text,
                        icon = sign.kind == "sync-failed" and "book-action-warning" or nil,
                        text = sign.detail, cancel = { label = _("Close") } }
                end)
                if not ok then UIManager:show(require("ui/widget/infomessage"):new{ text = sign.detail }) end
            end
        end,
    }
    for i, action in ipairs(actions) do self.slots[i].action = action end
    Sign.bars[self] = true
    setIcon(self.slots[SEARCH], "fern-search")
    if self.reader then setIcon(self.slots[BACK], "home") end
    self.home_expire = function() self:liftHome() end
    self.turn_next = function() self:turnNext() end
    self.poll = function()
        self.scheduled = false
        if self:isShown() then
            self:refresh(true, true)
            self:schedule()
        elseif not self.suspended then
            self:stop()
        end
    end
    -- The Kobo can report the old charging state for a few seconds after a
    -- plug or unplug event: read the battery again shortly after.
    self.charge_recheck = function()
        self.charge_rechecks = (self.charge_rechecks or 1) - 1
        if self:isShown() and not self.suspended then
            if self.power.invalidateCapacityCache then self.power:invalidateCapacityCache() end
            self:refresh(true)
            -- Reuse the existing delayed plug checks if the window is open.
            local popup = package.loaded.fern_battery_window
            if popup and popup.update then popup.update() end
            if self.charge_rechecks > 0 then UIManager:scheduleIn(4, self.charge_recheck) end
        end
    end
    self.radio_update = function()
        local known
        if self:isShown() then
            if self.resuming then
                self:syncBluetooth()
                if self.bluetooth and self.bluetooth.clearAudioDeviceCache then
                    self.bluetooth:clearAudioDeviceCache()
                end
                known = self.popups.status(self.host, true)
                self:refresh(true, false, known)
            else
                self:refreshRadios(true)
            end
        end
        self.radio_pending, self.resuming = known ~= nil, false
        -- After a wake the picture comes first, then the question. This is a task itself: one planned
        -- with nextTick from here can still run before the picture.
        if known then UIManager:scheduleIn(0.001, self.radio_update) end
    end
end

function StatusBar:isShown()
    return self.active and not self.suspended and UIManager:isWidgetShown(self.show_parent)
        and (not self.is_current or self.is_current())
end

function StatusBar:radioChanged(source, method)
    -- The installed reconnect clears the cache after dropping its request.
    -- Other cache clears (such as playback probes) need no Status Bar read.
    if method == "clearAudioDeviceCache" and self.bluetooth_request == source._restore_request then return end
    if not self.radio_pending and self:isShown() then
        self.radio_pending = true
        -- Stock broadcasts Connecting before setting pending_connection, and
        -- Connected before clearing it. The plugin also has completion callbacks.
        UIManager:nextTick(self.radio_update)
    end
end

function StatusBar:syncBluetooth()
    local plugin = self.host.audiobook
    local bt = plugin and plugin.bt_manager
    if self.bluetooth == bt then return end
    unobserve(self.bluetooth, self)
    self.bluetooth = bt
    if bt and bt.restoreReadAlongBluetooth and bt.clearAudioDeviceCache then
        bt:clearAudioDeviceCache()
        observe(bt, {"restoreReadAlongBluetooth", "clearAudioDeviceCache"}, self)
    end
    return true
end

function StatusBar:schedule()
    if not self.scheduled and not self.suspended then
        UIManager:scheduleIn(60 - tonumber(os.date("%S")), self.poll)
        self.scheduled = true
    end
end

function StatusBar:cancelUpdates()
    UIManager:unschedule(self.poll)
    UIManager:unschedule(self.radio_update)
    UIManager:unschedule(self.charge_recheck)
    UIManager:unschedule(self.turn_next)
    self.scheduled = false
    self.radio_pending, self.resuming = false, false
end

function StatusBar:stop()
    if self.clock_popup then self.clock_popup:handOff() end
    Sign.bars[self] = nil
    self.active, self.suspended = false, false
    self:cancelUpdates()
    self:freeTurn()
    -- The window goes, and what takes its place is drawn over the mark.
    self.home_pressed = nil
    UIManager:unschedule(self.home_expire)
    unobserve(Network, self)
    unobserve(self.network_picker, self)
    unobserve(self.bluetooth, self)
    self.bluetooth, self.bluetooth_request = nil, nil
end

-- states: the marks as last seen, for a picture that doesn't wait. Without them the radios are asked, which
-- starts a few programs and holds up the picture.
function StatusBar:updateRadios(changed, states)
    self.bluetooth_request = self.bluetooth and self.bluetooth._restore_request
    states = states or self.popups.status(self.host) or {}
    local wifi = Network.pending_connectivity_check and "joining" or states.wifi
    changed[WIFI] = setIcon(self.slots[WIFI], wifi_icons[wifi] or "wifi-off")
    local slot = self.slots[BLUETOOTH]
    local linked = states.bluetooth == "ready" or states.bluetooth == "linked" or states.bluetooth == "connected"
    changed[BLUETOOTH] = setIcon(slot, bluetooth_icons[states.bluetooth] or "bluetooth-off") or slot.linked ~= linked
    slot.linked = linked
end

function StatusBar:refreshRadios(dirty, painting)
    local changed = { painting = painting }
    self:updateRadios(changed)
    if changed[WIFI] or changed[BLUETOOTH] then self:layout(dirty and changed) end
end

-- The date fallback is a clock action. Timed notices expire independently.
function StatusBar:updateSign(changed, ticking)
    if ticking then self.date_sign = nil end
    local sign = self.date_sign or Sign.current or activeTurn(self) or Sign.persistent
    local slot = self.slots[SIGN]
    local key = sign and ((sign.glyph or "") .. "\0" .. (sign.badge or "") .. "\0" .. sign.text) or false
    if slot.key == key and slot.sign == sign then return false end
    slot.key, slot.sign = key, sign
    self:freeTurn()
    if slot.icon then slot.icon:free() end
    if slot.badge then slot.badge:free() end
    if slot.label then slot.label:free() end
    slot.icon, slot.icon_ink, slot.label, slot.label_ink, slot.icon_name, slot.badge = nil, nil, nil, nil, nil, nil
    if sign then
        if sign.glyph then
            local size = slot.icon_size
            slot.icon = IconWidget:new{ file = signGlyph(sign.glyph), width = size, height = size, alpha = true }
            if sign.badge then
                slot.badge_size = math.floor(size * 0.6)
                slot.badge = IconWidget:new{ file = signGlyph(sign.badge), width = slot.badge_size,
                    height = slot.badge_size, alpha = true }
            end
            local bounds_key = sign.glyph .. ":sign:" .. size
            if not icon_bounds[bounds_key] then icon_bounds[bounds_key] = inkBounds(slot.icon) end
            slot.icon_ink = icon_bounds[bounds_key]
        end
        slot.built_room = self.sign_room
        -- Keep the glyph and the word legible in the narrower portrait gap.
        local room = self.sign_room or self.pixels(60)
        if not sign.glyph and room > 0 then setLabel(slot, sign.text, room, self:signFontSize(room)) end
    end
    changed[SIGN] = true
    return true
end

-- Every event's word at one size: the largest, up to 15, at which each
-- event's default word fits beside its glyph, never under 10 (about 21 px:
-- LT2's 20 px floor). A longer custom word shrinks on its own (setLabel).
local sign_font = {}
-- The sign's glyph file: a status-popup glyph, or "menu/<name>" for a row glyph.
signGlyph = function(name)
    local row = name:match("^menu/(.+)$")
    if row then return directory .. "kobo-menu-icons/ink/" .. row .. ".svg" end
    return directory .. "kobo-popup-icons/" .. name .. ".svg"
end
function StatusBar:signFontSize(room)
    if sign_font[room] then return sign_font[room] end
    local size = 15
    while size > 10 do
        local fits = true
        for _, kind in pairs(Sign.kinds) do
            local probe = TextWidget:new{ text = kind.text, face = Font:getFace("cfont", size), padding = 0 }
            if probe:getSize().w > room then fits = false end
            probe:free()
            if not fits then break end
        end
        if fits then break end
        size = size - 1
    end
    sign_font[room] = size
    return size
end

-- A sign came or went (Sign.show, Sign.clear): repaint only its slot.
function StatusBar:signChanged()
    if not self:isShown() then return end
    local changed = {}
    if self:updateSign(changed) then self:layout(changed) end
end

-- ── The turning sync sign ───────────────────────────────────────────────
-- Only its small square is painted, straight on the screen: what lies under it, kept from the bar's last paint,
-- and the next picture. Every other paint of the bar draws the picture that is up.
local function pixelsAt(bb, x, y, box)
    local square = takeSquare(bb, x, y, box)
    local pixels = ffi.string(square.data, square.stride * box.h)
    square:free()
    return pixels
end

function StatusBar:freeTurn()
    local slot = self.slots[SIGN]
    if slot.turn_under then slot.turn_under:free() end
    for _, icon in pairs(slot.turn_icons or {}) do icon:free() end
    slot.turn_under, slot.turn_icons, slot.turn_shown = nil, nil, nil
end

function StatusBar:paintTurn(bb, x, y)
    local slot, step = self.slots[SIGN], self.turn_step or 0
    local box = slot.turn_box
    if step == 0 then
        slot.icon:paintTo(bb, x + slot.icon_x, y + math.floor((self.dimen.h - slot.icon_size) / 2))
    else
        slot.turn_icons = slot.turn_icons or {}
        if not slot.turn_icons[step] then
            slot.turn_icons[step] = IconWidget:new{ file = signGlyph("sync-turned-" .. step * 180 / TURN_STEPS),
                width = box.w, height = box.h, alpha = true }
        end
        slot.turn_icons[step]:paintTo(bb, x + box.x, y + box.y)
    end
    slot.turn_shown = pixelsAt(bb, x, y, box)
end

function StatusBar:planTurn()
    UIManager:unschedule(self.turn_next)
    if activeTurn(self) and self:isShown() then
        UIManager:scheduleIn(TURN_SECONDS, self.turn_next)
    end
end

-- The time of a picture counts from the moment it goes to the screen.
function StatusBar:sendTurn(area)
    local region = Geom:new{ x = self.dimen.x + area.x, y = self.dimen.y + area.y, w = area.w, h = area.h }
    calmUpdate(self, region)
    UIManager:setDirty(nil, function()
        self.turn_marker = Screen.marker and Screen.marker + 1
        self:planTurn()
        return "ui", region, self.show_parent.dithered -- as every paint of Home
    end)
end

function StatusBar:turnNext()
    local turning = activeTurn(self)
    if not turning then return end
    if not turning.working() then return Sign.turn(nil, false, self.reader) end
    if not self:isShown() then return end -- the next paint of the bar goes on
    self:planTurn()
    local slot = self.slots[SIGN]
    if slot.sign ~= turning or not slot.turn_under then return end
    -- Left out: a picture that could meet another update of the screen, or stand in the way of the tap that a
    -- finger just began. A finger that stays doesn't hold up the one after it.
    local fingers, marker = Device.input.gesture_detector.contact_count, Screen.marker
    local busy = marker ~= self.turn_marker or fingers > (self.turn_fingers or 0)
    self.turn_marker, self.turn_fingers = marker, fingers
    if busy then return end
    -- Something lies over the sign when its pixels are not the ones painted last.
    local bb, x, y, box = Screen.bb, self.dimen.x, self.dimen.y, slot.turn_box
    if pixelsAt(bb, x, y, box) ~= slot.turn_shown then return end
    self.turn_step = ((self.turn_step or 0) + 1) % TURN_STEPS
    bb:blitFrom(slot.turn_under, x + box.x, y + box.y, 0, 0, box.w, box.h)
    self:paintTurn(bb, x, y)
    self:sendTurn(box)
end

-- The bar as it is painted now, away from the screen.
function StatusBar:picture()
    local x, y = self.dimen.x, self.dimen.y
    local bb = Blitbuffer.new(x + self.width, y + self.dimen.h, Screen.bb:getType())
    bb:setInverse(Screen.bb:getInverse())
    self:paintTo(bb, x, y)
    return bb
end

-- before: the bar's picture without the turning sign.
function StatusBar:startTurn(before)
    local slot, x, y = self.slots[SIGN], self.dimen.x, self.dimen.y
    local old, text = slot.ink_region, slot.label
    self.date_sign, self.turn_step = nil, 0
    finishScreenUpdate()
    if text then
        self:signChanged()
    else
        self:updateSign({})
        self:layout()
        local area = union(old, slot.ink_region)
        -- The whole bar has to be in sight: beside the clock, an open Search field looks as empty as the bar.
        local whole = { x = 0, y = 0, w = self.width, h = self.dimen.h }
        if pixelsAt(before, x, y, whole) == pixelsAt(Screen.bb, x, y, whole) then
            local after = self:picture()
            Screen.bb:blitFrom(after, x + area.x, y + area.y, x + area.x, y + area.y, area.w, area.h)
            after:free()
            self:sendTurn(area)
        else -- the windows paint in their order
            local region = Geom:new{ x = x + area.x, y = y + area.y, w = area.w, h = area.h }
            calmUpdate(self, region)
            UIManager:setDirty(self.show_parent, "ui", region)
        end
    end
    before:free()
    UIManager:forceRePaint()
end

function StatusBar:endTurn(quiet)
    UIManager:unschedule(self.turn_next)
    if not quiet then self:signChanged() end
end

function StatusBar:refresh(dirty, ticking, states)
    local changed = {}
    self:updateRadios(changed, states)
    self:updateSign(changed, ticking)
    local slots = self.slots
    -- True only when the level, the charging state or a battery setting changed.
    if slots[BATTERY].icon then
        changed[BATTERY] = slots[BATTERY].icon:update(self.power)
    else
        changed[BATTERY] = setLabel(slots[BATTERY], self.power:getCapacity() .. "%", self.pixels(62))
    end
    local now = os.time()
    local show_period = G_reader_settings:isTrue("twelve_hour_clock")
    local time = datetime.secondsToHour(now, show_period)
    changed[CLOCK] = setClock(slots[CLOCK], time, show_period)
    if self.clock_popup then self.clock_popup:updateClock(now, time) end
    changed[SCREEN] = setIcon(slots[SCREEN], Screen.night_mode and "moon" or "fern-screen")
    changed[ROTATION] = setIcon(slots[ROTATION], rotationLocked() and "lock" or "lock-open")
    if changed[BATTERY] or changed[WIFI] or changed[BLUETOOTH] or changed[CLOCK]
            or changed[SCREEN] or changed[ROTATION] or changed[SIGN] then
        self:layout(dirty and changed)
    end
end

-- The open panel this bar belongs to.
function StatusBar:attachedPanel()
    local panel = self.host and self.host._kobo_panel
    if panel and panel.visible and (not self.reader or panel.show_parent == self.show_parent) then return panel end
end

-- The Home control while it is pressed: its whole square, inside the separators, in black with a white house.
function StatusBar:paintHomePress(bb, x, y, w, h)
    local slot = self.slots[BACK]
    bb:paintRect(x, y, w, h, Blitbuffer.COLOR_WHITE)
    slot.icon:paintTo(bb, x + slot.icon_x, y + math.floor((self.dimen.h - slot.icon_size) / 2))
    bb:invertRect(x, y, w, h)
end

function StatusBar:pressHome(panel)
    if not self.home_pressed then
        finishScreenUpdate()
        local line = panel.rail_line_w
        local box = Geom:new{ x = self.dimen.x, y = self.dimen.y, w = panel.rail_w - line, h = self.dimen.h - line }
        self.home_pressed = box
        self:paintHomePress(Screen.bb, box.x, box.y, box.w, box.h)
        UIManager:setDirty(nil, "fast", box)
    end
    -- By then a finger still down is a long press. This is for a touch whose end never gets here: a window
    -- opened over the panel, or KOReader dropped the tap as a bounce.
    local hold = G_reader_settings:readSetting("ges_hold_interval_ms") or 500
    UIManager:unschedule(self.home_expire)
    UIManager:scheduleIn(hold / 1000 + 0.5, self.home_expire)
end

function StatusBar:liftHome()
    local box = self.home_pressed
    if not box then return end
    self.home_pressed = nil
    UIManager:unschedule(self.home_expire)
    -- The Sleep screen hides the mark, and the bar is painted again when it closes.
    local top = UIManager:getTopmostVisibleWidget()
    if top and top.covers_fullscreen then return end
    finishScreenUpdate()
    UIManager:setDirty(self.show_parent, "ui", box)
end

-- KOReader makes one two_finger_hold of a long press beside a resting thumb, at the point halfway between them.
-- So this looks where the fingers are.
function StatusBar:fingerOnHome()
    local detector = Device.input.gesture_detector
    for _, contact in pairs(detector.active_contacts) do
        local at = contact.current_tev
        local gesture = detector:adjustGesCoordinate({ ges = "hold", pos = Geom:new{ x = at.x, y = at.y, w = 0, h = 0 } })
        if self:slotAt(gesture.pos) == self.slots[BACK] then return true end
    end
end

-- A long press goes Home while its finger is still down. KOReader's detector then drops all that the fingers on
-- the screen still do, the lift included, so that none of it reaches Home.
function StatusBar:holdHome()
    self.home_held = nil
    for _, contact in pairs(Device.input.gesture_detector.active_contacts) do
        if contact.voidState then
            contact.mt_gesture = nil -- with it, the lift of two fingers would still be a gesture
            contact:setState(contact.voidState)
        end
    end
    finishScreenUpdate()
    self.slots[BACK].action()
    return true
end

-- The bar sees every gesture before the panel does. The Home control is marked on touch, and whatever comes next
-- lifts the mark, except the tap that ends there or the long press: then it stays until Home is drawn.
function StatusBar:onGesture(gesture)
    if self.active and self.reader then
        local on_home = self:slotAt(gesture.pos) == self.slots[BACK]
        if gesture.ges == "touch" then
            local panel = self:attachedPanel()
            local contacts = on_home and Device.input.gesture_detector.contact_count or 0
            -- KOReader may still make a tap of the finger on the control when another one lands after it. That tap
            -- doesn't count. A thumb that rested on the screen before does no harm, nor does a mark left behind.
            local later = self.home_pressed and (not on_home or contacts > self.home_contacts)
            self.home_spoiled = later or self.home_spoiled and not on_home
            local counts = on_home and not self.home_spoiled
            -- For the long press, also in KOReader's own menu, which has no mark.
            self.home_held = counts and not (self.home_held and contacts > self.home_contacts)
            if counts then self.home_contacts = contacts end
            if panel and counts then
                self:pressHome(panel)
            else
                self:liftHome()
            end
        elseif self.home_held and (gesture.ges == "hold" and on_home
                or gesture.ges == "two_finger_hold" and self:fingerOnHome()) then
            return self:holdHome()
        elseif not (gesture.ges == "tap" and on_home) then
            self:liftHome()
        end
    end
    return InputContainer.onGesture(self, gesture)
end

function StatusBar:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local panel = self:attachedPanel()
    -- Draw current state on the first paint after mounting, with the radios' marks
    -- as last seen: they are asked right after this picture. Passive changes
    -- after that are refreshed through the matching event or minute tick.
    if not self.active then
        self.active = true
        Sign.bars[self] = true
        -- Native network selection obtains/releases a lease without events.
        -- Failure shuts Wi-Fi down via releaseIP; dismissing the picker can
        -- clear pending_connection without reaching either lease method.
        self.network_picker = require("ui/widget/networksetting")
        observe(Network, {"obtainIP", "releaseIP"}, self)
        observe(self.network_picker, {"onCloseWidget"}, self)
        self:syncBluetooth()
        local known = self.popups.status(self.host, true)
        self:refresh(false, false, known)
        if known and not known.fresh then
            self.radio_pending = true
            UIManager:nextTick(self.radio_update)
        end
    elseif not self.suspended and self:syncBluetooth() then
        -- This paint may serve only part of the bar (a press, the battery):
        -- queue the refresh of every mark that changed or moved.
        self:refreshRadios(true, true)
    end
    local notice_changed = {}
    if self:updateSign(notice_changed) then self:layout(notice_changed) end
    local screen_changed = setIcon(self.slots[SCREEN], Screen.night_mode and "moon" or "fern-screen")
    local rotation_changed = setIcon(self.slots[ROTATION], rotationLocked() and "lock" or "lock-open")
    if screen_changed or rotation_changed then
        self:layout({ [SCREEN] = screen_changed, [ROTATION] = rotation_changed })
    end
    -- A changed battery setting shows on this paint, without a power read. The
    -- paint may serve a smaller region, so queue the battery's own refresh.
    local mark = self.slots[BATTERY].icon
    if mark and mark:restyle() then
        local slot = self.slots[BATTERY].region
        local region = Geom:new{x = x + slot.x, y = y, w = slot.w, h = slot.h}
        calmUpdate(self, region)
        UIManager:setDirty(self.show_parent, "ui", region)
    end
    self:schedule()
    local notice = Sign.current
    if notice and not notice.expire and self.slots[SIGN].sign == notice and self:isShown() then
        notice.expire = function()
            if Sign.current == notice then Sign.clear() end
        end
        UIManager:scheduleIn(notice.seconds, notice.expire)
    end
    if panel then
        local theme = Theme.resolved()
        local rgb = Screen.isColorEnabled and Screen:isColorEnabled()
        local paint = rgb and bb.paintRectRGB32 or bb.paintRect
        local line = panel.rail_line_w
        local divider = Theme.color(theme.rail_line, rgb)
        paint(bb, x, y, self.width, self.dimen.h, Theme.color(theme.rail, rgb))
        paint(bb, x, y + self.dimen.h - line, self.width, line, divider)
        if self.reader then
            paint(bb, x + panel.rail_w - line, y, line, self.dimen.h, divider)
        end
    else
        -- Partial refreshes must also restore the Home background below the ink.
        local background = not self.reader and package.loaded.kobo_home_background
        if not (background and background.paintStrip and background.paintStrip(bb, x, y, self.width, self.dimen.h, false))
                and not Theme.paintBar(bb, x, y, self.width, self.dimen.h) then
            bb:paintRect(x, y, self.width, self.dimen.h, Blitbuffer.COLOR_WHITE)
        end
    end
    for i, slot in ipairs(self.slots) do
        local region = slot.region
        local icon = slot.icon
        local label = slot.label
        local label_size = label and label:getSize()
        local stacked = slot.stacked and icon and label
        if i == SIGN and slot.turn_box then
            slot.turn_under = takeSquare(bb, x, y, slot.turn_box, slot.turn_under)
            self:paintTurn(bb, x, y)
            self:planTurn()
        elseif icon and slot.icon_x then
            local iy = y + math.floor((self.dimen.h - slot.icon_size - (stacked and label_size.h or 0)) / 2)
            icon:paintTo(bb, x + slot.icon_x, iy)
            if i == BLUETOOTH and slot.linked then
                local size = referencePixels(11)
                local dx = x + slot.icon_x + slot.icon_ink.right + referencePixels(5)
                local dy = iy + slot.icon_ink.bottom - size
                bb:paintRoundedRect(dx, dy, size, size, Blitbuffer.COLOR_BLACK, math.floor(size / 2))
            end
            local badge = slot.badge
            if badge then
                -- The failure badge: the warning glyph in the glyph's lower
                -- right corner, on a knock-out of the bar's fill.
                local b = slot.badge_size
                local bx, by = x + slot.icon_x + slot.icon_size - b, iy + slot.icon_size - b
                local pad = math.max(1, math.floor(b / 8))
                -- Sample the background beside the glyph.
                -- getPixel already returns the day value on an inverted
                -- buffer, and paintRoundedRect inverts it back on paint.
                local fill = bb:getPixel(x + region.x + 1, y + 1)
                bb:paintRoundedRect(bx - pad, by - pad, b + 2 * pad, b + 2 * pad, fill, math.floor(b / 2) + pad)
                badge:paintTo(bb, bx, by)
            end
        end
        if label and slot.label_x then
            local ly = y + math.floor((region.h - label_size.h + (stacked and slot.icon_size or 0)) / 2)
            if i == CLOCK then
                ly = y + slot.label_y
                if slot.period then slot.period:paintTo(bb, x + slot.period_x, ly + slot.period_y) end
            end
            label:paintTo(bb, x + slot.label_x, ly)
        end
    end
    local pressed = panel and self.home_pressed
    if pressed then self:paintHomePress(bb, x, y, pressed.w, pressed.h) end
end

function StatusBar:slotAt(pos)
    local x = pos.x - self.dimen.x
    if pos.y < self.dimen.y or pos.y >= self.dimen.y + self.dimen.h then return end
    for _, slot in ipairs(self.slots) do
        if x >= slot.region.x and x < slot.region.x + slot.region.w then
            return slot
        end
    end
end

function StatusBar:onStatusTap(_, gesture)
    if not self.active then return end
    local slot = self:slotAt(gesture.pos)
    if slot == self.slots[BACK] and self.home_spoiled then return true end
    if slot then
        finishScreenUpdate()
        slot.action()
    end
    return true
end

function StatusBar:onStatusHold(_, gesture)
    if self.active and self.back_hold and gesture.pos.x < self.dimen.x + self.slots[self.first_slot].region.w then
        finishScreenUpdate()
        self.back_hold()
        return true
    end
end

function StatusBar:onCharging()
    if not self:isShown() then return end
    self:refresh(true)
    UIManager:unschedule(self.charge_recheck)
    self.charge_rechecks = 2 -- after 2 s and again after 6 s
    UIManager:scheduleIn(2, self.charge_recheck)
end

StatusBar.onNotCharging = StatusBar.onCharging
StatusBar.Battery = Battery

function StatusBar:onNetworkConnecting()
    self:radioChanged()
end

StatusBar.onNetworkConnected = StatusBar.onNetworkConnecting
StatusBar.onNetworkDisconnected = StatusBar.onNetworkConnecting
StatusBar.onFernWifiStatusChanged = StatusBar.onNetworkConnecting
StatusBar.onFernBluetoothPowerChanged = StatusBar.onNetworkConnecting

function StatusBar:onSuspend()
    if self.active then
        self.home_held = nil
        self:liftHome()
        self.suspended = true
        self:cancelUpdates()
    end
end

function StatusBar:onResume()
    self.suspended = false
    if not self:isShown() then return end
    self:planTurn() -- only while a Sync still works
    UIManager:unschedule(self.poll)
    self.scheduled = false
    self.resuming = true
    self:radioChanged()
    self:schedule()
end

function StatusBar:onCloseWidget()
    self:stop()
end

function StatusBar:free()
    self:stop()
    for _, slot in ipairs(self.slots) do
        if slot.icon then slot.icon:free() end
        if slot.label then slot.label:free() end
        if slot.period then slot.period:free() end
    end
end

return StatusBar
