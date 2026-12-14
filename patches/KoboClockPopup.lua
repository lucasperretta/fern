-- The status bar owns the minute tick and closes this popup when it leaves.
local BB = require("ffi/blitbuffer")
local Screen = require("device").screen
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local datetime = require("datetime")
local C_ = require("gettext").pgettext
local T = require("ffi/util").template
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Popup = package.loaded.kobo_popup or dofile(directory .. "KoboPopup.lua")
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")
local Clock = Popup:extend{}

-- Percent of the short side, so landscape keeps the same calendar.
function Clock:px(percent)
    return self:u(percent * 4.2)
end

local function calendarDate(now, date)
    -- Use KOReader's localized order, moving the weekday to its own line.
    local format = C_("Date string", "%1 %2 %3 %4")
    if format == "%1 %2 %3 %4" then format = "%2 %3, %4" end
    format = format:gsub("^%%1[,:]?%s*", ""):gsub("%s*%%1$", "")
    return T(format, "", datetime.longMonthTranslation[os.date("%B", now)], date.day, date.year)
end

-- Fit longer translations and the AM/PM suffix before resorting to ellipsis.
function Clock:label(text, size, width, bold)
    local units = size * 4.2
    local widget = self:text(text, units, nil, bold)
    -- Font sizes round to whole points. Measure again after scaling so a
    -- rounding error never costs the last digit or part of the suffix.
    while widget:getSize().w > width do
        units = math.min(units - 1, units * width / widget:getSize().w)
        widget:free()
        if self:u(units) <= 8 * self.font_scale then return self:text(text, units, width, bold) end
        widget = self:text(text, units, nil, bold)
    end
    return widget
end

function Clock:setTime(time)
    if self.time then self.time:free() end
    self.time = self:label(time, 7.65, self:px(22), true)
    self.date_x = self.pad + self.time:getSize().w + self:px(3.2)
end

function Clock:setCalendar(now, date)
    for _, cell in ipairs(self.cells or {}) do cell:free() end
    self.cells = {}
    self.today = date
    local date_width = self.close_x - self.pad - self:px(22 + 3.2)
    self.weekday = self:label(datetime.shortDayOfWeekToLongTranslation[datetime.weekDays[date.wday]],
        3.55, date_width, true)
    self.date = self:label(calendarDate(now, date), 3.15, date_width)
    self.cells[1], self.cells[2] = self.weekday, self.date

    -- Monday = 0. Local noon on day zero of next month avoids counting
    -- seconds across daylight saving changes and includes February 29.
    local first = (date.wday - 2 - (date.day - 1)) % 7
    local days = os.date("*t", os.time{ year = date.year, month = date.month + 1, day = 0, hour = 12 }).day
    local rows = math.ceil((first + days) / 7)
    local height = self:px(24.55 + 3.65) + rows * self.row + self.offset
    local top = math.min(self.bar_bottom + self:px(2.3), self.dimen.h - height)
    self.area = Geom:new{ x = math.floor((self.dimen.w - self.width) / 2), y = top, w = self.width, h = height }

    local column = (self.width - 2 * self.pad) / 7
    local function add(text, index, heading, today)
        local cell = self:label(text, heading and 2.69 or 3.62, math.floor(column) - self:px(0.4), heading or today)
        cell.cx = self.pad + math.floor((index % 7 + 0.5) * column)
        cell.cy = heading and self:px(21) or self:px(24.55) + math.floor((math.floor(index / 7) + 0.5) * self.row)
        cell.heading, cell.today = heading, today
        self.cells[#self.cells + 1] = cell
    end
    for i = 0, 6 do
        add(datetime.shortDayOfWeekTranslation[datetime.weekDays[(i + 1) % 7 + 1]], i, true)
    end
    for day = 1, days do add(tostring(day), first + day - 1, false, day == date.day) end
end

-- The shared × spans 12 of its 24 units. Match the preview's 14-unit
-- stroke in a 4.6% box while keeping the shared touch target.
function Clock:icon(name)
    return Popup.icon(self, name, 4.6 * 4.2 * 14 / 12)
end

-- Keep KoboPopup's modal input, press feedback and dismissal rules. Only
-- the close control is interactive. The calendar has no selectable dates.
function Clock:rebuild()
    local metrics = Popup.closeMetrics()
    self.width, self.pad, self.offset = self:px(72), self:px(4.55), self:px(0.8)
    self.row = self:px(7.6)
    self.close_x = self.width - self:px(6.85) - math.floor(metrics.hit_w / 2)
    self.close_y = self:px(8.44) - math.floor(metrics.hit_h / 2)
    local close = self:control({ id = "close", icon = "x", height = metrics.hit_h,
        run = function() self:close() end }, metrics.hit_w, "plain")
    -- Leave the paper visible through the plain control.
    local frame = close[1]
    frame.background, frame.margin, frame.bordersize = nil, frame.bordersize, 0
    self[1], self.layout, self.selected = close, { { close } }, { x = 1, y = 1 }
    local now = os.time()
    self:setTime(datetime.secondsToHour(now, G_reader_settings:isTrue("twelve_hour_clock")))
    self:setCalendar(now, os.date("*t", now))
end

function Clock:bounds()
    return self.area:copy()
end

function Clock:updateClock(now, time)
    if not self.visible then return end
    local date = os.date("*t", now)
    local changed = date.year ~= self.today.year or date.yday ~= self.today.yday
    if time == self.time.text and not changed then return end
    self:setTime(time)
    if changed then
        local old = self:bounds()
        self:setCalendar(now, date)
        if not self.area:contains(old) then UIManager:setDirty("all", "ui", old) end
        UIManager:setDirty(self, "ui", self:bounds())
    else
        UIManager:setDirty(self, "ui", Geom:new{ x = self.area.x + self.pad, y = self.area.y + self:px(1),
            w = self.close_x - self.pad, h = self:px(14) })
    end
end

local function draw(widget, bb, x, cy, color)
    widget.fgcolor = color
    widget:paintTo(bb, x, cy - math.floor(widget:getSize().h / 2))
end

function Clock:paintTo(bb, x, y)
    local b = self:bounds()
    x, y = x + b.x, y + b.y
    local t = Theme.resolved()
    local rgb = Screen:isColorEnabled() and bb:getType() == BB.TYPE_BBRGB32 and (not t.night or t.hues)
    local rounded = rgb and bb.paintRoundedRectRGB32 or bb.paintRoundedRect
    local radius, border, h = self:px(3), math.max(1, self:px(0.35)), b.h - self.offset
    rounded(bb, x, y + self.offset, b.w, h, Theme.color(t.shadow, rgb), radius)
    rounded(bb, x, y, b.w, h, Theme.color(t.edge, rgb), radius)
    rounded(bb, x + border, y + border, b.w - 2 * border, h - 2 * border, Theme.color(t.paper, rgb), radius - border)
    local ink, muted = Theme.color(t.ink, false), Theme.color(t.muted, false)
    draw(self.time, bb, x + self.pad, y + self:px(8.44), ink)
    draw(self.date, bb, x + self.date_x, y + self:px(10.7), muted)
    -- TextWidget converts color to gray. Use its glyphs as the alpha mask
    -- for the weekday so it retains the palette's label color.
    local size = self.weekday:getSize()
    local mask = BB.new(size.w, size.h, BB.TYPE_BB8)
    mask:fill(BB.COLOR_BLACK)
    self.weekday.fgcolor = BB.COLOR_WHITE
    self.weekday:paintTo(mask, 0, 0)
    local blit = rgb and bb.colorblitFromRGB32 or bb.colorblitFrom
    blit(bb, mask, x + self.date_x, y + self:px(6.42) - math.floor(size.h / 2),
        0, 0, size.w, size.h, Theme.color(t.label, rgb))
    mask:free()
    self[1]:paintTo(bb, x + self.close_x, y + self.close_y)
    local line = rgb and bb.paintRectRGB32 or bb.paintRect
    line(bb, x + self.pad, y + self:px(16), b.w - 2 * self.pad, math.max(1, self:px(0.26)), Theme.color(t.head_line, rgb))
    for i = 3, #self.cells do
        local cell = self.cells[i]
        local cx, cy = x + cell.cx, y + cell.cy
        if cell.today then
            local r = math.floor(self.row / 2)
            local fill = Theme.primaryFill and Theme.primaryFill(t.accent) or t.accent
            rounded(bb, cx - r, cy - r, 2 * r, 2 * r, Theme.color(fill, rgb), r)
        end
        draw(cell, bb, cx - math.floor(cell:getSize().w / 2), cy,
            cell.today and BB.COLOR_WHITE or cell.heading and muted or ink)
    end
    self.painted_bounds = b
end

function Clock:free()
    self.time:free()
    for _, cell in ipairs(self.cells) do cell:free() end
    Popup.free(self)
end

function Clock.open(bar_bottom, closed)
    local popup = Clock:new{ bar_bottom = bar_bottom, closed = closed }
    UIManager:show(popup)
    return popup
end

return Clock
