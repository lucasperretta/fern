local BB = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Range = require("ui/gesturerange")
local Focus = require("ui/widget/focusmanager")
local Input = require("ui/widget/container/inputcontainer")
local Frame = require("ui/widget/container/framecontainer")
local Center = require("ui/widget/container/centercontainer")
local Scroll = require("ui/widget/container/scrollablecontainer")
local Horizontal = require("ui/widget/horizontalgroup")
local Vertical = require("ui/widget/verticalgroup")
local HSpace = require("ui/widget/horizontalspan")
local VSpace = require("ui/widget/verticalspan")
local Icon = require("ui/widget/iconwidget")
local Image = require("ui/widget/imagewidget")
local Line = require("ui/widget/linewidget")
local Text = require("ui/widget/textwidget")
local Box = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Press = dofile(directory .. "KoboPressFeedback.lua")
Press.zone = "popup" -- the theme's "Where colors apply" (the Home sheets extend this popup)
local Popup = Focus:extend{ modal = true, covers_header = true }
local Control = Input:extend{}

local function rect(x, y, w, h)
    return Geom:new{ x = x, y = y, w = w, h = h }
end

local function round(n)
    return math.floor(n + 0.5)
end

local function gesture(name, bounds)
    return { Range:new{ ges = name, range = bounds } }
end

function Control:init()
    self.dimen = rect(0, 0, self.width, self.height)
    self.ges_events.Activate = gesture("tap", self.dimen)
    if self.slider then
        self.ges_events.Slide = gesture("pan", self.dimen)
        -- Pan release can be outside the thumb's original target.
        self.ges_events.EndSlide = gesture("pan_release", self.owner.dimen)
        self.ges_events.SwipeSlide = gesture("swipe", self.owner.dimen)
    end
end

function Control:onActivate(_, ges)
    self.owner.focus_id = self.id
    if self.slider and ges then
        self.slider((ges.pos.x - self.dimen.x) / self.width)
    else
        self.callback()
    end
    return true
end

function Control:onSlide(_, ges)
    if not self.sliding then
        if ges.direction ~= "east" and ges.direction ~= "west" then return end
        local relative = ges.relative
        if relative and not rect(ges.pos.x - relative.x, ges.pos.y - relative.y, 1, 1):intersectWith(self.dimen) then
            return
        end
        self.sliding = true
    end
    return true
end

function Control:onEndSlide(_, ges)
    if not self.sliding then return end
    self.sliding = nil
    self.owner.focus_id = self.id
    self.slider((ges.pos.x - self.dimen.x) / self.width)
    return true
end

function Control:onSwipeSlide(_, ges)
    if (ges.direction ~= "east" and ges.direction ~= "west")
            or not ges.pos:intersectWith(self.dimen) then return end
    self.sliding = nil
    self.owner.focus_id = self.id
    self.slider((ges.end_pos.x - self.dimen.x) / self.width)
    return true
end

function Control:onFocus()
    self[1].color = BB.COLOR_BLACK
    self[1].bordersize = self.focus_border
    -- All controls reserve their focus border in their initial geometry.
end

function Control:onUnfocus()
    self[1].color = self.border
end

function Control:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self._button_painted = true
    self[1]:paintTo(bb, x, y)
    if self.value then
        local inset = self.owner:u(5)
        local track = self.width - 2 * inset
        local ymid = y + math.floor(self.height / 2)
        local filled = round(track * self.value)
        bb:paintRect(x + inset, ymid - 1, track, 3, BB.COLOR_DARK_GRAY)
        if filled > 0 then bb:paintRect(x + inset, ymid - 2, filled, 5, BB.COLOR_BLACK) end
        local size = self.owner:u(13)
        bb:paintRoundedRect(x + inset + filled - math.floor(size / 2), ymid - math.floor(size / 2),
            size, size, BB.COLOR_BLACK, math.floor(size / 2))
    end
    if Press.isDown(self.owner, self) then Press.paintFrame(bb, self[1], x, y) end
end

function Popup:u(units)
    return round(units * self.scale)
end

function Popup:text(text, size, width, bold, color)
    local face = Font:getFace("cfont", math.max(8, round(self:u(size) / self.font_scale)))
    return Text:new{ text = text, face = face, max_width = width, bold = bold, fgcolor = color }
end

function Popup:box(text, size, width, bold, color, lines)
    local face = Font:getFace("cfont", math.max(8, round(self:u(size) / self.font_scale)))
    return Box:new{ text = text, face = face, width = width, bold = bold, fgcolor = color, line_height = 0.12,
        height = lines and lines * round(1.12 * face.size), height_adjust = lines ~= nil,
        height_overflow_show_ellipsis = lines ~= nil }
end

function Popup:icon(name, size)
    return Icon:new{ file = directory .. "kobo-popup-icons/" .. name .. ".svg", width = self:u(size),
        height = self:u(size), alpha = true }
end

function Popup:control(spec, width, style)
    local height = spec.height or self:u(42)
    local border_size = math.max(1, self:u(1))
    local fill = spec.pressed and BB.COLOR_BLACK or BB.COLOR_WHITE
    local border = style == "plain" and fill or BB.COLOR_DARK_GRAY
    local child
    if spec.icon then
        child = self:icon(spec.icon, 18)
    elseif spec.text then
        child = self:text(spec.text, 16, width - 2 * self:u(5), false,
            spec.pressed and BB.COLOR_WHITE or BB.COLOR_BLACK)
    else
        child = HSpace:new{ width = 0 }
    end
    return Control:new{
        owner = self, width = width, height = height,
        id = spec.id or spec.text or spec.icon, callback = spec.run, slider = spec.slider, value = spec.value,
        border = border, focus_border = border_size,
        Frame:new{
            bordersize = border_size, radius = self:u(style == "plain" and 0 or 4),
            padding = 0, background = fill, color = border,
            Center:new{ dimen = rect(0, 0, width - 2 * border_size, height - 2 * border_size), child },
        },
    }
end

function Popup:rule(width)
    return Line:new{ background = BB.COLOR_GRAY, dimen = rect(0, 0, width, math.max(1, self:u(0.5))) }
end

function Popup:add(widget, targets, padding)
    if #self.body > 0 then self.body[#self.body + 1] = self:rule(self.body_width) end
    local gap = self:u(padding or 7)
    self.body[#self.body + 1] = Vertical:new{
        VSpace:new{ width = gap }, widget, VSpace:new{ width = gap },
    }
    if targets and #targets > 0 then self.layout[#self.layout + 1] = targets end
end

function Popup:row(label, detail, specs)
    local actions, targets, right = Horizontal:new{ align = "center" }, {}, 0
    local gap = self:u(6)
    for _, spec in ipairs(specs or {}) do
        local width = spec.width and self:u(spec.width) or self:u(42)
        if #targets > 0 then
            actions[#actions + 1] = HSpace:new{ width = gap }
            right = right + gap
        end
        local target = self:control(spec, width, spec.icon and "plain")
        actions[#actions + 1] = target
        targets[#targets + 1] = target
        right = right + width
    end
    local width = self.body_width - right - (#targets > 0 and gap or 0)
    local labels = Vertical:new{ align = "left", self:box(label, 16, width) }
    if detail then
        labels[#labels + 1] = VSpace:new{ width = self:u(3) }
        labels[#labels + 1] = self:box(detail, 13, width, false, BB.Color8(0x55))
    end
    local h = math.max(self:u(42), labels:getSize().h)
    local line = Horizontal:new{ align = "center",
        Frame:new{ bordersize = 0, padding = 0, Center:new{
            dimen = rect(0, 0, width, h), labels,
        } },
    }
    if #targets > 0 then
        line[#line + 1] = HSpace:new{ width = gap }
        line[#line + 1] = actions
    end
    self:add(line, targets)
end

function Popup:action(label, icon, callback, show_arrow)
    local width, height = self.body_width, self:u(50)
    local arrow = show_arrow ~= false and self:icon("arrow-right", 17)
    local glyph = self:icon(icon, 19)
    local text_width = width - self:u(19 + 10 + 2 + (arrow and 25 or 0))
    local line = Horizontal:new{ align = "center", glyph, HSpace:new{ width = self:u(10) },
        Center:new{ dimen = rect(0, 0, text_width, height - self:u(2)),
            self:box(label, 16, text_width) },
    }
    if arrow then
        line[#line + 1] = HSpace:new{ width = self:u(8) }
        line[#line + 1] = arrow
    end
    local button = self:control({ id = label, run = callback, height = height }, width, "plain")
    button[1][1][1] = line
    self:add(button, { button }, 2)
end

function Popup:range(label, value, display, minimum, maximum, endpoints, set)
    local square, gap = self:u(42), self:u(6)
    local width = self.body_width - 2 * (square + gap)
    local title = self:text(label, 16, self.body_width * 0.6, true)
    local number = self:text(display, 16, self.body_width * 0.35)
    local heading = Horizontal:new{ align = "center", title, HSpace:new{
        width = self.body_width - title:getSize().w - number:getSize().w,
    }, number }
    local minus = self:control({ id = label .. "-minus", icon = "minus", run = function() set(value - 1) end }, square)
    local plus = self:control({ id = label .. "-plus", icon = "plus", run = function() set(value + 1) end }, square)
    local slider = self:control({
        id = label, value = (value - minimum) / math.max(1, maximum - minimum),
        slider = function(ratio) set(round(minimum + (maximum - minimum) * math.max(0, math.min(ratio, 1)))) end,
        run = function() set(value == maximum and minimum or value + 1) end,
    }, width, "plain")
    local half = math.floor((self.body_width - gap) / 2)
    local lower = self:control({ text = endpoints[1], run = function() set(minimum) end }, half)
    local upper = self:control({ text = endpoints[2], run = function() set(maximum) end }, self.body_width - gap - half)
    self:add(Vertical:new{ heading, VSpace:new{ width = gap },
        Horizontal:new{ minus, HSpace:new{ width = gap }, slider, HSpace:new{ width = gap }, plus },
        VSpace:new{ width = gap }, Horizontal:new{ lower, HSpace:new{ width = gap }, upper },
    }, { minus, slider, plus }, 9)
    self.layout[#self.layout + 1] = { lower, upper }
end

function Popup:init()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = rect(0, 0, w, h)
    self.scale = math.min(w, h) / 420
    self.font_scale = Screen:scaleBySize(100) / 100
    self.ges_events.Outside = gesture("tap", self.dimen)
    if Device:hasKeys() then self.key_events.Close = {{ Device.input.group.Back }} end
    if Device:hasKeyboard() then
        self.key_events.FocusNext = {{ "Tab" }}
        self.key_events.FocusPrevious = {{ "Shift", "Tab" }}
        self.key_events.Activate = {{ "Enter" }, { "Press" }}
    end
    self:rebuild()
    Press.attach(self, self, function(popup, pos)
        if not popup.visible or not pos then return end
        if not popup.layout[1][1]._button_painted then return end
        local crop = popup.scroll and popup.scroll:getCropRegion()
        for y, row in ipairs(popup.layout) do
            for _, control in ipairs(row) do
                local bounds = control.dimen
                if control._button_painted and control.callback and not control.slider and bounds:contains(pos) then
                    if crop and y > 1 then bounds = bounds:intersect(crop) end
                    if bounds.w > 0 and bounds.h > 0 and bounds:contains(pos) then
                        return control, bounds:copy()
                    end
                end
            end
        end
    end, true)
end

function Popup:rebuild()
    Press.cancel(self)
    if self.before_rebuild then self:before_rebuild() end
    local old_offset = self.scroll and self.scroll:getScrolledOffset()
    local old_content = self[1]
    if self.scroll then self.scroll:onCloseWidget() end
    local border, padding = self:u(2), self:u(15)
    local width = math.min(self:u(372), self.dimen.w - self:u(32)) - 2 * border
    local close = self:control({ id = "close", icon = "x", run = function() self:close() end }, self:u(42), "plain")
    local header = Horizontal:new{ align = "center", HSpace:new{ width = padding } }
    local title_width = width - padding - self:u(50)
    local header_h = self:u(54)
    if self.header_cover or self.header_icon then
        local slot_width = self:u(self.header_book and 44 or 21)
        local leading = self.header_cover and Image:new{ image = self.header_cover, image_disposable = false }
            or self:icon(self.header_icon, 21)
        local slot_height = self:u(self.header_book and 60 or 21)
        header[#header + 1] = Center:new{ dimen = rect(0, 0, slot_width, slot_height), leading }
        header[#header + 1] = HSpace:new{ width = self:u(10) }
        title_width = title_width - slot_width - self:u(10)
        header_h = math.max(header_h, slot_height + self:u(8))
    end
    local title = Vertical:new{ align = "left", self:box(self.title, 20, title_width, true, nil, 2) }
    if self.header_detail then
        title[#title + 1] = VSpace:new{ width = self:u(3) }
        title[#title + 1] = self:box(self.header_detail, 13, title_width, false, BB.Color8(0x55), 2)
    end
    header_h = math.max(header_h, title:getSize().h + self:u(8))
    header[#header + 1] = Center:new{ dimen = rect(0, 0, title_width, header_h), title }
    header[#header + 1] = close
    local max_body = self.dimen.h - self:u(24) - header_h - self:u(2) - 2 * border
    self.body_width = width - 2 * padding
    self.layout = { { close } }
    self.body = Vertical:new{ align = "left" }
    self.build(self)
    local body_widget = self.body
    self.scroll = nil
    local cue
    if body_widget:getSize().h > max_body then
        local label = self:text(_("Scroll for more"), 12, width)
        local cue_height = label:getSize().h + self:u(6)
        cue = Vertical:new{ self:rule(width), Center:new{ dimen = rect(0, 0, width, cue_height), label } }
        local track = self:u(3)
        -- The stock scroll container reserves three track widths on the right.
        self.body_width = width - 2 * padding - 3 * track
        self.layout = { { close } }
        self.body = Vertical:new{ align = "left" }
        body_widget:free()
        self.build(self)
        body_widget = self.body
        self.scroll = Scroll:new{
            dimen = rect(0, 0, width - 2 * padding, math.max(self:u(42), max_body - cue_height - self:u(1))),
            scroll_bar_width = track, show_parent = self, body_widget,
        }
        if old_offset then
            old_offset.y = math.min(old_offset.y, math.max(0, body_widget:getSize().h - self.scroll.dimen.h))
            self.scroll:setScrolledOffset(old_offset)
        end
        body_widget = self.scroll
    end
    local inner = Vertical:new{ align = "left", header, self:rule(width),
        Horizontal:new{ HSpace:new{ width = padding }, body_widget },
    }
    if cue then inner[#inner + 1] = cue end
    self.frame = Frame:new{ bordersize = border, radius = self:u(8), padding = 0,
        background = BB.COLOR_WHITE, inner }
    self[1] = Center:new{ dimen = self.dimen, self.frame }
    self.selected = { x = 1, y = 1 }
    local focused
    for y, row in ipairs(self.layout) do
        for x, item in ipairs(row) do
            if item.id == self.focus_id then self.selected = { x = x, y = y }; focused = item end
        end
    end
    if self.keyboard_focus and focused then focused:onFocus() end
    if old_content then old_content:free() end
    if self.visible then
        local bounds = self:bounds()
        if self.painted_bounds and not bounds:contains(self.painted_bounds) then
            UIManager:setDirty("all", "ui", self.painted_bounds)
        end
        UIManager:setDirty(self, "ui", bounds)
    end
end

function Popup:bounds()
    local size = self.frame:getSize()
    return rect(math.floor((self.dimen.w - size.w) / 2), math.floor((self.dimen.h - size.h) / 2), size.w, size.h)
end

function Popup:paintTo(bb, x, y)
    Focus.paintTo(self, bb, x, y)
    self.painted_bounds = self.frame.dimen:copy()
end

function Popup:onOutside()
    -- The backdrop is inert, including the status bar beneath it.
    return true
end

function Popup:onGesture(...)
    Focus.onGesture(self, ...)
    return true
end

function Popup:onKeyPress(...)
    Focus.onKeyPress(self, ...)
    return true
end

function Popup:moveFocusTo(x, y, flags)
    self.keyboard_focus = true
    local target = self.layout[y] and self.layout[y][x]
    if target then
        self.focus_id = target.id
        if self.scroll and y > 1 and target.dimen then
            local crop = self.scroll:getCropRegion()
            local top = target.dimen.y - crop.y
            local bottom = top + target.dimen.h
            local offset = self.scroll:getScrolledOffset()
            if top < 0 or bottom > crop.h then
                offset.y = math.max(0, math.min(self.body:getSize().h - crop.h,
                    offset.y + (top < 0 and top or bottom - crop.h)))
                self.scroll:setScrolledOffset(offset)
                UIManager:setDirty(self, "ui", crop)
            end
        end
    end
    return Focus.moveFocusTo(self, x, y, flags or Focus.FORCED_FOCUS)
end

function Popup:onActivate()
    local index = self.selected
    self.layout[index.y][index.x]:onActivate()
    return true
end

Popup.onPress = Popup.onActivate

function Popup:onShow()
    self.visible = true
    UIManager:setDirty(self, "ui", self:bounds())
end

function Popup:close()
    if self.visible then UIManager:close(self) end
    return true
end

Popup.onClose = Popup.close
Popup.onSetDimensions = Popup.close

function Popup:onCloseWidget()
    Press.cancel(self)
    self.visible = false
    if self.queued_refresh then UIManager:unschedule(self.queued_refresh); self.queued_refresh = nil end
    if self.scroll then self.scroll:onCloseWidget() end
    UIManager:setDirty(nil, "ui", self.painted_bounds or self:bounds())
    self.painted_bounds = nil
    if self.closed then self.closed() end
    self:free()
end

function Popup:refresh()
    if self.visible then self:rebuild() end
end

function Popup:refreshSoon()
    if not self.visible or self.queued_refresh then return end
    self.queued_refresh = function()
        self.queued_refresh = nil
        self:refresh()
    end
    UIManager:nextTick(self.queued_refresh)
end

return Popup
