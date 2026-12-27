-- A snapshot for the battery indicator and Settings. Read the same files
-- as the power device, without changing its cache, timers or charge events.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local UI = require("ui/uimanager")
local Screen = require("device").screen
local Text = require("ui/widget/textwidget")
local Font = require("ui/font")
local time = require("ui/time")
local _ = require("gettext")
local T = require("ffi/util").template
local B = {}
local icons = dir .. "kobo-menu-icons/ink/"
local battery = icons .. "battery.svg"
local floor, max = math.floor, math.max

local function valid(n, limit)
    return type(n) == "number" and n >= 0 and n <= limit
end

local function duration(seconds)
    local minutes = floor(seconds / 60 + 0.5)
    local a, b, first, second = floor(minutes / 60), minutes % 60, _("h"), _("min")
    if minutes >= 1440 then
        local hours = floor(minutes / 60 + 0.5)
        a, b, first, second = floor(hours / 24), hours % 24, _("d"), _("h")
    end
    local parts = {}
    if a > 0 then parts[1] = a .. " " .. first end
    if b > 0 or a == 0 then parts[#parts+1] = b .. " " .. second end
    return table.concat(parts, " ")
end

local function usage(record)
    if not record or not valid(record.percentage, 100) or not valid(record.time, 2^53)
            or (record.time == 0 and record.percentage > 0) then return end
    return { seconds = time.to_s(record.time), used = record.percentage }
end

-- A one-point change can be just the rounding of the two endpoint
-- readings. Don't extrapolate it or an unfinished plug transition.
local function enough(row)
    return row and row.seconds > 0 and row.used >= 2 and row.used <= 100
end

local function estimate(row, level)
    if enough(row) and level and level > 0 then
        return duration(row.seconds * level / row.used)
    end
end

-- Stock saves absolute differences. Only the original endpoints tell a
-- rise from a drop. Retain proof for this charge in memory, never in the
-- settings file. A reset or a new plug cycle replaces the charging row.
local function lastCharge(stat)
    local charge = stat.fern_charge
    if charge and charge.record == stat.charging then return charge end
end

local function chargeInterval(stat, first, level, stamp)
    if not first or first == stat.fern_idle_sample or not valid(stamp, 2^53)
            or not valid(first.timestamp, stamp) or not valid(first.percentage, 100)
            or not valid(level, 100) then return end
    local seconds = time.to_s(stamp - first.timestamp)
    local gain = level - first.percentage
    local previous = lastCharge(stat)
    if previous and previous.last ~= first then previous = nil end
    -- Repeated samples must not restart the 30 seconds since the last gain.
    if previous and gain == 0 and stamp - previous.gained_at < time.s(30) then
        return { used = previous.used, seconds = previous.seconds, gained_at = previous.gained_at }
    end
    -- Check each interval before combining it. Allow one point for
    -- rounding at the upper limit, since a failed first read can look like zero.
    if seconds <= 0 or gain * 3600 < 8 * seconds then return end
    if (gain - 1) * 3600 > 90 * seconds then return end
    if previous then
        gain, seconds = gain + previous.used, seconds + previous.seconds
    end
    return { used = gain, seconds = seconds, gained_at = stamp }
end

function B.recordCharge(stat, first)
    local last = stat.charging_state
    if not last then return end
    local charge = chargeInterval(stat, first, last.percentage, last.timestamp)
    if charge then
        charge.record, charge.last = stat.charging, last
        stat.fern_charge = charge
    end
end

local function history(s, stat)
    local awake, sleep = usage(stat.awake), usage(stat.sleeping)
    local plugged = s.status ~= "Discharging"
    local sample = stat.awake_state
    if plugged then sample = stat.charging_state end
    local now = time.boottime_or_realtime_coarse()
    local current = s.level and s.known and stat.was_charging == plugged and not stat.was_suspending
        and sample and valid(sample.timestamp, now) and valid(sample.percentage, 100)
    local charge = lastCharge(stat)
    if plugged then
        if current and (not s.charging or s.level < sample.percentage) then
            stat.fern_idle_sample = sample
        end
        if sample and sample == stat.fern_idle_sample then current = false end
        if s.charging then
            charge = current and chargeInterval(stat, sample, s.level, now) or nil
        end
    elseif current and awake then
        -- Include the open interval on a copy, without sampling again.
        local change = sample.percentage - s.level
        local elapsed = time.to_s(now - sample.timestamp)
        if change < 0 or change > 0 and elapsed == 0 or awake.used + change > 100 then
            current = false
        else
            awake.seconds, awake.used = awake.seconds + elapsed, awake.used + change
        end
    end
    if awake and sleep then
        local total = { seconds = awake.seconds + sleep.seconds, used = awake.used + sleep.used }
        if total.seconds >= 30 and total.used <= 100 then
            s.columns = {awake, sleep, total}
            s.total = total
        end
    end
    if enough(charge) and charge.seconds >= 30 then s.charge = charge end
    -- Even when an unsigned total cannot be shown, its owner can clear it.
    local recorded = usage(stat.charging)
    s.hasChargeHistory = s.charge ~= nil or recorded and recorded.seconds >= 30 and recorded.used > 0
    if current and not plugged and s.total and s.total.used+s.level > 100 then current = false end
    s.current = current
    if not s.level then
        s.reason = _("The Kobo did not report a level.")
    elseif not s.known then
        s.reason = _("The Kobo did not report a charging state.")
    elseif not s.total then
        s.reason = _("No use recorded since the last charge.")
    elseif not current or not enough(s.total) then
        s.reason = _("Not enough use yet to work out the time left.")
    end
end

function B.snapshot(power, stat)
    -- getCapacityHW reports zero for an unreadable file. isCharging
    -- means plugged in, even for Full and Not charging.
    local ok, level = pcall(power.unchecked_read_int_file, power, power.batt_capacity_file)
    if not ok or not valid(level, 100) then level = nil end
    local read, status = pcall(power.read_str_file, power, power.is_charging_file)
    if not read then status = nil end
    local charging = status == "Charging"
    local full = status == "Full" or status == "Not charging" and level == 100
    local idle = status == "Not charging" and not full
    local s = { level = level, status = status, known = charging or full or idle or status == "Discharging",
        answer = level and level.."%" or "?", label = _("Charge"), charging = charging }
    s.state = not level and _("Charge unavailable") or full and _("Charged · On the cable")
        or idle and _("On the cable · Not charging") or charging and _("Charging")
        or not s.known and _("Charging state unavailable") or level < 15 and _("Low battery") or _("On battery")
    if not stat then
        if level and level >= 15 and status == "Discharging" then s.state = _("Statistics are off") end
        s.note = level and _("Turn on the Battery statistics plugin to see use and time left.")
            or _("The Kobo did not report a level.")
        return s
    end
    history(s, stat)
    if not level or not s.known then
        s.note = s.reason
        return s
    end
    local plugged = charging or full or idle
    local row = s.total
    if plugged then row = s.charge end
    if charging and not row then return s end
    if row then
        local label = charging and _("During this charge") or plugged and _("During last charge") or _("Since last charge")
        s.use = T(_("%1: %2 · %3"), label, (plugged and "+" or "−")..row.used.."%", duration(row.seconds))
    end
    local left = s.current and level > 0 and not full and not idle and estimate(row, charging and 100-level or level)
    if left then
        s.label = charging and _("Estimated time for charging") or _("Estimated remaining time")
        s.answer, s.state = left, level.."% · "..s.state
    elseif not row then
        s.note = plugged and _("No charge recorded yet. Times appear as it charges.")
            or _("No use recorded yet. Times appear after reading for a while.")
    elseif not plugged and level > 0 then
        s.note = _("Not enough use yet to work out the time left.")
    end
    return s
end

local function footer(win, x, y, width, m, id, icon, text, run)
    local size = m.button + m.gap
    local box = win:box(text, m.button, width-2*(size+m.gap))
    local h = max(m.close, box:getSize().h + m.gap)
    win:rect(x, y, width, m.line, "rule")
    y = y + m.corner
    win:icon(icons..icon..".svg", size, x, y+(h-size)/2)
    win:place(box, x+size+m.gap, y+(h-box:getSize().h)/2)
    win:icon(icons.."arrow.svg", size, x+width-size, y+(h-size)/2, "ink")
    win:target(id, x, y, width, h, run)
    return y+h
end

local function summary(win, x, y, width, m, s, open)
    local top = y
    local function line(text, size, opts)
        local box = win:box(text, size, width, opts)
        win:place(box, x, y)
        y = y + box:getSize().h
    end
    y = y + m.gap
    line(s.label, m.text)
    -- The smaller units share the numerals' baseline.
    local parts, span, baseline, descent = {}, 0, 0, 0
    for word in s.answer:gmatch("%S+") do
        local unit = not word:find("[%d?]")
        local px = m.title * (unit and 1.1 or 2.3)
        local glyph = Text:new{ text=word, fgcolor=win:color("ink"),
            face=Font:getFace("tfont", floor(px*100/Screen:scaleBySize(100)+0.5)) }
        local dim, base = glyph:getSize(), glyph:getBaseline()
        if span > 0 then span = span + (unit and m.corner or m.top) end
        parts[#parts+1] = { glyph=glyph, left=span, base=base }
        span = span + dim.w
        baseline, descent = max(baseline, base), max(descent, dim.h-base)
    end
    if span > width then
        for _, part in ipairs(parts) do part.glyph:free() end
        line(s.answer, m.title, {bold=true})
    else
        for _, part in ipairs(parts) do win:place(part.glyph, x+part.left, y+baseline-part.base) end
        y = y + baseline + descent
    end
    line(s.state, m.text, {fg = "muted"})
    if s.use then line(s.use, m.text, {fg = "muted"}) end
    if s.note then line(s.note, m.text, {fg = "muted"}) end
    y = y + m.gap
    if open then y = footer(win, x, y, width, m, "stats", "stats", _("Battery statistics"), open) end
    return y + m.gap - top
end

local function tableBody(win, x, y, width, m, s, clear, back)
    local top = y
    local landscape = Screen:getWidth() > Screen:getHeight()
    local size = m.text - (landscape and 3 or 2)*m.line
    local function row(cells, bold, height, rule)
        local boxes, h = {}, height
        for i, cell in ipairs(cells) do
            local box = win:box(cell[1], size, cell[2]-m.line*2, {bold = bold, align = i == 1 and "left" or "right"})
            boxes[i] = box
            h = max(h, box:getSize().h + (landscape and m.line or m.gap))
        end
        local left = x
        for i, box in ipairs(boxes) do
            win:place(box, left, y+(h-box:getSize().h)/2)
            left = left + cells[i][2]
        end
        y = y + h
        if rule then win:rect(x, y-m.line, width, m.line, rule) end
    end
    -- The statistics subpage has a Back arrow as well as the frame's ×.
    local title = win:box(_("Battery statistics"), m.title, width-2*m.close, {bold=true})
    local sub = s.level and win:box(T(_("Charge %1%"), s.level), size, width-2*m.close, {fg="muted"})
    local h = max(m.head, title:getSize().h + (sub and sub:getSize().h or 0) + m.gap)
    win:place(title, x+m.close, y+m.gap/2)
    if sub then win:place(sub, x+m.close, y+m.gap/2+title:getSize().h) end
    win:icon(icons.."back.svg", floor(m.close/2), x, y+h/2-m.close/4, "ink")
    win:target("back", m.edge, y, m.close, h, back)
    win:icon("x", floor(m.close/2), x+width-m.close/2, y+h/2-m.close/4, "ink")
    win:target("close", x+width+m.inset-m.close, y, m.close, h, function() win:close() end)
    y = y + h
    win:rect(m.edge, y-m.line, width+2*m.inset, m.line, "line")
    if s.columns then
        y = y + m.gap
        row({{_("Since last charge"), width}}, true, m.text*2)
        local col = floor(width/4)
        local function values(label, fn, rule)
            local cells = {{label, width-3*col}}
            for i, v in ipairs(s.columns) do cells[i+1] = {fn(v, i), col} end
            row(cells, label == "", size*2 + (landscape and m.gap/2 or m.gap), rule)
        end
        local names = {_("Awake"), _("Sleeping"), _("Total")}
        values("", function(_, i) return names[i] end, "line")
        values(_("Time"), function(v) return duration(v.seconds) end, "rule")
        values(_("Used"), function(v) return v.used.."%" end, "rule")
        values(_("Per hour"), function(v)
            return enough(s.total) and v.seconds > 0 and string.format("%.1f%%", 3600*v.used/v.seconds) or "—"
        end, "rule")
        values(_("Time left"), function(v) return s.current and estimate(v, s.level) or "—" end)
    end
    if s.reason then row({{s.reason, width}}, false, m.height) end
    if s.charge then
        local first = floor(width*0.43)
        win:rect(x, y, width, m.line, "rule")
        row({{s.charging and _("This charge") or _("Last charge"), first},
            {"+"..s.charge.used.."% · "..duration(s.charge.seconds), width-first}}, false, m.text*2)
    end
    if s.columns or s.hasChargeHistory then
        y = footer(win, x, y+m.gap, width, m, "clear", "trash", _("Clear battery history…"), clear)
    end
    return y + m.gap - top
end

function B.open(host, power, direct)
    local plugin = host.batterystat
    local stat = plugin and plugin.stat and plugin:stat()
    if stat and type(stat.resetAll) ~= "function" then return end
    local s = B.snapshot(power, stat)
    local window, question, pending
    local anchor = stat and stat.awake_state
    local function update()
        if window.closed then return end
        local updated = B.snapshot(power, stat)
        local sample = stat and stat.awake_state
        if updated.level == s.level and updated.status == s.status and sample == anchor
                and updated.answer == s.answer and updated.use == s.use and updated.reason == s.reason
                and updated.note == s.note and updated.current == s.current
                and updated.hasChargeHistory == s.hasChargeHistory then return end
        s, anchor = updated, sample
        if question then question:close() end
        window:refresh()
    end
    -- Broadcast visits the top window before the plugin underneath it.
    -- Move the existing read after the broadcast, coalescing plug and wake.
    local function afterEvent(self)
        if pending or self.closed then return end
        pending = function()
            pending = nil
            if self == window and not self.closed then update() end
        end
        UI:nextTick(pending)
    end
    local function show(details)
        if window then window:close() end
        local function back() show(false) end
        local function clear()
            if question or window.closed then return end
            local previous, sample = stat.awake, stat.awake_state
            question = W.question{ kind = "status", title = _("Clear battery history?"), icon = battery,
                consequence = _("Deletes the time and use since the last charge, and the figures of the last charge. The charge itself doesn’t change."),
                onClose = function() question = nil end,
                primary = W.primary(_("Clear"), function()
                    if window.closed or host.batterystat ~= plugin or plugin:stat() ~= stat
                            or stat.awake ~= previous or stat.awake_state ~= sample then return end
                    stat:resetAll()
                    s, anchor = B.snapshot(power, stat), stat.awake_state
                    window.focus = nil
                    window:refresh()
                end) }
        end
        local spec = { kind = "battery", onClose = function()
            if pending then UI:unschedule(pending); pending = nil end
            if B.update == update then B.update = nil end
            if question then question:close() end
        end }
        if details then
            -- The wide table uses 528 units at the gallery's 420-unit
            -- short side. Let the frame resolve width again on rotation.
            setmetatable(spec, { __index = function(_, key)
                if key == "width" and Screen:getWidth() > Screen:getHeight() then
                    return floor(Screen:getHeight()*528/420 + 0.5)
                end
            end })
            spec.buildBody = function(w,x,y,width,m) return tableBody(w,x,y,width,m, s, clear, back) end
        else
            spec.title, spec.icon = _("Battery"), battery
            local open = stat and function() show(true) end
            spec.buildBody = function(w,x,y,width,m) return summary(w,x,y,width,m, s, open) end
        end
        window = W.frame(spec)
        if details and not direct then window.cancel = back end
        B.update = update
        window.onCharging, window.onNotCharging, window.onResume = afterEvent, afterEvent, afterEvent
        UI:show(window)
        return window
    end
    return show(direct and stat)
end

package.loaded.fern_battery_window = B
return B
