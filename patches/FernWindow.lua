-- Opt-in paper windows. No hooks into existing dialogs or popup styling.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Theme = package.loaded.kobo_theme or dofile(dir .. "KoboThemeLoad.lua")
local BB = require("ffi/blitbuffer")
local Device = require("device")
local Screen = Device.screen
local Font = require("ui/font")
local Text = require("ui/widget/textwidget")
local Box = require("ui/widget/textboxwidget")
local Geom = require("ui/geometry")
local Input = require("ui/widget/container/inputcontainer")
local UI = require("ui/uimanager")
local _ = require("gettext")
local W = {}
local Canvas = Input:extend{}
local floor, min, max = math.floor, math.min, math.max

-- Reading drawings use the device's pixels. Status and panel drawings use
-- 420 and 568 units across the short side respectively.
local function unit(n) return floor(n * min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5) end
local function panel(n) return floor(n * min(Screen:getWidth(), Screen:getHeight()) / 568 + 0.5) end
function W.metrics(kind)
    local land = Screen:getWidth() > Screen:getHeight()
    if kind == "status" or kind == "battery" or kind == "volume" then
        local pill = kind == "volume"
        return { width = unit(pill and 112 or (land or kind == "battery") and 372 or 352),
            edge = unit(2), radius = unit(pill and 21 or 8), inset = unit(14), gap = unit(8),
            head = unit(52), title = unit(20), text = unit(15.5), button = unit(16),
            height = unit(46), corner = unit(5), line = unit(1), top = unit(13), bottom = unit(14),
            icon = unit(pill and 25 or 38), close = unit(48), status = true,
            pillHeight = unit(42), pillGap = unit(10), pillLeft = unit(11) }
    elseif kind == "row" then
        return { height = panel(48), button = panel(44), face = panel(38), value = panel(62),
            gap = panel(2), text = panel(16), label = panel(15), sign = panel(21),
            corner = panel(7), line = panel(1.2), icon = panel(22) }
    end
    return { width = kind == "number" and land and 1360 or 1072, edge = 4, radius = 28,
        inset = 32, gap = 18, head = 134, title = 54, text = 38, button = 38, height = 96,
        corner = 18, line = 3, top = 24, bottom = 30, icon = 52, close = 96,
        pairValue = 172, pairHeight = 104, pairText = 58, digit = 50, output = 84, key = 108, keyGap = 14, error = 35 }
end

local function mix(a, b, fraction)
    local result = {}
    for i = 1, 3 do result[i] = floor(a[i]+(b[i]-a[i])*fraction+0.5) end
    return result
end

-- Return day-space triples like the theme itself. Apply display rotation once.
function W.colors()
    local t = Theme.resolved()
    return { paper = t.paper, ink = t.ink, muted = t.muted, disabled = t.disabled,
        edge = t.edge, rule = t.row_line, line = t.head_line, accent = t.accent,
        icon = t.icon, selection = t.check, tint = t.tint, step = t.step_line,
        outline = mix(mix(t.accent, t.ink, 0.43), t.tint, 0.16), warning = mix(t.paper, t.tint, 0.36),
        fill = Theme.primaryFill and Theme.primaryFill(t.accent) or t.accent }
end

local function enabled(v)
    if type(v) == "function" then return v() end
    return v ~= false
end

local function bounds(x, y, w, h)
    return Geom:new{ x = x, y = y, w = w, h = h }
end

function Canvas:init()
    if not self.modal then return self:layout() end
    local group = Device.input.group
    self.key_events.Back = {{ group.Back }}
    if group.PgFwd then self.key_events.PageForward = {{ group.PgFwd }} end
    if group.PgBack then self.key_events.PageBack = {{ group.PgBack }} end
    self.key_events.Next = {{ "Tab" }, { "Right" }, { "Down" }}
    self.key_events.Previous = {{ "Shift", "Tab" }, { "Left" }, { "Up" }}
    self.key_events.Activate = {{ "Press" }, { "Enter" }}
    self:layout()
end

function Canvas:color(id)
    if id == "white" then return BB.COLOR_WHITE end
    return Theme.color(self.colors[id], self.rgb)
end

function Canvas:box(text, size, width, opts)
    opts = opts or {}
    local face = opts.serif and "NotoSerif-Bold.ttf" or opts.bold and "tfont" or "cfont"
    return Box:new{ text = text, width = width, alignment = opts.align or "left",
        face = Font:getFace(face, max(8, floor(size * 100 / Screen:scaleBySize(100) + 0.5))),
        line_height = 0.2, height = opts.height, height_adjust = true,
        fgcolor = self:color(opts.fg or "ink"), bgcolor = self:color(opts.bg or "paper") }
end

function Canvas:textWidth(text, size)
    local face = Font:getFace("cfont", max(8, floor(size*100/Screen:scaleBySize(100)+0.5)))
    local label = Text:new{ text = text, face = face }
    local width = label:getSize().w
    label:free()
    return width
end

function Canvas:place(widget, x, y)
    table.insert(self.items, { widget = widget, x = floor(x), y = floor(y) })
end

function Canvas:rect(x, y, w, h, color, radius, line)
    table.insert(self.items, { x = floor(x), y = floor(y), w = w, h = h,
        color = self:color(color), radius = radius or 0, line = line })
end

function Canvas:icon(file, size, x, y, tone)
    if not file:find("/") then file = dir .. "kobo-popup-icons/" .. file .. ".svg" end
    self:place(Theme.tintedIcon(file, size, self.colors[tone or "icon"]), x, y)
end

function Canvas:target(id, x, y, w, h, run, active, hold)
    table.insert(self.controls, { id = id, x = floor(x), y = floor(y), w = w, h = h,
        run = run, enabled = active, hold = hold })
end

function Canvas:control(id)
    for _, c in ipairs(self.controls) do if c.id == id then return c end end
end

function Canvas:activate(id, held)
    local c = self:control(id)
    if not self.closed and c and enabled(c.enabled) then
        if held then
            if c.hold then c.hold() end
        else
            c.run()
        end
    end
    return true
end

function Canvas:move(delta)
    local index = delta > 0 and 0 or 1
    for i, c in ipairs(self.controls) do if c.id == self.focus then index = i end end
    for _i = 1, #self.controls do
        index = (index + delta - 1) % #self.controls + 1
        local c = self.controls[index]
        if enabled(c.enabled) then
            self.focus = c.id
            UI:setDirty(self.owner or self, "ui", self.dimen)
            break
        end
    end
    return true
end
function Canvas:onPageForward()
    if self:control("next") then return self:activate("next") end
    return self:onBack()
end
function Canvas:onPageBack()
    if self:control("prev") then return self:activate("prev") end
    return self:onBack()
end
function Canvas:onKeyPress(key)
    return Input.onKeyPress(self, key) or self.modal
end
-- Intercept repeats before a scrolling child or the underlying page sees them.
local function pageKey(key)
    local group = Device.input.group
    return (group.PgFwd and key:match({group.PgFwd})) or (group.PgBack and key:match({group.PgBack}))
end
function Canvas:handleEvent(event)
    if self.modal and event.handler == "onKeyRepeat" and pageKey(event.args[1]) then return true end
    if self.textViews and event.handler == "onGesture" then
        for _, view in ipairs(self.textViews) do
            if view:handleEvent(event) then return true end
        end
    end
    return Input.handleEvent(self, event)
end
function Canvas:onKeyRepeat(key)
    if self.modal and pageKey(key) then return true end
    return Input.onKeyRepeat(self, key)
end

function Canvas:onNext() return self:move(1) end
function Canvas:onPrevious() return self:move(-1) end
function Canvas:onActivate() return self:activate(self.focus) end

function Canvas:onGesture(ev)
    local d = self.dimen
    local x, y = ev.pos.x - d.x, ev.pos.y - d.y
    if x < 0 or y < 0 or x >= d.w or y >= d.h then
        if not self.modal then return end
        if ev.ges == "tap" then self:onBack() end
        return true
    end
    if ev.ges == "tap" or ev.ges == "hold" then
        for _, c in ipairs(self.controls) do
            if x >= c.x and y >= c.y and x < c.x+c.w and y < c.y+c.h then
                return self:activate(c.id, ev.ges == "hold")
            end
        end
        if ev.ges == "tap" and self.tap_close then self:onBack() end
    end
    return self.modal or ev.ges == "tap" or ev.ges == "hold"
end

-- A very long translated title or field label may not consume the
-- space reserved for input and actions. Only that label scrolls.
function Canvas:limitText(box, height)
    if box:getSize().h <= height then return box end
    local Scroll = require("ui/widget/container/scrollablecontainer")
    local view = Scroll:new{ show_parent = self, scroll_bar_width = 4,
        dimen = bounds(0, 0, box:getSize().w+12, height), box }
    self.textViews = self.textViews or {}
    table.insert(self.textViews, view)
    return view
end

function Canvas:clearItems()
    if self.textViews then
        for _, view in ipairs(self.textViews) do view:onCloseWidget() end
        self.textViews = nil
    end
    for _, item in ipairs(self.items or {}) do
        local w = item.widget
        if w and w ~= self[1] and w.free then w:free() end
    end
    self.items, self.controls = {}, {}
end

function Canvas:layout()
    self:clearItems()
    self.screen_w, self.screen_h = Screen:getWidth(), Screen:getHeight()
    self.theme, self.colors, self.rgb = Theme.resolved(), W.colors(), Screen:isColorEnabled()
    local w, h = self.build(self)
    local x, y = 0, 0
    if self.modal then
        x, y = floor((Screen:getWidth()-w)/2), floor((Screen:getHeight()-h)/2)
    elseif self.dimen then
        x, y = self.dimen.x, self.dimen.y
    end
    self.dimen = bounds(x, y, w, h)
end

function Canvas:refresh()
    if self.closed then return end
    local old = self.dimen
    self:layout()
    -- A smaller window exposes the page below its old edges.
    local shrank = old.w > self.dimen.w or old.h > self.dimen.h
    local owner = self.owner or self.show_parent or self
    if not self.modal and UI.isSubwidgetShown and not UI:isWidgetShown(owner) then
        local _, _, window = UI:isSubwidgetShown(self)
        owner = window or owner
    end
    UI:setDirty(shrank and self.modal and "all" or owner, "ui", old:combine(self.dimen))
end

local function draw(bb, rgb, item, x, y)
    local w, h, c, r = item.w, item.h, item.color, item.radius
    if item.line then
        local border = rgb and bb.paintBorderRGB32 or bb.paintBorder
        border(bb, x, y, w, h, item.line, c, r)
    elseif r > 0 then
        local rounded = rgb and bb.paintRoundedRectRGB32 or bb.paintRoundedRect
        rounded(bb, x, y, w, h, c, r)
    else
        local paint = rgb and bb.paintRectRGB32 or bb.paintRect
        paint(bb, x, y, w, h, c)
    end
end

-- Shared by Select books and the shelf lists. The lists supply their
-- own ink (or gray for Add). Home uses the rounded primary button.
function W.selectionButton(label, limit, ink)
    local Center = require("ui/widget/container/centercontainer")
    local Group = require("ui/widget/horizontalgroup")
    local Span = require("ui/widget/horizontalspan")
    local scale = min(Screen:getWidth(), Screen:getHeight()) / 1264
    local function px(n) return floor(n * scale + 0.5) end
    local size = px(38)
    local text = Text:new{ text = label, fgcolor = BB.COLOR_WHITE, padding = 0,
        face = Font:getFace("tfont", max(8, floor(size * 100 / Screen:scaleBySize(100) + 0.5))),
        max_width = limit and limit - px(110) }
    local button = Center:new{
        text = label, dimen = Geom:new{ w = text:getSize().w + px(110), h = px(78) },
        Group:new{
            Theme.tintedIcon(dir .. "../icons/lucide-fine/check.svg", size, { 255, 255, 255 }),
            Span:new{ width = px(12) }, text,
        },
    }
    function button:paintTo(bb, x, y)
        local rgb = not ink and Screen:isColorEnabled() and bb:getType() == BB.TYPE_BBRGB32
        local fill = ink or Theme.color(Theme.primaryFill and Theme.primaryFill() or Theme.resolved().accent, rgb)
        draw(bb, rgb, { w = self.dimen.w, h = self.dimen.h, color = fill, radius = ink and 0 or px(18) }, x, y)
        Center.paintTo(self, bb, x, y)
    end
    return button
end

function Canvas:paintTo(bb, x, y)
    if self.closed then return end
    -- Rotation is sent to the underlying reader. A modal also sees the
    -- new dimensions here when the window stack repaints.
    if self.theme ~= Theme.resolved() or self.rgb ~= Screen:isColorEnabled()
            or self.screen_w ~= Screen:getWidth() or self.screen_h ~= Screen:getHeight()
            or (self.changed and self.changed()) then self:layout() end
    local d = self.dimen
    if self.modal then x, y = x+d.x, y+d.y else d.x, d.y = x, y end
    for _, item in ipairs(self.items) do
        if item.widget then item.widget:paintTo(bb, x+item.x, y+item.y)
        else draw(bb, self.rgb, item, x+item.x, y+item.y) end
    end
    local c = self:control(self.focus)
    if c and enabled(c.enabled) then
        draw(bb, self.rgb, { w = c.w+6, h = c.h+6, color = self:color("ink"),
            radius = 12, line = 3 }, x+c.x-3, y+c.y-3)
    end
end

function Canvas:onShow()
    UI:setDirty(self, "ui", self.dimen)
    if self.timeout and not self.expire and not self.closed then
        self.expire = function() self:close() end
        UI:scheduleIn(self.timeout, self.expire)
    end
end

function Canvas:onSuspend()
    if self.timeout then self:close() end
end

-- Only a window explicitly opened by this parent belongs to it. Another
-- modal higher on the stack may be an unrelated job.
function Canvas:own(child)
    self.children = self.children or {}
    self.children[child] = true
    child.parent = self
end

function Canvas:free()
    if self.closed then return end
    self.closed = true
    if self.parent then self.parent.children[self] = nil; self.parent = nil end
    for child in pairs(self.children or {}) do child:close() end
    if self.expire then UI:unschedule(self.expire); self.expire = nil end
    if self.scroll then self.scroll:onCloseWidget() end
    self:clearItems()
    Input.free(self)
end

function Canvas:onCloseWidget()
    if self.closed then return end
    self:free()
    if self.modal then
        UI:setDirty(nil, "ui", self.dimen)
        if self.spec.onClose then self.spec.onClose(self.reason or "close") end
    end
end

function Canvas:close(reason)
    if not self.closed then
        self.reason = reason
        UI:close(self)
    end
    return true
end

function Canvas:onBack()
    if not self.modal then return end
    if self.closed then return true end
    self:close("cancel")
    if type(self.cancel) == "function" then self.cancel() end
    return true
end

function Canvas:onScreenResize()
    self:onSetDimensions()
end

function Canvas:onSetDimensions()
    if self.modal then self:refresh() end
end

function W.primary(label, run, active)
    return { label = label, run = run, enabled = active, primary = true }
end

-- A caller can put a destructive answer in the first button. Only
-- selecting that button may run it, even if it occupies the Cancel slot.
function W.explicitAnswer(label)
    return label == _("Discard") or label == _("Discard changes")
        or label == _("Delete") or label == _("Remove") or label == _("Erase") or label == _("Forget")
end

local function actions(self, list, x, w, m)
    if #list == 0 then return 0 end
    local each = floor((w - (#list-1)*m.gap)/#list)
    local height, buttons, primary = m.height, {}
    for i, a in ipairs(list) do
        assert(not (primary and a.primary), "Only one main action")
        primary = primary or a.primary
        local active = enabled(a.enabled)
        local filled = a.primary and active
        local box = self:box(a.label, m.button, each-36, { align = "center", bold = a.primary,
            bg = filled and "fill" or "paper", fg = filled and "white" or active and "ink" or "disabled" })
        height = max(height, box:getSize().h + 28)
        buttons[i] = { box = box, filled = filled, active = active }
    end
    return height, function(y)
        for i, a in ipairs(list) do
            local b = buttons[i]
            local left = x + (i-1)*(each+m.gap)
            if b.filled then self:rect(left, y, each, height, "fill", m.corner)
            else self:rect(left, y, each, height, b.active and (m.status and "outline" or "edge") or "rule", m.corner, m.line) end
            self:place(b.box, left+18, y+(height-b.box:getSize().h)/2)
            local id = a.id or (a.primary and "primary" or "action"..i)
            self:target(id, left, y, each, height, function()
                if a.cancel and not W.explicitAnswer(a.label) then return self:onBack() end
                self:close(id)
                if a.run then a.run() end
            end, a.enabled)
        end
    end
end

-- A short message and its optional Cancel share a line. When the copy
-- needs more room, let the normal window wrap or paginate it.
local function compact(self, s, m)
    local action = s.actions and s.actions[1]
    local tw = self:textWidth(s.body, m.text)+4
    local left = s.icon and m.icon+26 or 0
    local pad = action and 42 or 40
    local w = max(action and 640 or 0, 2*(pad+m.edge)+left+tw+(action and 254 or 0))
    if w > 1000 or s.body:find("\n") then return end
    local box = self:box(s.body, m.text, tw)
    local button = action and self:box(action.label, m.button, 196, { align = "center" })
    local bh = button and max(m.height, button:getSize().h+28) or 0
    local h = max(bh, box:getSize().h, m.icon)+2*(m.edge+(action and 36 or 24))
    local x = pad+m.edge
    self:rect(0, 0, w, h, "paper", 22)
    self:rect(0, 0, w, h, "edge", 22, m.edge)
    if s.icon then self:icon(s.icon, m.icon, x, (h-m.icon)/2) end
    self:place(box, x+left, (h-box:getSize().h)/2)
    if action then
        self.cancel = action.run
        local bx = w-x-220
        self:rect(bx, (h-bh)/2, 220, bh, "edge", 48, m.line)
        self:place(button, bx+12, (h-button:getSize().h)/2)
        self:target("cancel", bx, (h-bh)/2, 220, bh, function() self:onBack() end)
    end
    return w, h
end

local function pager(self, x, y, width, pages)
    local count = self.page.." / "..pages
    local cw = max(110, self:textWidth(count, 33)+10)
    local center = x+floor(width/2)
    local label = self:box(count, 33, cw, { align = "center", fg = "muted" })
    self:place(label, center-cw/2, y+(96-label:getSize().h)/2)
    for i, delta in ipairs({-1, 1}) do
        local target = self.page+delta
        local active = target >= 1 and target <= pages
        local px = center+delta*(cw/2+52)-48
        local mark = self:box(i == 1 and "←" or "→", 46, 96,
            { align = "center", fg = active and "muted" or "disabled" })
        self:place(mark, px, y+(96-mark:getSize().h)/2)
        self:target(i == 1 and "prev" or "next", px, y, 96, 96, function()
            self.page = target
            self:refresh()
        end, active)
    end
end

-- Keep the pager outside the text. A caller can identify heading lines in
-- translated help without putting formatting codes in ordinary messages.
function Canvas:paragraph(text, x, y, width, limit, size, headings)
    local titles = {}
    for _, heading in ipairs(headings or {}) do titles[heading] = true end
    local blocks = {}
    local function append(str, heading)
        local opts = { height = limit, bold = heading, fg = heading and "accent" or "ink" }
        local box = self:box(str, size, width, opts)
        if not next(titles) and box:getAllLineCount() <= box:getVisLineCount() and box:getSize().h <= limit then
            self:place(box, x, y)
            return box:getSize().h
        end
        local line = box:getLineHeight()
        local extra = max(0, box:getSize().h-box:getVisLineCount()*line)
        blocks[#blocks+1] = { text = str, opts = opts, lines = box:getAllLineCount(), line = line, extra = extra }
        box:free()
    end
    if next(titles) then
        local start = 1
        for pos, line in (text.."\n"):gmatch("()([^\n]*)\n") do
            if titles[line] then
                if start < pos then append(text:sub(start, pos-2)) end
                append(line, true)
                start = pos+#line+1
            end
        end
        if start <= #text then append(text:sub(start)) end
    else
        local fitted = append(text)
        if fitted then return fitted end
    end
    local function paginate(h)
        local pages, used = {{}}, 0
        for i, b in ipairs(blocks) do
            local remaining = b.lines
            while remaining > 0 do
                local gap = used > 0 and 18 or 0
                local fit = floor((h-used-gap-b.extra)/b.line)
                if used > 0 and (fit < 1 or (b.opts.bold and fit <= remaining and blocks[i+1])) then
                    pages[#pages+1], used = {}, 0
                else
                    local lines = min(remaining, max(1, fit))
                    table.insert(pages[#pages], { block = b, skip = b.lines-remaining, lines = lines, y = used+gap })
                    used = used+gap+lines*b.line+b.extra
                    remaining = remaining-lines
                end
            end
        end
        return pages, used
    end
    local pages, used = paginate(limit)
    if #pages > 1 then
        pages = paginate(limit-108)
        used = limit
        self.page = min(self.page or 1, #pages)
        pager(self, x, y+limit-96, width, #pages)
    else self.page = 1 end
    for _, part in ipairs(pages[self.page]) do
        local b = part.block
        b.opts.height = part.lines*b.line
        local box = self:box(b.text, size, width, b.opts)
        if part.skip > 0 then box:scrollLines(part.skip) end
        self:place(box, x, y+part.y)
    end
    return used
end

local function window(self)
    local s = self.spec
    local m = W.metrics(s.kind)
    if s.compact and not m.status then
        local cw, ch = compact(self, s, m)
        if cw then return cw, ch end
    end
    local w = min(s.width or m.width, Screen:getWidth()-64)
    local x, y = m.edge + m.inset, m.edge
    local inner = w - 2*x
    local list = s.actions or {}
    local close = s.title and true
    for i, a in ipairs(list) do
        if a.cancel then self.cancel = not W.explicitAnswer(a.label) and a.run or nil end
        if a.cancel or a.label == _("Cancel") or a.label == _("Close") or a.label == _("Back") then close = false end
    end
    local height, footer = actions(self, list, x, inner, m)
    if s.title then
        local left = x + (m.status and 0 or 2)
        local right = close and m.close + (m.status and 0 or 20) or 0
        if s.icon then left = left + m.icon + (m.status and unit(10) or 20) end
        local title = self:box(s.title, m.title, w-left-x-right, { serif = not m.status, bold = true })
        title = self:limitText(title, 240)
        local h = max(m.head, title:getSize().h + (m.status and 16 or 44), close and not m.status and 143 or 0)
        local sub = s.subtitle and self:box(s.subtitle, 34, w-left-x-right)
        self.subtitleShown = sub and sub:getAllLineCount() == 1
        if self.subtitleShown then
            local total = title:getSize().h + 4 + sub:getSize().h
            h = max(159, total + 28)
            self:place(title, left, y+(h-total)/2)
            self:place(sub, left, y+(h-total)/2+title:getSize().h+4)
        else
            if sub then sub:free() end
            self:place(title, left, y+(h-title:getSize().h)/2)
        end
        if s.icon then
            local iy = y+(h-m.icon)/2
            if m.status then
                self:rect(x, iy, m.icon, m.icon, "tint", m.corner)
                self:rect(x, iy, m.icon, m.icon, "edge", m.corner, m.line)
            end
            local pad = m.status and unit(6) or 0
            self:icon(s.icon, m.icon-2*pad, x+pad, iy+pad)
        end
        if close then
            local cx, cy = w-m.edge-m.close-(m.status and 0 or 20), y+(h-m.close)/2
            self:icon("x", floor(m.close/2), cx+m.close/4, cy+m.close/4, "ink")
            self:target("close", cx, cy, m.close, m.close, function() self:onBack() end)
        end
        y = y+h
        self:rect(m.edge, y-m.line, w-2*m.edge, m.line, "line")
    end
    local top = footer and (s.kind == "number" and 0 or m.top) or 0
    local bottom = footer and m.bottom or 0
    local room = Screen:getHeight()-40-y-height-top-bottom-m.edge
    if s.buildBody then
        y = y+s.buildBody(self, x, y, inner, m, room)
    elseif type(s.body) == "string" then
        local pad = m.status and m.top or 31
        local inset = s.title and not m.status and 8 or 0
        if not s.title and s.icon then inset = m.icon + 20 end
        local width = inner-inset-(s.title and inset or 0)
        local available = Screen:getHeight()-40-y-height-top-bottom-m.edge-2*pad
        local h = self:paragraph(s.body, x+inset, y+pad, width, available, m.text, s.headings)
        if not s.title and s.icon then
            h = max(h, m.icon)
            self:icon(s.icon, m.icon, x, y+pad+(h-m.icon)/2)
        end
        y = y+h+pad+(m.status and footer and 0 or pad)
    elseif s.body then
        local old = self.scroll
        self[1], self.scroll = s.body, nil
        if s.body:getSize().h > room or s.body:getSize().w > inner then
            local Scroll = require("ui/widget/container/scrollablecontainer")
            local viewport = bounds(0, 0, inner+18, min(room, s.body:getSize().h+18))
            self.scroll = Scroll:new{ dimen = viewport, show_parent = self, scroll_bar_width = 6, s.body }
            self[1] = self.scroll
            if old then self.scroll:setScrolledOffset(old:getScrolledOffset()) end
        end
        if old then old:onCloseWidget() end
        self:place(self[1], x, y)
        y = y+self[1]:getSize().h
    end
    if footer then footer(y+top) end
    local h = y+top+height+bottom+m.edge
    local items = self.items
    self.items = {}
    self:rect(0, 0, w, h, "paper", m.radius)
    self:rect(0, 0, w, h, "edge", m.radius, m.edge)
    for _, item in ipairs(items) do table.insert(self.items, item) end
    return w, h
end

-- InputText frees its keyboard but leaves the window on UIManager's stack.
function W.closeInput(input)
    -- InputText calls this by name after 0.3 s, even if the editor closed.
    if input.enter_callback then input.enter_callback = function() end end
    input:onCloseKeyboard()
    input:onCloseWidget()
end

-- Like Search on Home, let the modal keyboard pass uncovered gestures to
-- its window. UIManager also visits active_widgets under other windows.
function W.routeKeyboardGestures(field)
    local keyboard, owner = field.keyboard, field.parent
    if not keyboard then return end
    keyboard.active_widgets = keyboard.active_widgets or {}
    table.insert(keyboard.active_widgets, {
        handleEvent = function(_, event)
            local gesture = event.handler == "onGesture" and event.args[1]
            if not gesture or not gesture.pos or gesture.pos.y >= Screen:getHeight() - keyboard.dimen.h then return end
            local nextWidget = UI:topdown_widgets_iter()
            local top = nextWidget()
            while top and top.toast do top = nextWidget() end
            if top == keyboard and nextWidget() == owner then
                return owner:handleEvent(event)
            end
        end,
    })
end

function W.frame(spec)
    local win = Canvas:new{ spec = spec, build = window, modal = true, covers_header = true,
        timeout = spec.timeout, tap_close = spec.tap_close }
    if spec.parent then spec.parent:own(win) end
    return win
end

local function show(s)
    local win = W.frame(s)
    UI:show(win)
    return win
end

local function cancelAction(cancel)
    if type(cancel) == "table" then
        return { label = cancel.label, run = cancel.run, cancel = true, id = "cancel" }
    end
    return { label = _("Cancel"), run = cancel, cancel = true, id = "cancel" }
end

function W.question(s)
    return show{ parent = s.parent, headings = s.headings, title = s.title, icon = s.icon, body = s.consequence, kind = s.kind,
        actions = { cancelAction(s.cancel), s.primary }, onClose = s.onClose }
end

function W.notice(s)
    return show{ parent = s.parent, headings = s.headings, title = s.title, compact = not s.title, icon = s.icon, body = s.text, kind = s.kind,
        actions = s.cancel and { cancelAction(s.cancel) } or nil, timeout = s.timeout,
        tap_close = not s.title and not s.cancel, onClose = s.onClose }
end

-- Inline rows share the same drawing and event code without a modal window.
function W._row(build, owner)
    return Canvas:new{ build = build, owner = owner }
end

package.loaded.fern_window = W
return W
