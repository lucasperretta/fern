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
local wifi_icons = { connected = "wifi", joining = "wifi-pending", idle = "wifi-idle", off = "wifi-off" }
local bluetooth_icons = { ready = "bluetooth-ready", routing = "bluetooth-pending",
    linked = "bluetooth-pending", idle = "bluetooth", off = "bluetooth-off", unavailable = "bluetooth-off" }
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

-- The bar's bottom divider, one design unit tall like the footer's
-- (kobo-bottom-panel.lua): the palette's line under colored bars, else gray.
-- The Home search overlay paints it too, so opening Search keeps the line.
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

-- Icon viewboxes and font advances include different amounts of blank space.
-- Measure once from the same renderer used to paint the bar.
local function inkBounds(widget)
    local size = widget:getSize()
    if size.w == 0 then return { left = 0, right = 0 } end
    local bb = Blitbuffer.new(size.w, size.h)
    bb:fill(Blitbuffer.COLOR_WHITE)
    widget:paintTo(bb, 0, 0)
    local left, right = size.w, 0
    for y = 0, size.h - 1 do
        for x = 0, size.w - 1 do
            if (x < left or x >= right) and bb:getPixel(x, y).a < 160 then
                left, right = math.min(left, x), math.max(right, x + 1)
            end
        end
    end
    bb:free()
    if left >= right then return { left = 0, right = size.w } end
    return { left = left, right = right }
end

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

-- Every Wi-Fi mark takes the width of the widest one, centered in it, so a
-- state change redraws only the Wi-Fi slot and never moves the Bluetooth mark.
local function wifiWidth(size)
    local key = "wifi-slot:" .. size
    if not icon_bounds[key] then
        local probe, widest = { icon_size = size }, 0
        for _, name in pairs(wifi_icons) do
            setIcon(probe, name)
            widest = math.max(widest, probe.icon_ink.right - probe.icon_ink.left)
        end
        probe.icon:free()
        icon_bounds[key] = widest
    end
    return icon_bounds[key]
end

local function setWifiIcon(slot, name)
    if not setIcon(slot, name) then return false end
    local ink, width = slot.icon_ink, wifiWidth(slot.icon_size)
    local left = ink.left - math.floor((width - (ink.right - ink.left)) / 2)
    slot.icon_ink = { left = left, right = left + width }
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

function StatusBar:layout(changed)
    local slots = self.slots
    local inset, gap = self.pixels(11), self.pixels(14)
    local function place(slot, left)
        local icon, label = slot.icon_ink, slot.label_ink
        slot.icon_x = icon and left - icon.left
        local after_icon = icon and left + icon.right - icon.left or left
        slot.label_x = label and after_icon - label.left
        return label and after_icon + label.right - label.left or after_icon
    end
    local left, right = {}, {}
    local edge = inset
    for i = self.first_slot, BLUETOOTH do
        left[i], right[i] = edge, place(slots[i], edge)
        edge = right[i] + gap
    end
    edge = self.width - inset
    for i = SEARCH, SCREEN, -1 do
        local icon = slots[i].icon_ink
        left[i], right[i] = edge - (icon.right - icon.left), edge
        place(slots[i], left[i])
        edge = left[i] - gap
    end
    local clock = slots[CLOCK].label_ink
    place(slots[CLOCK], math.floor((self.width - (clock.right - clock.left)) / 2))
    -- The sign starts a gap right of the clock's touch area and never reaches
    -- the Screen mark's: it takes only the blank space between them.
    local sign = slots[SIGN]
    local clock_end = math.floor((self.width - self.clock_width) / 2) + self.clock_width
    local sign_from, sign_to = clock_end + math.floor(gap / 2), left[SCREEN] - gap
    self.sign_room = math.max(0, sign_to - sign_from)
    -- A sign made before the first layout (or before a rotation) is sized
    -- again for the room it really has.
    if sign.key and sign.built_room ~= self.sign_room then
        sign.key = nil
        self:updateSign({})
    end
    sign.icon_x, sign.label_x = nil, nil
    if sign.icon or sign.label then
        local x = sign_from
        if sign.icon then
            sign.icon_x = x - sign.icon_ink.left
            x = x + sign.icon_ink.right - sign.icon_ink.left + self.pixels(4)
        end
        if sign.label and x + sign.label_ink.right - sign.label_ink.left <= sign_to then
            sign.label_x = x - sign.label_ink.left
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
        local canceled = moved and Press.isDown(self, slot)
        if canceled then Press.cancel(self) end
        local redraw = changed and (changed[i] or moved)
        if redraw or canceled then
            local x = redraw and math.min(previous.x, from) or previous.x
            local ending = previous.x + previous.w
            if redraw then ending = math.max(ending, to) end
            spans[#spans + 1] = { x, ending }
        end
        previous.x, previous.w = from, to - from
    end
    local touch_padding, min_touch = math.floor(gap / 2), self.pixels(24)
    edge = 0
    for i = self.first_slot, BLUETOOTH do
        local ending = math.max(right[i] + touch_padding, edge + min_touch)
        if i < BLUETOOTH then ending = math.min(ending, left[i + 1] - 2) end
        region(i, edge, ending)
        edge = ending
    end
    local clock_left = math.floor((self.width - self.clock_width) / 2)
    region(CLOCK, clock_left, clock_left + self.clock_width)
    -- An empty sign has no touch area, so taps there stay blank, as before.
    local shown_sign = sign.icon or sign.label
    region(SIGN, clock_end, shown_sign and left[SCREEN] - touch_padding or clock_end)
    edge = left[SCREEN] - touch_padding
    for i = SCREEN, SEARCH do
        local ending = i == SEARCH and self.width or midpoint(right[i], left[i + 1])
        region(i, edge, ending)
        edge = ending
    end
    table.sort(spans, function(a, b) return a[1] < b[1] end)
    local merged = {}
    for _, span in ipairs(spans) do
        local last = merged[#merged]
        if last and span[1] <= last[2] + 1 then
            last[2] = math.max(last[2], span[2])
        else
            merged[#merged + 1] = { span[1], span[2] }
        end
    end
    for _, span in ipairs(merged) do
        UIManager:setDirty(self.show_parent, "ui", Geom:new{
            x = self.dimen.x + span[1], y = self.dimen.y, w = span[2] - span[1],
            h = slots[CLOCK].region.h,
        })
    end
end

function StatusBar:init()
    self.dimen = Geom:new{w = self.width, h = self.height()}
    self.power = Device:getPowerDevice()
    self.clock_width = math.min(self.pixels(62), self.width - 2 * self.pixels(188))
    self.first_slot = self.reader and BACK or BATTERY
    self.slots = {}
    for i = BACK, SIGN do
        self.slots[i] = {
            region = Geom:new{x = 0, y = 0, w = 0, h = self.dimen.h - 1},
            icon_size = i ~= CLOCK and self.pixels((i == BATTERY or i == SIGN) and 18 or 21) or nil,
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
    if self.reader then setIcon(self.slots[BACK], "home") end
    setIcon(self.slots[SEARCH], "search")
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
            local region = slot.region:copy()
            region.x, region.y = bar.dimen.x + region.x, bar.dimen.y
            return slot, region
        end
    end)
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
    Press.cancel(self)
    UIManager:unschedule(self.poll)
    UIManager:unschedule(self.radio_update)
    UIManager:unschedule(self.charge_recheck)
    self.scheduled = false
    self.radio_pending, self.resuming = false, false
end

function StatusBar:stop()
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
    changed[WIFI] = setWifiIcon(self.slots[WIFI], wifi_icons[wifi] or "wifi-off")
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
        local room = (self.sign_room or self.pixels(60)) - (slot.icon and slot.icon_size + self.pixels(4) or 0)
        if room > 0 then setLabel(slot, sign.text, room, self:signFontSize(room)) end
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
    -- The clock reads one step larger than the battery percentage.
    changed[CLOCK] = setLabel(slots[CLOCK],
        datetime.secondsToHour(os.time(), G_reader_settings:isTrue("twelve_hour_clock")), self.clock_width, 18)
    changed[SCREEN] = setIcon(slots[SCREEN], Screen.night_mode and "moon" or "light_mode")
    changed[ROTATION] = setIcon(slots[ROTATION], rotationLocked() and "lock" or "lock-open")
    if changed[BATTERY] or changed[WIFI] or changed[BLUETOOTH] or changed[CLOCK]
            or changed[SCREEN] or changed[ROTATION] or changed[SIGN] then
        self:layout(dirty and changed)
    end
end

function StatusBar:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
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
    elseif not self.suspended and self:syncBluetooth() then
        -- This paint may serve only part of the bar (a press, the battery):
        -- queue the refresh of every mark that changed or moved.
        self:refreshRadios(true)
    end
    local screen_changed = setIcon(self.slots[SCREEN], Screen.night_mode and "moon" or "light_mode")
    local rotation_changed = setIcon(self.slots[ROTATION], rotationLocked() and "lock" or "lock-open")
    if screen_changed or rotation_changed then
        self:layout({ [SCREEN] = screen_changed, [ROTATION] = rotation_changed })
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
    -- The bar takes the palette tint, in the reader and at Home, when Theme &
    -- colors asks for colored bars. Otherwise it stays white.
    -- The footer's divider (kobo-bottom-panel.lua): one design unit tall on
    -- both paths, so the top and bottom bars share one line.
    if not Theme.paintBar(bb, x, y, self.width, self.dimen.h) then
        bb:paintRect(x, y, self.width, self.dimen.h, Blitbuffer.COLOR_WHITE)
    end
    StatusBar.paintDivider(bb, x, y, self.width, self.dimen.h)
    -- The press stops above the divider, so the line never tints. The tap
    -- area is the whole slot, as before.
    local line = math.max(1, StatusBar.pixels(1))
    for _, slot in ipairs(self.slots) do
        local region = slot.region
        local icon = slot.icon
        local label = slot.label
        local label_size = label and label:getSize()
        if icon and slot.icon_x then
            local iy = y + math.floor((region.h - slot.icon_size) / 2)
            icon:paintTo(bb, x + slot.icon_x, iy)
            local badge = slot.badge
            if badge then
                -- The failure badge: the warning glyph in the glyph's lower
                -- right corner, on a knock-out of the bar's fill.
                local b = slot.badge_size
                local bx, by = x + slot.icon_x + slot.icon_size - b, iy + slot.icon_size - b
                local pad = math.max(1, math.floor(b / 8))
                -- The knock-out takes the bar's own fill (white or the palette
                -- tint), read beside the glyph.
                -- getPixel already returns the day value on an inverted
                -- buffer, and paintRoundedRect inverts it back on paint.
                local fill = bb:getPixel(x + region.x + 1, y + 1)
                bb:paintRoundedRect(bx - pad, by - pad, b + 2 * pad, b + 2 * pad, fill, math.floor(b / 2) + pad)
                badge:paintTo(bb, bx, by)
            end
        end
        if label and slot.label_x then
            label:paintTo(bb, x + slot.label_x, y + math.floor((region.h - label_size.h) / 2))
        end
        if Press.isDown(self, slot) then
            local c = self:pressChip(slot, math.max(1, region.h - line))
            Press.paintRounded(bb, x + c.x, y + c.y, c.w, c.h, self.pixels(5))
        end
    end
end

-- The press is the panel's rounded button chip around the mark (its glyph
-- and word, 5 units wider on each side, 30 tall), not the whole touch area;
-- it stays inside the slot. The tap area and the refreshed region are the
-- whole slot, as before.
function StatusBar:pressChip(slot, height)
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
    end
end

return StatusBar
