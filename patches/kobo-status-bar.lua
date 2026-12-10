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
local divider_color = Blitbuffer.Color8(0xba)
local wifi_icons = { connected = "wifi", joining = "wifi-pending", idle = "wifi-idle", off = "wifi-off" }
local bluetooth_icons = { ready = "bluetooth-ready", routing = "bluetooth-pending",
    linked = "bluetooth-pending", idle = "bluetooth", off = "bluetooth-off", unavailable = "bluetooth-off" }
local BACK, BATTERY, WIFI, BLUETOOTH, CLOCK, SCREEN, ROTATION, SEARCH = 1, 2, 3, 4, 5, 6, 7, 8
local icon_bounds = {}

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

    -- Touch edges split the space between neighboring marks. Leave blank space
    -- around the centered clock so taps there cannot trigger the radio or screen.
    local function midpoint(a, b) return math.floor((a + b) / 2) end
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
            UIManager:setDirty(self.show_parent, "ui", Geom:new{
                x = self.dimen.x + x, y = self.dimen.y, w = ending - x, h = previous.h,
            })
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
    edge = left[SCREEN] - touch_padding
    for i = SCREEN, SEARCH do
        local ending = i == SEARCH and self.width or midpoint(right[i], left[i + 1])
        region(i, edge, ending)
        edge = ending
    end
end

function StatusBar:init()
    self.dimen = Geom:new{w = self.width, h = self.height()}
    self.power = Device:getPowerDevice()
    self.clock_width = math.min(self.pixels(62), self.width - 2 * self.pixels(188))
    self.first_slot = self.reader and BACK or BATTERY
    self.slots = {}
    for i = BACK, SEARCH do
        self.slots[i] = {
            region = Geom:new{x = 0, y = 0, w = 0, h = self.dimen.h - 1},
            icon_size = i ~= CLOCK and self.pixels(i == BATTERY and 18 or 21) or nil,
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
            UIManager:show(require("ui/widget/infomessage"):new{
                text = datetime.secondsToDateTime(nil, nil, true), timeout = 3,
            })
        end,
        function() open("screen") end,
        function()
            toggleRotation()
            if self:isShown() then self:refresh(true) end
        end,
        self.search,
    }
    for i, action in ipairs(actions) do self.slots[i].action = action end
    if self.reader then setIcon(self.slots[BACK], "home") end
    setIcon(self.slots[SEARCH], "search")
    self.poll = function()
        self.scheduled = false
        if self:isShown() then
            self:refresh(true)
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

function StatusBar:refresh(dirty)
    local changed = {}
    self:updateRadios(changed)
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
            or changed[SCREEN] or changed[ROTATION] then
        self:layout(dirty and changed)
    end
end

function StatusBar:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    -- Draw current state on the first paint after mounting. Passive changes
    -- after that are refreshed through the matching event or minute tick.
    if not self.active then
        self.active = true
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
    -- The bar takes the palette tint, in the reader and at Home, when Theme &
    -- colors asks for colored bars. Otherwise it stays white.
    if Theme.paintBar(bb, x, y, self.width, self.dimen.h) then
        Theme.paintBarLine(bb, x, y + self.dimen.h - 1, self.width, 1)
    else
        bb:paintRect(x, y, self.width, self.dimen.h, Blitbuffer.COLOR_WHITE)
        bb:paintRect(x, y + self.dimen.h - 1, self.width, 1, divider_color)
    end
    for _, slot in ipairs(self.slots) do
        local region = slot.region
        local icon = slot.icon
        local label = slot.label
        local label_size = label and label:getSize()
        if icon then icon:paintTo(bb, x + slot.icon_x, y + math.floor((region.h - slot.icon_size) / 2)) end
        if label then label:paintTo(bb, x + slot.label_x, y + math.floor((region.h - label_size.h) / 2)) end
        if Press.isDown(self, slot) then Press.paint(bb, x + region.x, y, region.w, region.h) end
    end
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
