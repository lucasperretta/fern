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
function Text:getBaseline() return math.floor(self.dimen.h * 0.7) end
function Text:paintTo(bb, x, y)
    local top = y + math.floor(self.dimen.h * 0.3)
    bb:paintRect(x, top, self.dimen.w, self.block, BB.COLOR_BLACK)
    if self.face.name == "noto/NotoSerif-Bold.ttf" then
        bb:paintRect(x - 2, top - 1, 2, 1, BB.Color8(0xf0))
    elseif self.text:match("^ [AP]M$") then
        bb:paintRect(x + self.dimen.w, top + self.block, 2, 1, BB.Color8(0xe0))
    end
end
package.loaded["ui/widget/textwidget"] = Text

local dirty, modes, shown_window, press_timeout = {}, {}, nil, nil
local delays = {}
package.loaded["ui/uimanager"] = {
    setDirty = function(_, _, mode, region) dirty[#dirty + 1] = region; modes[#modes + 1] = mode end,
    scheduleIn = function(_, seconds, callback)
        if seconds == 0.9 then press_timeout = callback end
        delays[callback] = seconds
    end,
    unschedule = function(_, callback)
        if callback == press_timeout then press_timeout = nil end
        delays[callback] = nil
    end,
    isWidgetShown = function(_, window) return window == shown_window end,
    nextTick = function() end, show = function() end,
}
local Geom = {}
function Geom:new(o)
    function o:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
    function o:contains(p)
        return self.x <= p.x and p.x < self.x + self.w and self.y <= p.y and p.y < self.y + self.h
    end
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
local clock_text, twelve_text = "19:42", "12:59 PM"
package.loaded.datetime = { secondsToHour = function(_, twelve) return twelve and twelve_text or clock_text end,
    secondsToDate = function() return "date" end }
local INSET = { ["lucide-fine/bluetooth-idle"] = 16, ["lucide-fine/moon"] = 5 }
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
    sync = { "book-action-sync" }, ["sync-failed"] = { "sync-warning" },
    download = { "book-action-download" }, timer = { "menu/timer" }, ["ssh-on"] = { "ssh-terminal" },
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
    if screen.night_mode then bb:setInverse(1) end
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

-- A long time still leaves room for the full sign in a portrait book panel.
local home_centers = { false, 110, 266, 378, 632, 886, 1020, 1154 }
local book_centers = { 68, 231, 365, 456, 632, 886, 1020, 1154 }
for _, width in ipairs({ 1264, 1680 }) do
    W = width
    screen.getWidth = function() return W end
    screen.getHeight = function() return W == 1264 and 1680 or 1264 end
    for _, reader in ipairs({ false, true }) do
        for _, twelve in ipairs({ false, true }) do
            settings.twelve_hour_clock = twelve
            Sign.show{ kind = "timer" }
            local status = newBar(reader)
            frame(status):free()
            local slots = status.slots
            local clock = slots[5]
            assert(clock.label.text == (twelve and "12:59" or "19:42") )
            assert((clock.period and clock.period.text or false) == (twelve and "PM" or false))
            local edge = 0
            for _, i in ipairs({ 1, 2, 3, 4, 5, 9, 6, 7, 8 }) do
                local slot = slots[i]
                if i >= status.first_slot then
                    local r = slot.region
                    assert(r.x >= edge and r.w >= StatusBar.pixels(24))
                    edge = r.x + r.w
                    local ink = slot.icon_ink or slot.label_ink
                    local x = slot.icon_x or slot.label_x
                    assert(x + ink.left >= r.x and x + ink.right <= edge)
                    local center = x + (ink.left + ink.right) / 2
                    assert(status:slotAt({ x = center, y = 30 }) == slot)
                    if i ~= 9 and not (i == 5 and twelve) then
                        local centers = reader and book_centers or home_centers
                        local target = i == 5 and W / 2 or centers[i] + (i > 5 and W - 1264 or 0)
                        assert(math.abs(center - target) < 2, "status bar center " .. i)
                    end
                    local chip = status:pressChip(slot, r.h)
                    assert(chip.y >= 0 and chip.y + chip.h <= r.h)
                    if slot.icon and i ~= 2 and i ~= 9 then
                        assert(chip.x + chip.w / 2 == center, "press background follows visible icon")
                    end
                end
            end
            assert(edge == W and (not reader or slots[1].icon_name == "home"))
            local sign = slots[9]
            assert(sign.icon and not sign.label, "notice only paints its icon")
            assert(sign.icon_x >= sign.region.x and sign.icon_x + sign.icon_size <= slots[6].region.x)
            status:free()
            Sign.clear()
        end
    end
end
W, settings.twelve_hour_clock = 1264, false

do
    local status = newBar(false)
    local before = frame(status)
    dirty, modes = {}, {}
    status.slots[5].action()
    local after = frame(status)
    check(status.slots[9].label.text == "date", "the clock did not show the date in the sign slot")
    check(#dirty == 1 and stale(before, after) == 0, "showing the date did not repaint just the sign slot")
    Sign.show{ kind = "timer" }
    check(not Sign.current.expire, "an event under the date was marked seen")
    status.slots[9].action()
    check(status.slots[9].sign.kind == "timer", "closing the date lost the pending timer sign")
    Sign.clear()
    before:free(); after:free(); status:free()
end

do
    local status = newBar(false)
    local tapped = 0
    Sign.show{ kind = "usb", glyph = "usb-data", text = "USB", persistent = true,
        on_tap = function() tapped = tapped + 1 end }
    local before = frame(status)
    status:refresh(true, true)
    check(status.slots[9].sign.kind == "usb", "the USB action stays available")
    Sign.show{ kind = "sync" }
    check(status.slots[9].sign.kind == "sync", "a live notice can temporarily replace USB")
    status.slots[9].action()
    check(status.slots[9].sign.kind == "usb", "USB returns when the notice clears")
    status.slots[9].action()
    status.slots[9].action()
    check(tapped == 2, "tapping the USB action keeps it available")
    Sign.clear("usb")
    check(not status.slots[9].sign, "unplugging clears the USB icon")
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

        Sign.show{ kind = kind }
        before = frame(status)
        local expire = Sign.current.expire
        check(delays[expire] == (kind == "sync-failed" and 10 or 5), where .. ": notice timeout")
        dirty, modes = {}, {}
        expire()
        after = frame(status)
        check(Sign.current == nil, where .. ": the notice stayed past its timeout")
        check(#dirty == 1 and dirty[1].h < height, where .. ": expiry refreshes only the icon")
        check(stale(before, after) == 0, where .. ": stale pixels after expiry")
        before:free(); after:free(); status:free()
    end
end

local function gesture(widget, name, pos)
    widget:handleEvent{ handler = "onGesture", args = { { ges = name, pos = pos } } }
end

for _, width in ipairs({ 1264, 1680 }) do
    W = width
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        local status = newBar(false)
        local before = frame(status)
        local slot = status.slots[6]
        local chip = status:pressChip(slot, slot.region.h)
        assert(chip.x < slot.region.x, "the centered Screen background crosses the touch edge")
        local outside = { x = slot.region.x - 1, y = chip.y + math.floor(chip.h / 2) }
        dirty = {}
        gesture(status, "touch", outside)
        assert(#dirty == 0, "the press background does not enlarge the touch target")
        local inside = { x = slot.region.x, y = outside.y }
        for _, clear in ipairs({
            function() gesture(status, "release", inside) end,
            function() press_timeout() end,
            function() status:handleEvent{ handler = "onSuspend" } end,
        }) do
            dirty = {}
            gesture(status, "touch", inside)
            local pressed = frame(status)
            local r = assert(dirty[1])
            assert(#dirty == 1 and r.x == chip.x and r.y == chip.y and r.w == chip.w and r.h == chip.h)
            assert(stale(before, pressed) == 0, "Screen touch refresh covers its rounded background")
            dirty = {}
            assert(stale(before, pressed) > 0, "Screen touch shows feedback")
            clear()
            assert(not press_timeout and #dirty == 1 and stale(pressed, before) == 0,
                "release, timeout and suspend restore the entire Screen background")
            pressed:free()
        end
        before:free()
        status:free()
    end
end
W, screen.night_mode = 1264, false

local function clockTick(before, status, width, left, right)
    dirty, modes = {}, {}
    status:refresh(true, true)
    local after = frame(status)
    local r = assert(dirty[1])
    assert(#dirty >= 1 and #dirty <= 2 and modes[1] == "ui" and stale(before, after) == 0)
    if width then
        assert(r.w < width and r.h < height / 2, "a tick refreshes ink instead of the full clock slot")
        assert(r.x <= left and r.x + r.w >= right, "the clock's antialiased bearings are refreshed")
    end
    before:free()
    return after
end

do
    settings.twelve_hour_clock = true
    local status = newBar(true)
    local before = frame(status)
    local clock = status.slots[5]
    local old_period_x = clock.period_x
    twelve_text = "1:00 AM"
    before = clockTick(before, status)
    assert(clock.period.text == "AM" and clock.period_x == old_period_x)
    Sign.show{ kind = "sync-failed" }
    before:free()
    before = frame(status)
    local sign = status.slots[9]
    local old_sign_x = sign.icon_x
    twelve_text = "10:00 AM"
    before = clockTick(before, status)
    assert(sign.icon_x == old_sign_x and clock.period_x == old_period_x and Sign.current,
        "the notice and AM keep their positions when the hour gains a digit")
    assert(#dirty == 1 and dirty[1].x + dirty[1].w < clock.period_x, "an ordinary tick only updates the digits")
    before:free()
    status:free()
    Sign.clear()
    settings.twelve_hour_clock = false
end

do
    settings.twelve_hour_clock = true
    twelve_text = " 9.58 a. m."
    local status = newBar(false)
    frame(status):free()
    local clock = status.slots[5]
    assert(clock.label.text == "9.58" and clock.period.text == "a. m."
        and clock.period:getSize().w <= 65, "localized clock suffix fits its fixed position")
    twelve_text = "오전 9:58분"
    status:refresh(true)
    assert(clock.label.text == twelve_text and not clock.period, "a localized prefix format stays whole")
    status:free()
    settings.twelve_hour_clock = false
end

do
    local status = newBar(false)
    Sign.show{ kind = "timer" }
    frame(status):free()
    local old_window = shown_window
    shown_window = nil
    Sign.current.expire()
    check(status.slots[9].sign ~= nil, "the hidden bar missed the expiry event")
    shown_window = old_window
    frame(status):free()
    check(status.slots[9].sign == nil, "the returning bar removes the expired notice")
    status:free()
end

do
    local Press = dofile(patches .. "/KoboPressFeedback.lua")
    Press.zone = "library"
    local Button = base:extend{}
    function Button:init()
        self.image = Icon:new{ icon = "more", width = 59, height = 59 }
        function self.image:paintTo(bb, x, y)
            self.dimen = { x = x, y = y }
            bb:paintRect(x + 12, y + 4, 39, 50, BB.COLOR_BLACK)
        end
    end
    function Button:paintTo(bb, x, y)
        self.dimen = Geom:new{ x = x, y = y, w = 114, h = height }
        self.image:paintTo(bb, x + 22, y + 29)
    end
    function Button:handleEvent(event)
        if event.handler == "onGesture" and event.args[1].ges == "tap" then self.callback() end
    end
    shown_window = {}
    local taps = 0
    local button = Press.icon(Button, { show_parent = shown_window, enabled = true, callback = function() taps = taps + 1 end })
    local function footer(x)
        local bb = BB.new(W, height, BB.TYPE_BBRGB32)
        bb:fill(BB.Color8(0xd0))
        button:paintTo(bb, x or 30, 0)
        return bb
    end
    local before = footer()
    dirty = {}
    local pos = { x = 31, y = 1 }
    gesture(button, "touch", pos)
    local pressed = footer()
    local r = assert(dirty[1])
    assert(#dirty == 1 and r.x + r.w / 2 == 30 + 22 + 12 + 39 / 2)
    assert(r.y + r.h / 2 == 29 + 4 + 50 / 2 and r.w < button.dimen.w and r.h < button.dimen.h)
    assert(stale(before, pressed) == 0 and taps == 0)
    assert(pressed:getPixel(r.x, r.y):getColor8().a == before:getPixel(r.x, r.y):getColor8().a,
        "the corner of the Home footer press stays clear")
    dirty = {}
    gesture(button, "tap", pos)
    assert(taps == 1 and #dirty == 1 and stale(pressed, before) == 0)
    gesture(button, "touch", pos)
    dirty = {}
    local moved = footer(33)
    assert(not press_timeout and #dirty == 1 and dirty[1].x == r.x and dirty[1].w == r.w,
        "a moving control clears the former press background")
    dirty = {}
    local unpressed = footer(33)
    assert(stale(moved, unpressed) == 0)
    moved:free()
    unpressed:free()
    footer():free()
    gesture(button, "touch", pos)
    dirty = {}
    button:free()
    assert(not press_timeout and #dirty == 1 and stale(pressed, before) == 0)
    before:free()
    pressed:free()
end
assert(failures == 0, failures .. " sign checks failed")
print("OK fern-consistency-sign")
