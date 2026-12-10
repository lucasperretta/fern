-- run-host: {patches} {stock} {tmp}
-- LuaJIT <test> <patches directory> <KOReader directory> <empty directory>
-- The Status Bar's Wi-Fi mark: a state change redraws only its own slot and
-- never moves the Bluetooth mark, and a paint that reads new radio states
-- queues a refresh for every mark it moved. Painted with KOReader's Lua blitter.
local patches, stock, tmp = assert(arg[1]), assert(arg[2]), assert(arg[3])
package.path = stock .. "/?.lua;" .. package.path
-- The blitter only scales with ffi/util, which needs device libraries.
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
local BB = require("ffi/blitbuffer")

-- ── Environment ─────────────────────────────────────────────────────────
local screen = {
    night_mode = false, color = true,
    getWidth = function() return 1264 end, getHeight = function() return 1680 end,
    scaleBySize = function(_, n) return math.ceil(n * 1264 / 600) end,
}
function screen:isColorEnabled() return self.color end
local level = 72
local power = {
    getCapacity = function() return level end,
    isCharging = function() return false end, isCharged = function() return false end,
}
package.loaded.device = { screen = screen, getPowerDevice = function() return power end,
    hasGSensor = function() return true end }
local settings = {}
G_reader_settings = {
    readSetting = function(_, key, default)
        if settings[key] == nil then return default end
        return settings[key]
    end,
    saveSetting = function(_, key, value) settings[key] = value end,
    delSetting = function(_, key) settings[key] = nil end,
    isTrue = function(_, key) return settings[key] == true end,
}

local base = {}
function base:extend(o) self.__index = self; return setmetatable(o or {}, self) end
function base:new(o) local w = self:extend(o); if w.init then w:init() end; return w end
function base:free() end
function base:handleEvent() end

package.loaded["ui/font"] = { getFace = function(_, name, size)
    return { name = name, size = size, pixels = screen:scaleBySize(size) }
end }
-- Each character is a solid block: enough to see where a label sits.
local Text = base:extend{}
function Text:init()
    local size = self.face.pixels or screen:scaleBySize(self.face.size)
    self.block = math.floor(size * 0.5)
    self.dimen = { w = #self.text * math.floor(size * 0.57), h = math.floor(size * 1.36) }
end
function Text:getSize() return self.dimen end
function Text:paintTo(bb, x, y)
    bb:paintRect(x, y + math.floor(self.dimen.h * 0.3), self.dimen.w, self.block, BB.COLOR_BLACK)
end
package.loaded["ui/widget/textwidget"] = Text

local dirty, shown_window = {}, nil
package.loaded["ui/uimanager"] = {
    setDirty = function(_, _, _, region) dirty[#dirty + 1] = region end,
    scheduleIn = function() end, unschedule = function() end,
    isWidgetShown = function(_, window) return window == shown_window end,
    nextTick = function() end, show = function() end,
}
local Geom = {}
function Geom:new(o)
    function o:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
    return o
end
package.loaded["ui/geometry"] = Geom
package.loaded["ui/event"] = { new = function(_, name) return { name = name } end }
package.loaded.gettext = function(text) return text end
package.loaded["ui/gesturerange"] = base:extend{}
package.loaded["ui/widget/container/inputcontainer"] = base:extend{}
local wifi_state = "connected"
local network = {}
package.loaded["ui/network/manager"] = network
package.loaded["ui/widget/networksetting"] = {}
package.loaded["ui/widget/infomessage"] = base:extend{}
package.loaded.datetime = { secondsToHour = function() return "19:42" end,
    secondsToDateTime = function() return "date" end }
-- Ink widths follow the real marks: the idle Wi-Fi mark is narrow.
local INSET = { ["lucide-fine/wifi-idle"] = 21, ["lucide-fine/bluetooth"] = 16 }
local Icon = base:extend{}
function Icon:getSize() return { w = self.width, h = self.height } end
function Icon:paintTo(bb, x, y)
    local inset = INSET[self.icon] or 3
    bb:paintRect(x + inset, y + 6, self.width - 2 * inset, self.height - 12, BB.COLOR_BLACK)
end
package.loaded["ui/widget/iconwidget"] = Icon

local StatusBar = dofile(patches .. "/kobo-status-bar.lua")
local height = StatusBar.height()
local W = 1264
local failures = 0
local function check(ok, message)
    if not ok then failures = failures + 1; print("FAIL " .. message) end
end
local function newBar(reader)
    local window = { handleEvent = function() end }
    shown_window = window
    return StatusBar:new{ width = W, host = window, show_parent = window, reader = reader,
        popups = { status = function() return { wifi = wifi_state, bluetooth = "idle" } end, open = function() end },
        back = function() end, search = function() end }
end
local function frame(status)
    local bb = BB.new(W, height, BB.TYPE_BBRGB32)
    bb:fill(BB.COLOR_WHITE)
    status:paintTo(bb, 0, 0)
    return bb
end
-- Pixels the screen still shows wrong after only the queued regions refresh.
local function stale(before, after)
    local shown = before:copy()
    for _, r in ipairs(dirty) do shown:blitFrom(after, r.x, r.y, r.x, r.y, r.w, r.h) end
    local n = 0
    for y = 0, height - 1 do
        for x = 0, W - 1 do
            if shown:getPixel(x, y):getColorRGB32().r ~= after:getPixel(x, y):getColorRGB32().r then n = n + 1 end
        end
    end
    shown:free()
    return n
end
local STATES = { "connected", "joining", "idle", "off" }

for _, reader in ipairs({ true, false }) do
    local kind = reader and "reader" or "home"
    for _, a in ipairs(STATES) do
        for _, b in ipairs(STATES) do
            if a ~= b then
                local where = string.format("%s %s->%s", kind, a, b)
                -- A Wi-Fi event: only the Wi-Fi slot is redrawn, Bluetooth stays put.
                wifi_state = a
                local status = newBar(reader)
                local before = frame(status)
                local wifi, bt = status.slots[3], status.slots[4]
                local bt_x, wifi_region = bt.icon_x, wifi.region:copy()
                wifi_state = b
                dirty = {}
                status:refreshRadios(true)
                local after = frame(status)
                check(bt.icon_x == bt_x, where .. ": the Bluetooth mark moved " .. (bt.icon_x - bt_x) .. " px")
                check(wifi.region.x == wifi_region.x and wifi.region.w == wifi_region.w,
                    where .. ": the Wi-Fi touch region changed")
                check(#dirty == 1, where .. ": " .. #dirty .. " regions refreshed")
                check(stale(before, after) == 0, where .. ": stale pixels after the event")
                before:free(); after:free(); status:free()

                -- A paint that reads the radios (the audiobook's Bluetooth
                -- manager appeared) while Wi-Fi changed without an event.
                wifi_state = a
                status = newBar(reader)
                before = frame(status)
                wifi_state = b
                status.host.audiobook = { bt_manager = {} }
                dirty = {}
                after = frame(status)
                check(stale(before, after) == 0, where .. ": stale pixels after a paint that read new radios")
                before:free(); after:free(); status:free()
            end
        end
    end
end
assert(failures == 0, failures .. " Wi-Fi mark checks failed")
print("OK kobo-status-bar-wifi")
