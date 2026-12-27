-- run-host:
-- covers: patches/KoboBatteryIcon.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua
-- covers: patches/KoboThemeLoad.lua
-- tier: everyday
-- The battery in the status bar, in a book and at Home: its place and touch area, the statistics it opens, and a
-- repaint of its own region only when the level, the charger or a setting changed. A plug or unplug event reads
-- the battery again a few seconds later, and a number that cannot be rendered leaves the bar working.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ settings = { kobo_theme_bars = false } }
local bar = T.use("status-bar")
local BB, Event = require("ffi/blitbuffer"), require("ui/event")
local StatusBar, power, refreshes, settings, is = bar.StatusBar, bar.power, bar.refreshes, k.settings, bar.is
local Battery, Text = package.loaded.kobo_battery_icon, bar.widgets.TextWidget
local BATTERY, WIFI, BLUETOOTH = 2, 3, 4
local WHITE, INK = { 255, 255, 255 }, { 0, 0, 0 }
package.loaded.logger.warn = function() end -- the mark that fails on purpose logs it
eq(StatusBar.Battery, Battery, "the status bar exports the one battery module")

-- Every text made, with its face: which font the digits use is checked last.
local texts = {}
function Text:init() texts[#texts + 1] = self end
local canvas = BB.new(1264, StatusBar.height(), BB.TYPE_BBRGB32)
for _, reader in ipairs({ false, true }) do
    local kind = reader and "reader: " or "Home: "
    local status = bar.open(reader)
    local slot = status.slots[BATTERY]
    local mark = slot.icon
    check(not slot.label and not slot.label_ink and not slot.icon_name, kind .. "no percentage label beside the battery")
    check(mark.height == StatusBar.pixels(18) and slot.icon_size == mark.height, kind .. "the battery's height")
    check(mark.width <= StatusBar.pixels(62), kind .. "the battery stays within the old icon-and-label budget")
    status:paintTo(canvas, 0, 0)
    check(status.active and mark.look.label == "72" and mark.look.tone == "ink", kind .. "the first paint reads the level")
    eq(status.first_slot, reader and 1 or BATTERY, kind .. "the first mark")
    local left = reader and status.slots[1].region.x + status.slots[1].region.w or 0
    local region = slot.region
    check(region.x == left and slot.icon_x >= left and slot.icon_x + mark.width <= region.x + region.w,
        kind .. "the battery is inside its touch area")
    eq(region.x + region.w, status.slots[WIFI].region.x, kind .. "touch regions still tile")
    check(region.w >= StatusBar.pixels(24), kind .. "the touch area is wide enough")
    local top, third = math.floor((region.h - slot.icon_size) / 2), slot.icon_x + math.floor(mark.width / 3)
    check(is(canvas, third, top + 1, INK) and is(canvas, third, top - 2, WHITE), kind .. "the battery is centered in the bar")
    -- Without power files a tap keeps the native statistics fallback. A hold goes on.
    local x, y = region.x + math.floor(region.w / 2), 40
    bar.settle()
    check(bar.gesture(status, "tap", x, y) and bar.events[1] == "ShowBatteryStatistics", kind .. "a tap uses the fallback")
    eq(#bar.opened, 0, kind .. "and no popup")
    if reader then
        check(not bar.gesture(status, "hold", x, y), "reader: a hold is not taken by the battery")
        -- The same for every mark in a book: a tap is the bar's, a hold goes on.
        local actions = {}
        for i = 1, 8 do
            local mark, ran = status.slots[i], 0
            actions[i], mark.action = mark.action, function() ran = ran + 1 end
            local at = mark.region.x + math.floor(mark.region.w / 2)
            check(mark.region.w > 0 and bar.gesture(status, "tap", at, y) and ran == 1, "reader: the bar takes a tap on mark " .. i)
            check(not bar.gesture(status, "hold", at, y) and ran == 1, "reader: a hold on mark " .. i .. " goes on")
        end
        for i, action in ipairs(actions) do status.slots[i].action = action end
    end

    -- Repaint only when the level, the charging state or a setting changes.
    local function refresh(want, message, change)
        local reads = power.reads
        bar.settle()
        if change then change() end
        status:refresh(true)
        eq(power.reads, reads + 1, kind .. message .. ": one capacity read")
        eq(#refreshes, want, kind .. message .. ": refreshes")
    end
    refresh(0, "an unchanged reading")
    refresh(0, "the same shown level", function() power.level = 72.4 end)
    local wifi_x, bluetooth_x = status.slots[WIFI].icon_x, status.slots[BLUETOOTH].icon_x
    refresh(1, "a new level", function() power.level = 71 end)
    local last = refreshes[1]
    check(last.widget == bar.window and last.mode == "ui" and last.region.x == region.x and last.region.w == region.w
        and last.region.h == StatusBar.height() - 1, kind .. "a level change refreshes the battery region only")
    refresh(0, "the new level again")
    refresh(1, "charging", function() power.charging = true end)
    eq(mark.look.bolt, "lead", kind .. "a bolt while charging")
    refresh(0, "still charging")
    refresh(0, "charging to charged at the same level", function() power.charged = true end)
    check(mark.look.mode == "charged" and mark.look.bolt == "lead", kind .. "charged keeps the bolt")
    for _ = 1, 4 do refresh(0, "flapping at full", function() power.charged = not power.charged end) end
    refresh(0, "still on the charger", function() power.charging, power.charged = false, true end)
    refresh(1, "off the charger", function() power.charging, power.charged = false, false end)
    check(not mark.look.bolt, kind .. "no bolt off the charger")
    refresh(1, "down to 14%", function() power.level = 14 end)
    eq(mark.look.tone, "red", kind .. "14% is red")
    refresh(1, "up to 15%", function() power.level = 15 end)
    eq(mark.look.tone, "ink", kind .. "15% is ink")
    refresh(1, "no level", function() power.level = nil end)
    eq(mark.look.label, "?", kind .. "an unknown level")
    refresh(0, "still no level")
    refresh(1, "full", function() power.level = 100 end)
    eq(mark.look.label, "100", kind .. "a full battery")
    refresh(1, "Soft fill", function() settings.kobo_battery_contrast = "soft" end)
    eq(mark.look.tone, "soft", kind .. "the soft fill")
    refresh(1, "Outlined number", function() settings.kobo_battery_contrast = "outline" end)
    refresh(1, "Icon only", function() settings.kobo_battery_style = "icon" end)
    eq(mark.look.label, nil, kind .. "Icon only has no number")
    refresh(0, "Number contrast in Icon only", function() settings.kobo_battery_contrast = "split" end)
    refresh(1, "an unknown style", function() settings.kobo_battery_style = "bogus" end)
    eq(mark.look.style, "inside", kind .. "an unknown style is the default")
    refresh(0, "the defaults after the fallback", function() settings.kobo_battery_style, settings.kobo_battery_contrast = nil, nil end)
    check(status.slots[WIFI].icon_x == wifi_x and status.slots[BLUETOOTH].icon_x == bluetooth_x,
        kind .. "no level, state or style moves the radio marks")

    -- The plug and unplug events.
    local function tell(event, charging)
        bar.settle()
        power.charging = charging
        status:handleEvent(Event:new(event))
        return #refreshes, mark.look.bolt
    end
    local queued, bolt = tell("Charging", true)
    check(queued == 1 and bolt == "lead", kind .. "a plug event shows the bolt")
    queued, bolt = tell("NotCharging", false)
    check(queued == 1 and not bolt, kind .. "an unplug event removes it")
    -- The Kobo can still report charging right after an unplug: the battery is read again shortly after.
    tell("Charging", true)
    queued, bolt = tell("NotCharging", true)
    check(queued == 0 and bolt == "lead", kind .. "the state is still stale")
    power.charging = false
    k.ui.advance(2)
    check(#refreshes == 1 and not mark.look.bolt, kind .. "the recheck shows the unplugged battery")
    local reads = power.reads
    k.ui.advance(4)
    check(#refreshes == 1 and power.reads == reads + 1, kind .. "a second recheck follows")
    k.ui.advance(4)
    eq(power.reads, reads + 1, kind .. "two rechecks, then the minute tick")

    -- A setting changed elsewhere shows on the next paint and refreshes its region once.
    settings.kobo_battery_style = "icon"
    bar.settle()
    power.reads = 0
    status:paintTo(canvas, 0, 0)
    check(mark.look.style == "icon" and power.reads == 0 and #refreshes == 1 and refreshes[1].region.x == region.x
        and refreshes[1].region.w == region.w, kind .. "a changed setting shows on the next paint")
    status:paintTo(canvas, 0, 0)
    eq(#refreshes, 1, kind .. "a plain repaint queues nothing")
    local image = mark.image
    status:paintTo(canvas, 0, 0)
    eq(mark.image, image, kind .. "repaints reuse the composed mark")
    settings.kobo_battery_style = nil
    status:refresh(true)

    -- A number that cannot be rendered leaves the bar working, with a plain battery.
    local paint = Text.paintTo
    Text.paintTo = function(widget, ...)
        if #widget.text == 1 then error("glyph render failed") end
        return paint(widget, ...)
    end
    power.level = 30
    status:refresh(true)
    local ok, err = pcall(status.paintTo, status, canvas, 0, 0)
    Text.paintTo = paint
    check(ok, kind .. "a glyph that cannot be rendered raises nothing: " .. tostring(err))
    local g, middle = Battery.geometry(mark.height), top + math.floor(mark.height / 2)
    check(mark.failed and is(canvas, slot.icon_x + 1, middle, INK) and is(canvas, slot.icon_x + g.inset + 3, middle, INK)
        and is(canvas, slot.icon_x + g.inset + math.floor(g.fill_w * 0.6), middle, WHITE), kind .. "the bar shows outline and fill")
    power.level = 72
    status:refresh(true)
    status:paintTo(canvas, 0, 0)
    check(not mark.failed and mark.look.label == "72", kind .. "the next level shows the number again")

    bar.hide()
    queued = tell("Charging", true)
    eq(queued, 0, kind .. "a hidden bar is not refreshed")
    power.charging = false
    status:free()
    eq(mark.image, nil, kind .. "the bar frees the battery's image")
end

-- The battery's digits use the bundled bold serif, as the clock does.
local digits, wrong = 0, nil
for _, text in ipairs(texts) do
    if text.face.orig_font ~= "noto/NotoSerif-Bold.ttf" then wrong = text.text end
    if #text.text == 1 then
        digits = digits + 1
        if text.bold or text.padding ~= 0 then wrong = text.text end
    elseif not (text.text == "19:42" and text.bold) then
        wrong = text.text
    end
end
check(digits > 0, "the battery made digits")
eq(wrong, nil, "every digit and the clock use the bold serif")
T.finish()
