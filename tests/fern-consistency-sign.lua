-- run-host: {patches} {stock} {tmp}
-- LuaJIT <test> <patches directory> <KOReader directory> <empty directory>
-- The status-bar sign (kobo-status-bar.lua, package.loaded.kobo_status_sign):
--   * each kind shows a glyph Fern already uses (IC2: the sync arrows, the
--     download arrow, the sleep timer; a failure adds the warning badge), and
--     every glyph file it names exists;
--   * Sign.show and Sign.clear repaint only the sign's slot, with one "ui"
--     rectangle, and never move another mark;
--   * on the minute tick, the clock and a leaving sign refresh as one
--     rectangle (never two side by side);
--   * the screen shows no stale pixels after those refreshes.
-- Painted with KOReader's Lua blitter; widgets are stand-ins.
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

local dirty, modes, shown_window = {}, {}, nil
package.loaded["ui/uimanager"] = {
    setDirty = function(_, _, mode, region) dirty[#dirty + 1] = region; modes[#modes + 1] = mode end,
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
local clock_text = "19:42"
package.loaded.datetime = { secondsToHour = function() return clock_text end,
    secondsToDate = function() return "date" end }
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
local Sign = package.loaded.kobo_status_sign
assert(Sign and Sign.show and Sign.clear, "the sign module")
local height = StatusBar.height()
local W = 1264
local failures = 0
local function check(ok, message)
    if not ok then failures = failures + 1; print("FAIL " .. message) end
end

-- ── Glyphs: existing ones only ──────────────────────────────────────────
local EXPECT = {
    sync = { "book-action-sync" }, ["sync-failed"] = { "book-action-sync", "book-action-warning" },
    download = { "book-action-download" }, timer = { "menu/timer" },
}
local function file(name)
    local row = name:match("^menu/(.+)$")
    return row and (patches .. "/kobo-menu-icons/ink/" .. row .. ".svg") or (patches .. "/kobo-popup-icons/" .. name .. ".svg")
end
for kind, want in pairs(EXPECT) do
    local k = Sign.kinds[kind]
    check(k and k.glyph == want[1] and k.badge == want[2], kind .. ": not the existing glyph " .. want[1])
    for _, name in ipairs(want) do
        local f = io.open(file(name))
        check(f ~= nil, kind .. ": no glyph file " .. name)
        if f then f:close() end
    end
end
for kind in pairs(Sign.kinds) do check(EXPECT[kind], "an unchecked sign kind " .. kind) end
local p = io.popen("ls '" .. patches .. "/kobo-popup-icons'")
for name in p:lines() do check(not name:match("^sign%-"), "a sign-only glyph is back: " .. name) end
p:close()

local function newBar(reader)
    local window = { handleEvent = function() end }
    shown_window = window
    return StatusBar:new{ width = W, host = window, show_parent = window, reader = reader,
        popups = { status = function() return { wifi = "connected", bluetooth = "idle" } end, open = function() end },
        back = function() end, search = function() end }
end
local function frame(status)
    local bb = BB.new(W, height, BB.TYPE_BBRGB32)
    bb:fill(BB.COLOR_WHITE)
    status:paintTo(bb, 0, 0)
    return bb
end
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
local function marks(status)
    local xs = {}
    for i, slot in ipairs(status.slots) do if i ~= 9 then xs[i] = slot.icon_x or slot.label_x or -1 end end
    return xs
end
local function same(a, b)
    for i, x in pairs(a) do if b[i] ~= x then return false end end
    return true
end

do
    local status = newBar(false)
    local before = frame(status)
    dirty, modes = {}, {}
    status.slots[5].action()
    local after = frame(status)
    check(status.slots[9].label.text == "date", "the clock did not show the date in the sign slot")
    check(#dirty == 1 and stale(before, after) == 0, "showing the date did not repaint just the sign slot")
    Sign.show{ kind = "timer" }
    check(not Sign.current.seen_at, "an event under the date was marked seen")
    status.slots[9].action()
    check(status.slots[9].label.text == Sign.kinds.timer.text, "closing the date lost the pending timer sign")
    Sign.clear()
    before:free(); after:free(); status:free()
end

do
    local status = newBar(false)
    local tapped = 0
    local usb_text = "USB"
    Sign.show{ kind = "usb", text = usb_text, persistent = true, on_tap = function() tapped = tapped + 1 end }
    local before = frame(status)
    if Sign.current then Sign.current.seen_at = os.time() - 31 end
    status:refresh(true, true)
    check(status.slots[9].label and status.slots[9].label.text == usb_text, "the USB action expired on a clock tick")
    Sign.show{ kind = "sync" }
    check(status.slots[9].label.text == usb_text, "sync displaced the USB action")
    status.slots[9].action()
    status.slots[9].action()
    check(tapped == 2, "tapping the USB action consumed it")
    Sign.clear("usb")
    check(status.slots[9].label and status.slots[9].label.text == Sign.kinds.sync.text, "unplugging lost a pending sign")
    Sign.clear()
    before:free(); status:free()
end

for _, reader in ipairs({ true, false }) do
    for _, kind in ipairs({ "sync", "sync-failed", "download", "timer" }) do
        local where = (reader and "reader " or "home ") .. kind
        Sign.clear()
        local status = newBar(reader)
        local before = frame(status)
        local xs = marks(status)
        dirty, modes = {}, {}
        Sign.show{ kind = kind }
        local after = frame(status)
        check(#dirty == 1 and modes[1] == "ui", where .. ": the sign queued " .. #dirty .. " refreshes")
        local slot = status.slots[9]
        local r = dirty[1]
        check(r and r.x >= slot.region.x - 1 and r.x + r.w <= slot.region.x + slot.region.w + 1,
            where .. ": the refresh reaches beyond the sign's slot")
        check(same(xs, marks(status)), where .. ": another mark moved")
        check(stale(before, after) == 0, where .. ": stale pixels after the sign came")
        before:free(); after:free()

        -- Tapped away (Sign.clear): its slot only.
        before = frame(status)
        dirty, modes = {}, {}
        Sign.clear(kind)
        after = frame(status)
        check(#dirty == 1, where .. ": clearing queued " .. #dirty .. " refreshes")
        check(stale(before, after) == 0, where .. ": stale pixels after the sign left")
        before:free(); after:free()

        -- The minute tick: the clock changes and a sign seen long enough
        -- leaves, in one rectangle.
        Sign.show{ kind = kind }
        before = frame(status)
        Sign.current.seen_at = os.time() - 31
        clock_text = clock_text == "19:42" and "19:43" or "19:42"
        dirty, modes = {}, {}
        status:refresh(true, true)
        after = frame(status)
        check(Sign.current == nil, where .. ": the sign stayed past its time")
        check(#dirty == 1, where .. ": the tick queued " .. #dirty .. " refreshes for the clock and the sign")
        check(stale(before, after) == 0, where .. ": stale pixels after the tick")
        before:free(); after:free(); status:free()
    end
end
assert(failures == 0, failures .. " sign checks failed")
print("OK fern-consistency-sign")
