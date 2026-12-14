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
local _ = require("gettext")

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Press = dofile(directory .. "KoboPressFeedback.lua")
Press.zone = "status"
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")
-- The painted battery is optional. If its file fails to load, or a mark
-- cannot be made, the bar shows the plain percentage instead.
local battery_loaded, Battery = pcall(dofile, directory .. "KoboBatteryIcon.lua")
if not battery_loaded or type(Battery) ~= "table" or type(Battery.new) ~= "function" then Battery = nil end
local Screen = Device.screen
local StatusBar = InputContainer:extend{}
local wifi_icons = { connected = "wifi", joining = "wifi-idle", idle = "wifi-idle", off = "wifi-off" }
local bluetooth_icons = { ready = "bluetooth", linked = "bluetooth", connected = "bluetooth",
    routing = "bluetooth-idle", idle = "bluetooth-idle", off = "bluetooth-off", unavailable = "bluetooth-off" }
local BACK, BATTERY, WIFI, BLUETOOTH, CLOCK, SCREEN, ROTATION, SEARCH, SIGN = 1, 2, 3, 4, 5, 6, 7, 8, 9
local icon_bounds = {}

--[[
The status-bar sign (R18 rule U6): how a background event shows. Sync done,
a download finished, a timer ended and similar never open a popup; they put
one small sign in the bar, right of the clock: the glyph Fern already uses
for that thing (IC2: sync is the sync arrows, a download the download
arrow, the sleep timer its timer; a failure adds the warning glyph as a
small badge) and one short word in ink, so it reads without color (CR1).
Wi-Fi and Bluetooth events need none: their own marks already change.

API (package.loaded.kobo_status_sign; a caller outside Fern's patches, such as
the audiobook plugin, checks that it exists and keeps its old message when it
does not):

    local Sign = package.loaded.kobo_status_sign
    Sign.show{ kind = "sync" }                 -- sync | sync-failed | download | timer
    Sign.show{ kind = "sync-failed", detail = _("…") } -- detail: shown when the sign is tapped
    Sign.show{ text = _("…") }                 -- a word with no glyph
    Sign.show{ text = _("…"), glyph = "book-action-sync" } -- an existing glyph: a
        -- kobo-popup-icons name, or "menu/<name>" for a row glyph (never a new one)
    Sign.show{ kind = "usb", text = _("USB connected"), persistent = true } -- clear by kind
    Sign.canShow()                             -- reachable now, for events that need an action
    Sign.clear(kind)                           -- nil clears the transient sign

One sign at a time: a new one replaces the last. A sign stays until it has
been on screen for SIGN_SECONDS and the minute tick repaints the clock, so it
leaves in the clock's own repaint and costs no refresh of its own. An event
while reading (the bar hidden) waits in the sign until the bar is next shown.
Tapping a transient sign clears it and shows its detail, when it has one.
A persistent sign takes priority over transient events and stays on tap.
Refresh: a new or cleared sign repaints only its slot, with "ui", like a
radio mark. Marks that change in the same layout (the clock and the sign on
the minute tick) refresh as one rectangle, never two.
]]
local SIGN_SECONDS = 30
local signGlyph -- defined below, with the sign's font size
local Sign = package.loaded.kobo_status_sign
if not Sign then
    Sign = { bars = setmetatable({}, { __mode = "k" }) }
    Sign.kinds = {
        sync = { glyph = "book-action-sync", text = _("Synced") },
        ["sync-failed"] = { glyph = "book-action-sync", badge = "book-action-warning", text = _("Sync failed") },
        download = { glyph = "book-action-download", text = _("Downloaded") },
        timer = { glyph = "menu/timer", text = _("Timer ended") },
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
            text = text, detail = spec.detail, on_tap = spec.on_tap }
        if spec.persistent then
            Sign.persistent = sign
        else
            Sign.current = sign
        end
        notify()
    end
    function Sign.clear(kind)
        if kind and Sign.persistent and Sign.persistent.kind == kind then
            Sign.persistent = nil
            notify()
        elseif Sign.current and (kind == nil or Sign.current.kind == kind) then
            Sign.current = nil
            notify()
        end
    end
    package.loaded.kobo_status_sign = Sign
end
StatusBar.Sign = Sign

function Sign.canShow()
    if not UIManager.getTopmostVisibleWidget then return false end
    local top = UIManager:getTopmostVisibleWidget()
    if not top then return false end
    for bar in pairs(Sign.bars) do
        if bar:isShown() and not bar.date_sign and (bar.sign_room or 0) > 0 then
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

local function setClock(slot, time, show_period)
    if slot.time == time and slot.show_period == show_period then return false end
    if slot.label then slot.label:free() end
    if slot.period then slot.period:free() end
    local digits, period
    if show_period then digits, period = time:match("^(%d%d?:%d%d)(%D.*)$") end
    local limit = referencePixels(show_period and 216 or 168)
    local scale = Screen:scaleBySize(1000) / 1000
    local size = referencePixels(51)
    local label, suffix
    repeat
        if size == 8 then digits, period = nil, nil end
        label = TextWidget:new{
            text = digits or time, padding = 0, bold = true,
            face = Font:getFace("noto/NotoSerif-Bold.ttf", (size - 0.5) / scale),
            max_width = size == 8 and limit or nil,
        }
        if period then
            local suffix_size = math.floor(size * 0.68 + 0.5)
            suffix = TextWidget:new{
                text = period, padding = 0,
                face = Font:getFace("cfont", (suffix_size - 0.5) / scale),
            }
        end
        if label:getSize().w + (suffix and suffix:getSize().w or 0) <= limit or size <= 8 then break end
        label:free()
        if suffix then
            suffix:free()
            suffix = nil
        end
        size = size - 1
    until false
    local ink = inkBounds(label)
    -- Keep the approved alignment. The actual refresh also includes the
    -- faint antialiased edges and ink extending past the font's advance.
    local refresh_ink = inkBounds(label, 255, math.ceil(label:getSize().h / 2))
    if suffix then
        local offset_x = label:getSize().w
        local offset_y = label:getBaseline() - suffix:getBaseline()
        local suffix_ink = inkBounds(suffix)
        ink.right = offset_x + suffix_ink.right
        ink.top = math.min(ink.top, offset_y + suffix_ink.top)
        ink.bottom = math.max(ink.bottom, offset_y + suffix_ink.bottom)
        local suffix_refresh = inkBounds(suffix, 255, math.ceil(suffix:getSize().h / 2))
        refresh_ink.left = math.min(refresh_ink.left, offset_x + suffix_refresh.left)
        refresh_ink.right = math.max(refresh_ink.right, offset_x + suffix_refresh.right)
        refresh_ink.top = math.min(refresh_ink.top, offset_y + suffix_refresh.top)
        refresh_ink.bottom = math.max(refresh_ink.bottom, offset_y + suffix_refresh.bottom)
        slot.period_x, slot.period_y = offset_x, offset_y
    end
    slot.label, slot.period, slot.label_ink = label, suffix, ink
    slot.refresh_ink = refresh_ink
    slot.time, slot.show_period = time, show_period
    return true
end

local function union(a, b)
    if not a then return b end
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
    -- Keep the clock's usual touch target and leave the sign any room the time doesn't use.
    local clock = slots[CLOCK]
    local clock_ink = clock.label_ink
    clock.label_y = math.floor((self.dimen.h - clock_ink.top - clock_ink.bottom) / 2)
    local previous_ink, refresh_ink = clock.ink_region, clock.refresh_ink
    clock.ink_region = { x = clock.label_x + refresh_ink.left, y = clock.label_y + refresh_ink.top,
        w = refresh_ink.right - refresh_ink.left, h = refresh_ink.bottom - refresh_ink.top }
    local clock_redraw = changed and changed[CLOCK] and union(previous_ink, clock.ink_region)
    local clock_width = math.max(px(56), clock_ink.right - clock_ink.left + px(1))
    local clock_left = math.floor((self.width - clock_width) / 2)
    local clock_end = clock_left + clock_width
    local screen_start = centers[SCREEN] - px(11)
    local sign_from, sign_to = clock_end + px(0.5), screen_start - px(0.5)
    self.sign_room = math.max(0, sign_to - sign_from)
    -- A sign made before the first layout (or before a rotation) is sized
    -- again for the room it really has.
    if sign.key and sign.built_room ~= self.sign_room then
        sign.key = nil
        self:updateSign(changed or {})
    end
    sign.icon_x, sign.label_x = nil, nil
    if sign.stacked and sign.icon and sign.label then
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
        local redraw = changed and (changed[i] or moved)
        if (moved or redraw) and Press.isDown(self, slot) then
            local press_region = Press.cancel(self)
            spans[#spans + 1] = { x = press_region.x - self.dimen.x, y = press_region.y - self.dimen.y,
                w = press_region.w, h = press_region.h }
        end
        if i ~= CLOCK and redraw and (previous.w > 0 or to > from) then
            local x = math.min(previous.x, from)
            local rect = { x = x, y = 0, w = math.max(previous.x + previous.w, to) - x, h = previous.h }
            if i == SIGN and clock_redraw then
                rect, clock_redraw = union(clock_redraw, rect), nil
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
    region(CLOCK, clock_left, clock_end)
    -- An empty sign has no touch area.
    region(SIGN, clock_end, (sign.icon or sign.label) and screen_start or clock_end)
    if clock_redraw then spans[#spans + 1] = clock_redraw end
    edge = screen_start
    for i = SCREEN, SEARCH do
        local ending = i == SEARCH and self.width or midpoint(centers[i], centers[i + 1])
        region(i, edge, ending)
        edge = ending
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
    for _, span in ipairs(merged) do
        UIManager:setDirty(self.show_parent, "ui", Geom:new{
            x = self.dimen.x + span.x, y = self.dimen.y + span.y, w = span.w, h = span.h,
        })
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
            icon_size = (i == BATTERY or i == SIGN) and self.pixels(18) or self.iconSize(),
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
        function() self.host:handleEvent(Event:new("ShowBatteryStatistics")) end,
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
            local sign = Sign.persistent or Sign.current
            if not sign then return end
            if not Sign.persistent then Sign.clear() end
            if sign.on_tap then
                sign.on_tap()
            elseif sign.detail then
                UIManager:show(require("ui/widget/infomessage"):new{ text = sign.detail })
            end
        end,
    }
    for i, action in ipairs(actions) do self.slots[i].action = action end
    Sign.bars[self] = true
    setIcon(self.slots[SEARCH], "fern-search")
    self.poll = function()
        self.scheduled = false
        if self:isShown() then
            self:refresh(true, true)
            self:schedule()
        elseif not self.suspended then
            self:stop()
        end
    end
    Press.attach(self, self.show_parent, function(bar, pos)
        local slot = pos and bar:isShown() and bar:slotAt(pos)
        if slot and (slot ~= bar.slots[ROTATION] or Device:hasGSensor()) then
            local region = bar:pressChip(slot, slot.region.h)
            region.x, region.y = bar.dimen.x + region.x, bar.dimen.y + region.y
            return slot, region
        end
    end, false, true)
    -- The Kobo can report the old charging state for a few seconds after a
    -- plug or unplug event: read the battery again shortly after.
    self.charge_recheck = function()
        self.charge_rechecks = (self.charge_rechecks or 1) - 1
        if self:isShown() and not self.suspended then
            if self.power.invalidateCapacityCache then self.power:invalidateCapacityCache() end
            self:refresh(true)
            if self.charge_rechecks > 0 then UIManager:scheduleIn(4, self.charge_recheck) end
        end
    end
    self.radio_update = function()
        if self:isShown() then
            if self.resuming then
                self:syncBluetooth()
                if self.bluetooth and self.bluetooth.clearAudioDeviceCache then
                    self.bluetooth:clearAudioDeviceCache()
                end
                self:refresh(true)
            else
                self:refreshRadios(true)
            end
        end
        self.radio_pending, self.resuming = false, false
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
    Press.cancel(self, true)
    UIManager:unschedule(self.poll)
    UIManager:unschedule(self.radio_update)
    UIManager:unschedule(self.charge_recheck)
    self.scheduled = false
    self.radio_pending, self.resuming = false, false
end

function StatusBar:stop()
    if self.clock_popup then self.clock_popup:handOff() end
    Sign.bars[self] = nil
    self.active, self.suspended = false, false
    self:cancelUpdates()
    unobserve(Network, self)
    unobserve(self.network_picker, self)
    unobserve(self.bluetooth, self)
    self.bluetooth, self.bluetooth_request = nil, nil
end

function StatusBar:updateRadios(changed)
    self.bluetooth_request = self.bluetooth and self.bluetooth._restore_request
    local states = self.popups.status(self.host) or {}
    local wifi = Network.pending_connectivity_check and "joining" or states.wifi
    changed[WIFI] = setIcon(self.slots[WIFI], wifi_icons[wifi] or "wifi-off")
    changed[BLUETOOTH] = setIcon(self.slots[BLUETOOTH], bluetooth_icons[states.bluetooth] or "bluetooth-off")
end

function StatusBar:refreshRadios(dirty)
    local changed = {}
    self:updateRadios(changed)
    if changed[WIFI] or changed[BLUETOOTH] then self:layout(dirty and changed) end
end

-- Show the current sign, or none. `ticking`: called from the minute tick,
-- the one time a sign that has been seen long enough is taken away.
function StatusBar:updateSign(changed, ticking)
    if ticking then self.date_sign = nil end
    local sign = Sign.current
    if ticking and sign and sign.seen_at and os.time() - sign.seen_at >= SIGN_SECONDS then
        Sign.current, sign = nil, nil
        -- Other bars drop it on their own next paint or tick.
    end
    sign = self.date_sign or Sign.persistent or sign
    local slot = self.slots[SIGN]
    local key = sign and ((sign.glyph or "") .. "\0" .. (sign.badge or "") .. "\0" .. sign.text) or false
    if slot.key == key then return false end
    slot.key = key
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
        local beside = room - slot.icon_size - self.pixels(4)
        slot.stacked = slot.icon and beside < self.pixels(40)
        if slot.icon and not slot.stacked then room = beside end
        if room > 0 then
            local size = self:signFontSize(room)
            setLabel(slot, sign.text, room, slot.stacked and math.min(size, 11) or size)
        end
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

function StatusBar:refresh(dirty, ticking)
    local changed = {}
    self:updateRadios(changed)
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

function StatusBar:paintTo(bb, x, y)
    if self.dimen.x ~= x or self.dimen.y ~= y then Press.cancel(self, true) end
    self.dimen.x, self.dimen.y = x, y
    local panel = self.host and self.host._kobo_panel
    local attached = panel and panel.visible and (not self.reader or panel.show_parent == self.show_parent)
    local back_changed = self.reader and setIcon(self.slots[BACK], attached and "fern-return" or "home")
    -- Draw current state on the first paint after mounting. Passive changes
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
        self:refresh(false)
        back_changed = false
    elseif not self.suspended and self:syncBluetooth() then
        -- This paint may serve only part of the bar (a press, the battery):
        -- queue the refresh of every mark that changed or moved.
        self:refreshRadios(true)
    end
    local screen_changed = setIcon(self.slots[SCREEN], Screen.night_mode and "moon" or "fern-screen")
    local rotation_changed = setIcon(self.slots[ROTATION], rotationLocked() and "lock" or "lock-open")
    if back_changed or screen_changed or rotation_changed then
        self:layout({ [BACK] = back_changed, [SCREEN] = screen_changed, [ROTATION] = rotation_changed })
    end
    -- A changed battery setting shows on this paint, without a power read. The
    -- paint may serve a smaller region, so queue the battery's own refresh.
    local mark = self.slots[BATTERY].icon
    if mark and mark:restyle() then
        local region = self.slots[BATTERY].region
        UIManager:setDirty(self.show_parent, "ui", Geom:new{x = x + region.x, y = y, w = region.w, h = region.h})
    end
    self:schedule()
    -- A sign counts as seen from its first paint on a shown bar.
    if not self.date_sign and not Sign.persistent and Sign.current and not Sign.current.seen_at
            and self.slots[SIGN].key and self:isShown() then
        Sign.current.seen_at = os.time()
    end
    if attached then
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
        if icon and slot.icon_x then
            local iy = y + math.floor((self.dimen.h - slot.icon_size - (stacked and label_size.h or 0)) / 2)
            icon:paintTo(bb, x + slot.icon_x, iy)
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
                if slot.period then slot.period:paintTo(bb, x + slot.label_x + slot.period_x, ly + slot.period_y) end
            end
            label:paintTo(bb, x + slot.label_x, ly)
        end
        local chip = Press.region(self, slot)
        if chip then
            Press.paintRounded(bb, chip.x, chip.y, chip.w, chip.h, self.pixels(5))
        end
    end
end

-- Icons have the same padding as the Home footer. Their rounded background
-- follows visible ink and can extend past the touch target.
function StatusBar:pressChip(slot, height)
    if slot.icon and not slot.label and slot ~= self.slots[BATTERY] and slot ~= self.slots[SIGN] then
        local y = math.floor((self.dimen.h - slot.icon_size) / 2)
        return Geom:new(Press.iconRegion(slot.icon_ink, slot.icon_x, y, 0, height, self.pixels))
    end
    local region = slot.region
    local l, r
    if slot.icon and slot.icon_x then l, r = slot.icon_x + slot.icon_ink.left, slot.icon_x + slot.icon_ink.right end
    if slot.label and slot.label_x then
        local a, b = slot.label_x + slot.label_ink.left, slot.label_x + slot.label_ink.right
        l, r = l and math.min(l, a) or a, r and math.max(r, b) or b
    end
    local h = math.min(height, self.pixels(30))
    local y = math.floor((height - h) / 2)
    if not l then return Geom:new{ x = region.x, y = y, w = region.w, h = h } end
    local w = math.min(region.w, r - l + 2 * self.pixels(5))
    local cx = math.floor((l + r) / 2)
    local x = math.max(region.x, math.min(cx - math.floor(w / 2), region.x + region.w - w))
    return Geom:new{ x = x, y = y, w = w, h = h }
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
    if slot then slot.action() end
    return true
end

function StatusBar:onStatusHold(_, gesture)
    if self.active and self.back_hold and gesture.pos.x < self.dimen.x + self.slots[self.first_slot].region.w then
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
StatusBar.onFernBluetoothPowerChanged = StatusBar.onNetworkConnecting

function StatusBar:onSuspend()
    if self.active then
        self.suspended = true
        self:cancelUpdates()
    end
end

function StatusBar:onResume()
    self.suspended = false
    if not self:isShown() then return end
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
