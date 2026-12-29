--[[
Fern's navigation screens inside a book: Chapters, Go to page, Skim, Book map,
Page browser, Publisher page numbers and the small windows around them.

The first half is the page and window both this file and FernMarks.lua are
drawn with. It extends FernWindow's canvas (colors, text, controls, focus);
FernWindow itself stays as it is. A page covers the screen. A window sits over
it. Neither is modal for UIManager: a stock text field or Dictionary opened
from one must come out above it, and UIManager keeps every plain window below
a modal one.

The second half only draws and calls: every jump, bookmark, setting and
document change goes through the stock modules. 2-fern-reading-lists.lua
installs it and keeps stock's screens for kobo_reader_sheets_off.
]]
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local loaded, W, FernNumber = pcall(function()
    return package.loaded.fern_window or dofile(dir .. "FernWindow.lua"),
        package.loaded.fern_number or dofile(dir .. "FernNumber.lua")
end)
if not loaded or type(W) ~= "table" or type(W._row) ~= "function" or type(FernNumber) ~= "table" then return nil end

local BD = require("ui/bidi")
local Device = require("device")
local Event = require("ui/event")
local Font = require("ui/font")
local Box = require("ui/widget/textboxwidget")
local Text = require("ui/widget/textwidget")
local UI = require("ui/uimanager")
local logger = require("logger")
local util = require("util")
local T = require("ffi/util").template
local _ = require("gettext")
local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local Nav = {}

-- ── The page and the window ─────────────────────────────────────────────
local seed = W._row(function() return 1, 1 end)
local Canvas = getmetatable(seed)
seed:free()

local View = Canvas:extend{ full = false, modal = false, covers_header = true }
Nav.View = View

local ICONS = dir .. "kobo-menu-icons/ink/"
local POPUP = { backspace = true, ["chevron-down"] = true, eye = true, filter = true, image = true,
    pin = true, upload = true, headphones = true, ["book-action-warning"] = true }

local function get(value, ...)
    if type(value) == "function" then return value(...) end
    return value
end
local function on(value)
    if value == nil then return true end
    return get(value) and true or false
end
function Nav.landscape() return Screen:getWidth() > Screen:getHeight() end

-- Sizes are device pixels, as in the drawings.
local function points(px) return max(8, floor(px * 100 / Screen:scaleBySize(100) + 0.5)) end
local FACES = { serif = "NotoSerif-Bold.ttf", reading = "NotoSerif-Regular.ttf",
    italic = "NotoSerif-Italic.ttf", bold = "tfont" }
local function face(px, style) return Font:getFace(FACES[style] or "cfont", points(px)) end
local function lineHeight(px, style) return floor(1.2 * face(px, style).size + 0.5) end

function View:init()
    local group = Device.input.group
    self.key_events.Back = {{ group.Back }}
    if group.PgFwd then self.key_events.PageForward = {{ group.PgFwd }} end
    if group.PgBack then self.key_events.PageBack = {{ group.PgBack }} end
    self.key_events.Next = {{ "Tab" }, { "Right" }, { "Down" }}
    self.key_events.Previous = {{ "Shift", "Tab" }, { "Left" }, { "Up" }}
    self.key_events.Activate = {{ "Press" }, { "Enter" }}
    self.covers_fullscreen = self.full or nil
    self.inputs, self.page = {}, self.spec.page or 1
    self:layout()
end

-- A text with a line limit is laid out only as far as it shows. Even narrow
-- letters take more than an eighth of their size for each byte.
local NARROW = 0.12
local function head(text, size, width, lines)
    local n = floor(lines * width / (size * NARROW))
    if #text <= n then return text end
    local nextbyte = text:byte(n + 1)
    while n > 0 and nextbyte >= 128 and nextbyte < 192 do
        nextbyte, n = text:byte(n), n - 1
    end
    return text:sub(1, n)
end

-- FernWindow's box with the reading faces and a line limit.
function View:box(text, size, width, o)
    o = o or {}
    -- One line more than fits, so a cut text still ends in "…".
    if o.lines then text = head(text, size, width, o.lines + 1) end
    local style = o.serif and "serif" or o.bold and "bold" or o.style
    return Box:new{ text = text, width = max(1, floor(width)), alignment = o.align or "left",
        face = face(size, style), line_height = 0.2, height = o.lines and o.lines * lineHeight(size, style) or o.height,
        height_adjust = true, height_overflow_show_ellipsis = o.lines and true or nil,
        fgcolor = self:color(o.fg or "ink"), bgcolor = self:color(o.bg or "paper") }
end

function View:measure(text, size, style)
    local label = Text:new{ text = text, face = face(size, style) }
    local width = label:getSize().w
    label:free()
    return width
end

-- Digits are all one width, so a thousand page numbers are measured once.
local number_widths = {}
function View:numberWidth(text, size)
    local shape = face(size).size .. ":" .. text:gsub("%d", "0")
    number_widths[shape] = number_widths[shape] or self:measure(shape:match(":(.*)"), size)
    return number_widths[shape]
end

-- How many lines a text takes, up to `cap`. Only a text near the edge is
-- measured, so a list of a thousand marks opens at once.
function View:lines(text, size, width, cap, style)
    cap = cap or 2
    if #text * size * NARROW > (cap - 1) * width then return cap end
    if not text:find("\n", 1, true) then
        if #text * size * 0.95 <= width then return 1 end
        if self:measure(text, size, style) <= width then return 1 end
        if cap == 2 then return 2 end
    end
    local box = self:box(text, size, width, { style = style })
    local count = box:getAllLineCount()
    box:free()
    return min(cap, count)
end

-- The same for an entry of a long list. `kept` stays with the entry, so its
-- text is measured once for each width.
function View:keptLines(kept, what, text, size, width, cap)
    if not kept then return self:lines(text, size, width, cap) end
    local key = what .. width
    local known = kept[key]
    if not known then known = {}; kept[key] = known end
    known[text] = known[text] or self:lines(text, size, width, cap)
    return known[text]
end

function View:icon(name, size, x, y, tone)
    if not name:find("/") and not POPUP[name] then name = ICONS .. name .. ".svg" end
    if tone == "white" then self.colors.white = { 255, 255, 255 } end
    return Canvas.icon(self, name, size, x, y, tone)
end

local function rowBox(self, text, size, x, y, w, o)
    local box = self:box(text, size, w, o)
    self:place(box, x, y)
    return box:getSize().h
end

-- ── Text fields ─────────────────────────────────────────────────────────
-- The field outlives a relayout, so its cursor and its keyboard stay.
function View:field(id, o, x, y, w, h)
    local InputText = require("ui/widget/inputtext")
    local pad = 16
    local field = self.inputs[id]
    local iw, ih = w - 2 * pad, h - 2 * pad
    if field and (field.w ~= iw or field.h ~= ih) then
        o = setmetatable({ text = field.input:getText() }, { __index = field.o })
        field.shown = field.input:isKeyboardVisible()
        W.closeInput(field.input)
        field = { shown = field.shown }
    end
    if not (field and field.input) then
        field = { w = iw, h = ih, o = o, shown = field and field.shown }
        field.input = InputText:new{ text = o.text or "", hint = o.hint or "", width = iw, height = ih, scroll = true,
            face = face(o.size or 38), padding = 0, margin = 0, bordersize = 0, parent = self,
            enter_callback = o.enter, cursor_at_end = o.cursor_at_end ~= false,
            edit_callback = function(edited)
                if edited and self.inputs[id] and o.changed then o.changed(self.inputs[id].input:getText()) end
            end }
        self.inputs[id] = field
        if field.shown then
            UI:nextTick(function()
                if field.shown and self.inputs[id] == field then self:keyboard(id) end
            end)
        end
    end
    self:rect(x, y, w, h, "white", 18)
    self:rect(x, y, w, h, "edge", 18, 3)
    -- The canvas frees what it places. The field is kept instead.
    local input = field.input
    self:place({ getSize = function() return input:getSize() end,
        paintTo = function(_, bb, px, py) input:paintTo(bb, px, py) end }, x + pad, y + pad)
    self.field_ids[#self.field_ids + 1] = id
end

function View:text(id)
    local field = self.inputs[id]
    return field and field.input:getText() or ""
end

function View:setText(id, text)
    local field = self.inputs[id]
    if field then
        field.input:setText(text)
        field.input:goToEnd()
    end
end

function View:keyboard(id)
    local field = self.inputs[id]
    if field and not self.closed then
        field.input:onShowKeyboard()
        self:refresh()
    end
end

function View:keyboardShown()
    for _, field in pairs(self.inputs or {}) do
        if field.input and field.input:isKeyboardVisible() then return field.input end
    end
end

function View:keyboardHeight()
    local input = self:keyboardShown()
    local dimen = input and input:getKeyboardDimen()
    return dimen and dimen.h or 0
end

function View:hideKeyboard()
    local input = self:keyboardShown()
    if not input then return false end
    input:onCloseKeyboard()
    self:refresh()
    return true
end

-- ── Parts ───────────────────────────────────────────────────────────────
local BUTTON = 38
-- { label, icon, primary, enabled, id, run, hold, size }
function View:buttonWidth(b, height)
    local size = b.size or 35
    return self:measure(b.label, size, b.primary and "bold") + (b.icon and size + 18 or 0) + 60, height
end

function View:button(b, x, y, w, h)
    local active = on(b.enabled)
    local filled = b.primary and active
    local size = b.size or BUTTON
    local side = b.icon and size + 18 or 0
    local fg = filled and "white" or active and "ink" or "disabled"
    local inner = w - 28 - side
    local natural = self:measure(b.label, size, b.primary and "bold") + 6
    local tw = min(inner, natural)
    local box = self:box(b.label, size, tw, { bold = b.primary, align = "center", fg = fg, bg = filled and "fill" or b.on and "warning" or "paper", lines = 2 })
    if filled then self:rect(x, y, w, h, "fill", 18)
    else
        if b.on then self:rect(x, y, w, h, "warning", 18) end
        self:rect(x, y, w, h, active and "edge" or "rule", 18, 3)
    end
    local left = x + (w - side - tw) / 2
    if b.icon then self:icon(b.icon, size + 4, left, y + (h - size - 4) / 2, fg) end
    self:place(box, left + side, y + (h - box:getSize().h) / 2)
    self:target(b.id or b.label, x, y, w, h, b.run or function() end, b.enabled, b.hold)
end

-- Buttons of one width in a row.
function View:buttons(list, x, y, w, h)
    local gap = 18
    local each = floor((w - (#list - 1) * gap) / #list)
    h = h or 96
    for _, b in ipairs(list) do
        if self:measure(b.label, b.size or BUTTON, b.primary and "bold") + 6 > each - 28 - (b.icon and 56 or 0) then
            h = max(h, 2 * lineHeight(b.size or BUTTON) + 22)
        end
    end
    for i, b in ipairs(list) do self:button(b, x + (i - 1) * (each + gap), y, each, h) end
    return h
end

-- An icon alone, 96 wide.
function View:iconButton(id, name, x, y, run, o)
    o = o or {}
    local size = o.size or 96
    local active = on(o.enabled)
    if o.frame then
        if o.on then self:rect(x, y, size, size, "warning", 18) end
        self:rect(x, y, size, size, o.on and "accent" or active and "edge" or "rule", 18, o.on and 6 or 3)
    end
    if name == "←" or name == "→" then
        local mark = self:box(name, 46, size - 12, { align = "center", fg = active and "ink" or "disabled", bg = o.on and "warning" or "paper" })
        self:place(mark, x + 6, y + (size - mark:getSize().h) / 2)
    else self:icon(name, 48, x + (size - 48) / 2, y + (size - 48) / 2, active and "ink" or "disabled") end
    self:target(id, x, y, size, size, run, o.enabled, o.hold)
end

-- One choice of a few: { id, label }.
function View:segments(list, current, x, y, w, choose)
    local natural, total = {}, 0
    for i, item in ipairs(list) do
        natural[i] = self:measure(item[2], 34, "bold") + 34
        total = total + natural[i]
    end
    local spare, left, h = (w - total) / #list, x, 90
    if spare < 0 then h = 104 end
    self:rect(x, y, w, h, "edge", 18, 3)
    for i, item in ipairs(list) do
        local each = spare < 0 and floor(w / #list) or floor(natural[i] + spare)
        if i == #list then each = x + w - left end
        local chosen = item[1] == current
        if chosen then self:rect(left, y, each, h, "fill", 18) end
        local box = self:box(item[2], 34, each - 16, { align = "center", bold = chosen, lines = 2,
            fg = chosen and "white" or "ink", bg = chosen and "fill" or "paper" })
        self:place(box, left + 8, y + (h - box:getSize().h) / 2)
        if i > 1 and not chosen and list[i-1][1] ~= current then self:rect(left, y + 3, 3, h - 6, "rule") end
        self:target("segment:" .. tostring(item[1]), left, y, each, h, function() choose(item[1]) end)
        left = left + each
    end
    return h
end

-- A color as day-space red, green and blue, in the form the canvas takes.
function View:swatch(color, x, y, w, h, radius)
    local paint = color and self.rgb and Nav.Theme.color(color, true) or color and Nav.Theme.color(color, false)
    if paint then
        self:rect(x, y, w, h, "paper", radius)
        self.items[#self.items].color = paint
    end
    self:rect(x, y, w, h, "edge", radius, 3)
end

-- { id, label, on, color, run } in as many lines as they need.
function View:chips(list, x, y, w)
    local left, top, h = x, y, 90
    for _, chip in ipairs(list) do
        local side = chip.color and 54 or 0
        local cw = min(w, self:measure(chip.label, 35, "bold") + side + 62)
        if left > x and left + cw > x + w then left, top = x, top + h + 16 end
        if chip.on then self:rect(left, top, cw, h, "warning", 18) end
        self:rect(left, top, cw, h, chip.on and "accent" or "edge", 18, chip.on and 6 or 3)
        if chip.color then self:swatch(chip.color, left + 28, top + 25, 40, 40, 8) end
        local box = self:box(chip.label, 35, cw - side - 50, { bold = chip.on, bg = chip.on and "warning" or "paper", lines = 1 })
        self:place(box, left + side + 28, top + (h - box:getSize().h) / 2)
        self:target("chip:" .. chip.id, left, top, cw, h, chip.run)
        left = left + cw + 16
    end
    return top + h - y
end

function View:pager(x, y, w, h)
    local label = self:box(self.page .. " / " .. self.pages, 33, 130, { align = "center", fg = "muted" })
    local center = x + floor(w / 2)
    self:place(label, center - 65, y + (h - label:getSize().h) / 2)
    for i, step in ipairs({ -1, 1 }) do
        local to = self.page + step
        local active = to >= 1 and to <= self.pages
        local px = center + step * 118 - 48
        local mark = self:box(i == 1 and "←" or "→", 46, 96, { align = "center", fg = active and "muted" or "disabled" })
        self:place(mark, px, y + (h - mark:getSize().h) / 2)
        self:target(i == 1 and "prev" or "next", px, y + (h - 96) / 2, 96, 96, function() self:turn(to) end, active)
    end
end

function View:turn(page)
    self.page, self.anchor = page, nil
    self.moved = true
    if self.spec.turned then self.spec.turned(self, page) end
    self:refresh()
end

-- Bar, ticks and a round knob. `at` runs from 0 to 1. The finger moves the
-- knob; the page is asked for once, when it leaves the screen.
function View:slider(id, x, y, w, at, ticks, go, label)
    local shown = self.sliding and self.sliding.id == id and self.sliding.at or at
    self:rect(x, y + 50, w, 20, "paper", 10)
    if shown > 0 then self:rect(x, y + 50, max(20, floor(w * shown)), 20, "accent", 10) end
    self:rect(x, y + 50, w, 20, "edge", 10, 3)
    for _, tick in ipairs(ticks or {}) do self:rect(x + floor(w * tick) - 2, y + 32, 4, 56, "edge") end
    local knob = x + floor(w * shown) - 32
    self:rect(knob, y + 28, 64, 64, "paper", 32)
    self:rect(knob, y + 28, 64, 64, "accent", 32, 12)
    self:target(id, x - 32, y, w + 64, 120, function() end)
    local control = self.controls[#self.controls]
    control.slide = { x = x, w = w, go = go, label = label }
end

function View:minusPlus(o, x, y, width, small)
    -- o: { id, label, get, set, min, max, step, default, format, enabled }
    local bw, bh = small and 88 or 96, small and 88 or 104
    local center = x + width - (small and (bw * 2 + 96) or width / 2 + bw + (width > 700 and 116 or 86))
    local vw = small and 96 or (width > 700 and 232 or 172)
    if not small then center = x + floor((width - 2 * bw - vw) / 2) end
    local value = o.get()
    local function stepped(d)
        local inc = o.step or 1
        local v = tonumber(string.format("%.6f", value + d * inc))
        return max(o.min, min(o.max, v))
    end
    local function live() return on(o.enabled) end
    for _, d in ipairs({ -1, 1 }) do
        local to = stepped(d)
        local can = live() and to ~= value
        local left = d < 0 and center or center + bw + vw
        self:rect(left, y, bw, bh, can and "edge" or "rule", 18, 3)
        local sign = self:box(d < 0 and "−" or "+", 50, bw - 16, { align = "center", fg = can and "ink" or "disabled" })
        self:place(sign, left + 8, y + (bh - sign:getSize().h) / 2)
        self:target((d < 0 and "minus" or "plus") .. ":" .. o.id, left, y, bw, bh, function()
            o.set(to)
            self:refresh()
        end, can, o.hold_step and function()
            local v = max(o.min, min(o.max, tonumber(string.format("%.6f", value + d * o.hold_step))))
            if live() and v ~= value then o.set(v); self:refresh() end
        end)
    end
    local shown = o.format and o.format(value) or tostring(value)
    local size = small and 40 or min(58, floor(58 * vw / max(1, self:measure(shown, 58, "serif"))))
    local box = self:box(shown, size, vw, { serif = true, align = "center", fg = live() and "ink" or "disabled" })
    self:place(box, center + bw, y + (bh - box:getSize().h) / 2)
    self:target("value:" .. o.id, center + bw, y, vw, bh, function()
        FernNumber.edit({ label = o.label, get = o.get, set = o.set, min = o.min, max = o.max, step = o.step,
            default = o.default, format = o.format }, self)
    end, o.enabled)
    return bh
end

-- ── Rows ────────────────────────────────────────────────────────────────
-- A row is { id, height, draw(y), group }. Heights come from the text alone,
-- so only the page on screen is ever drawn.
function View:section(label, x, w, o)
    o = o or {}
    local lines = self:lines(label, 31, w - 16 - (o.side or 0), o.cap or 2, "bold")
    local top = o.top or 28
    local h = top + lines * lineHeight(31, "bold") + 10
    if o.run then h = max(h, 86) end
    return { id = "section:" .. label, height = h, heading = true, draw = function(y)
        local th = lines * lineHeight(31, "bold")
        local ty = o.run and y + (h - th) / 2 or y + top
        self:place(self:box(label, 31, w - 16 - (o.side or 0), { bold = true, fg = "accent", lines = lines }), x + 8, ty)
        if o.value then
            local side = o.run and 50 or 8
            local box = self:box(o.value, 33, 120, { align = "right", fg = "muted" })
            self:place(box, x + w - side - 120, y + (h - box:getSize().h) / 2)
        end
        if o.run then
            self:icon("arrow", 34, x + w - 42, y + (h - 34) / 2, "muted")
            self:target("section:" .. label, x, y, w, h, o.run)
        end
    end }
end

-- o: id, text, sub, value, num, icon, swatch, check, tick, current, chevron,
--    enabled, run, hold, indent, rule, pre, size, min, cap, tail, kept
function View:row(o, x, w)
    local active = on(o.enabled)
    local size = o.size or 38
    local left = x + (o.indent or 0)
    local ahead = o.check ~= nil and not o.check_last
    local iw = (o.icon or o.pre or ahead) and (o.check ~= nil and 50 or 48) + (o.pre and 18 or 26) or 0
    if o.swatch then iw = iw + 66 end
    if o.hollow then iw = o.hollow end
    local vtext = o.num ~= nil and tostring(o.num) or o.value
    local vw = 0
    if vtext then vw = min(self:numberWidth(vtext, 33) + 6, floor(w * 0.46)) end
    local right = vw + (o.tick and 58 or 0) + (o.chevron and 46 or 0) + (o.check_last and 50 or 0)
    local tw = x + w - 8 - left - 8 - iw - right - (right > 0 and 24 or 0)
    local cap = o.cap or 2
    local lines = self:keptLines(o.kept, "text", o.text, size, tw, cap)
    local text_h = lines * lineHeight(size)
    local sub_lines = o.sub and self:keptLines(o.kept, "sub", o.sub, 31, tw, 3) or 0
    local content = text_h + (o.sub and sub_lines * lineHeight(31) + 4 or 0)
    local height = max(o.min or 106, content + (o.min and 12 or 28)) + (o.rule == false and 0 or 3)
    return { id = o.id or o.text, height = height, current = o.current, draw = function(y)
        local bg = o.current and "warning" or "paper"
        if o.current then self:rect(left - 20, y, x + w + 20 - left + 20, height - (o.rule == false and 0 or 3), "warning") end
        local h = height - (o.rule == false and 0 or 3)
        local fg = active and "ink" or "disabled"
        local cx = left + 8
        if o.check ~= nil then
            self:icon(o.check and "boxcheck" or "box", 50, ahead and cx or x + w - 58, y + (h - 50) / 2, active and "accent" or "disabled")
        elseif o.pre then self:icon(o.pre, 34, cx, y + (h - 34) / 2, active and "accent" or "disabled")
        elseif o.icon then self:icon(o.icon, 48, cx, y + (h - 48) / 2, active and "accent" or "disabled") end
        if o.swatch then self:swatch(o.swatch, cx, y + (h - 40) / 2, 40, 40, 8) end
        cx = cx + iw
        local ty = y + (h - content) / 2
        self:place(self:box(o.text, size, tw, { fg = fg, bg = bg, lines = lines }), cx, ty)
        if o.sub then
            self:place(self:box(o.sub, 31, tw, { fg = active and "muted" or "ink", bg = bg, lines = sub_lines }), cx, ty + text_h + 4)
        end
        local rx = x + w - 8
        if o.tick then self:icon("check", 44, rx - 44, y + (h - 44) / 2, "accent") end
        if o.chevron then self:icon("arrow", 34, rx - 34, y + (h - 34) / 2, "muted") end
        if vtext then
            local box = self:box(vtext, 33, vw, { align = "right", fg = active and "muted" or "disabled", bg = bg, lines = 2 })
            self:place(box, rx - (o.tick and 58 or 0) - (o.chevron and 46 or 0) - vw, y + (h - box:getSize().h) / 2)
        end
        if o.rule ~= false then self:rect(left, y + height - 3, x + w - left, 3, "rule") end
        if o.run or o.hold then
            if o.tail and active then
                self:target("tail:" .. tostring(o.id or o.text), rx - right - 24, y, right + 44, h, o.tail)
            end
            self:target(o.id or o.text, left, y, x + w - left, h, o.run or function() end, o.enabled, o.hold)
        end
    end }
end

function View:stepRow(o, x, w)
    local tw = w - 16 - 290
    local lines = self:lines(o.label, 38, tw, 2)
    local height = max(109, lines * lineHeight(38) + 31)
    return { id = o.id, height = height, draw = function(y)
        local box = self:box(o.label, 38, tw, { lines = lines, fg = on(o.enabled) and "ink" or "disabled" })
        self:place(box, x + 8, y + (height - 3 - box:getSize().h) / 2)
        self:minusPlus(o, x, y + (height - 3 - 88) / 2, w - 8, true)
        self:rect(x, y + height - 3, w, 3, "rule")
    end }
end

-- A paragraph as rows, one per line of a page's height, so long help pages.
-- `blanks` keeps the empty lines.
function View:paragraphs(text, x, w, headings, o)
    o = o or {}
    local titles, rows = {}, {}
    for _, heading in ipairs(headings or {}) do titles[heading] = true end
    local size = o.size or 38
    local n = 0
    for line in (text .. "\n"):gmatch("(.-)\n") do
        n = n + 1
        if line == "" then
            if o.blanks then rows[#rows + 1] = { id = n .. ":", height = lineHeight(size, o.style), draw = function() end } end
        else
            if titles[line] then rows[#rows + 1] = self:section(line, x, w)
            else
                local box = self:box(line, size, w - 16, { style = o.style })
                local count, step = box:getAllLineCount(), lineHeight(size, o.style)
                box:free()
                local paragraph = {} -- the same words may come again
                for first = 1, count do
                    rows[#rows + 1] = { id = n .. ":" .. first .. ":" .. line, height = step + (first == count and 18 or 0), line = paragraph,
                        draw = function(y, run)
                            local part = self:box(line, size, w - 16, { style = o.style, fg = o.fg, height = run * step })
                            if first > 1 then part:scrollLines(first - 1) end
                            self:place(part, x + 8, y)
                        end, run = true }
                end
            end
        end
    end
    return rows
end

-- Pages of rows. A group's heading goes with its first row, and stands at the
-- top of the next page when the group goes on there.
function Nav.paginate(rows, height)
    local pages, page, used, group = {}, nil, 0, nil
    for i, row in ipairs(rows) do
        local head = row.group and (not page or row.group ~= group) and row.group.height or 0
        -- A bare heading never closes a page.
        local need = row.height + (row.heading and rows[i+1] and rows[i+1].height or 0)
        if page and used + head + need > height then page = nil end
        if not page then
            page, used, group = { first = i }, 0, nil
            pages[#pages + 1] = page
            head = row.group and row.group.height or 0
        end
        if head > 0 then
            page[#page + 1] = { row = row.group, y = used }
            used = used + head
        end
        group = row.group
        page[#page + 1] = { row = row, y = used }
        used = used + row.height
        page.height, page.last = used, i
    end
    if #pages == 0 then pages[1] = { height = 0 } end
    return pages
end

local function drawPage(page, y)
    local i = 1
    while page[i] do
        local part = page[i]
        if part.row.run == true then -- lines of one paragraph, drawn as one box
            local run = 1
            while page[i+run] and page[i+run].row.line == part.row.line do run = run + 1 end
            part.row.draw(y + part.y, run)
            i = i + run
        else
            part.row.draw(y + part.y)
            i = i + 1
        end
    end
end

-- The page that shows the same first row as before a filter, a removal or the
-- Undo bar changed the list; at first, the page of the current row.
local function choosePage(self, pages, rows)
    self.pages = max(1, #pages)
    if not self.moved then
        local want
        if self.anchor ~= nil then
            for i, row in ipairs(rows) do if row.id == self.anchor then want = i break end end
        elseif not self.placed then
            for i, row in ipairs(rows) do if row.current then want = i break end end
        end
        for i, page in ipairs(pages) do
            if want and page.first and want >= page.first and want <= page.last then self.page = i end
        end
    end
    self.placed, self.moved = true, nil
    self.page = max(1, min(self.page, self.pages))
    local first = pages[self.page].first
    self.anchor = first and rows[first].id or nil
end

function View:empty(icon, title, text, x, y, w, h)
    local head = self:box(title, 48, w - 80, { serif = true, align = "center" })
    local body = text and text ~= "" and self:box(text, 38, w - 80, { align = "center", fg = "muted" })
    local total = 96 + 26 + head:getSize().h + (body and 26 + body:getSize().h or 0)
    local top = y + max(0, floor((h - total) / 2))
    self:icon(icon, 96, x + (w - 96) / 2, top, "accent")
    self:place(head, x + 40, top + 122)
    if body then self:place(body, x + 40, top + 148 + head:getSize().h) end
    return total
end

-- ── Composition ─────────────────────────────────────────────────────────
local function heading(self, x, y, w, least, tight, actions)
    local s = self.spec
    local left, right = x, x + w
    local s_left = get(s.left, self)
    local size = tight and 46 or 54
    if s_left then left = left + 96 + 20 end
    local tools = {}
    for _, tool in ipairs(get(s.tools, self) or {}) do tools[#tools + 1] = tool end
    local closes = get(s.close, self) ~= false
    if closes and not actions then tools[#tools + 1] = { id = "close", icon = "x", run = function() self:dismiss() end } end
    right = right - #tools * 96
    local widths, buttons_w = {}, 0
    for i, b in ipairs(actions or {}) do
        widths[i] = self:buttonWidth(b)
        buttons_w = buttons_w + widths[i] + 14
    end
    right = right - buttons_w
    local mark = get(s.icon, self)
    if mark then left = left + 72 end
    local tw = right - left - 20
    local name = get(s.title, self)
    local title = self:box(name, size, tw, { serif = true,
        lines = s.title_lines and self:lines(name, size, tw, s.title_lines, "serif") or self.full and 2 or 3 })
    local sub_text = get(s.subtitle, self)
    local sub = sub_text and sub_text ~= "" and self:box(sub_text, 31, tw, { fg = "muted", lines = 2 })
    local text_h = title:getSize().h + (sub and sub:getSize().h + 4 or 0)
    local h = max(least, text_h + 28)
    if s_left then self:iconButton(s_left.id or "left", s_left.icon, x, y + (h - 96) / 2, s_left.run, { hold = s_left.hold }) end
    if mark then self:icon(mark, 52, left - 72, y + (h - 52) / 2, mark == "book-action-warning" and "ink" or "accent") end
    self:place(title, left, y + (h - text_h) / 2)
    if sub then
        local sy = y + (h - text_h) / 2 + title:getSize().h + 4
        self:place(sub, left, sy)
        if s.tapped then self:target("subtitle", left, y, tw, h, s.tapped, nil, s.tapped_hold) end
    end
    for i, tool in ipairs(tools) do
        self:iconButton(tool.id, tool.icon, right + (i - 1) * 96, y + (h - 96) / 2, tool.run,
            { enabled = tool.enabled, hold = tool.hold })
    end
    local bx = right + #tools * 96 + 14
    for i, b in ipairs(actions or {}) do
        self:button(b, bx, y + (h - 88) / 2, widths[i], 88)
        bx = bx + widths[i] + 14
    end
    return h
end

local function composePage(self)
    local s = self.spec
    local W_, H_ = Screen:getWidth(), Screen:getHeight()
    self.field_ids = {}
    self:rect(0, 0, W_, H_, "paper")
    local lead = get(s.left, self) and 20 or 44
    local y = heading(self, lead, 0, W_ - lead - 24, 140)
    self:rect(0, y, W_, 3, "line")
    y = y + 3
    local x, w = 44, W_ - 88
    if s.tabs then y = y + s.tabs(self, x, y, w) end
    local bottom = H_
    local covered = s.reserve and s.reserve(self)
    local foot = get(s.footer, self)
    if s.under then bottom = bottom - s.under(self, 0, H_, W_) end
    if not s.list then
        if foot then bottom = bottom - 127 end
        s.body(self, x, y, w, bottom - y)
    else
        local columns = get(s.columns, self) and Nav.landscape() and 2 or 1
        local cw = columns == 2 and floor((w - 56) / 2) or w
        local footer_top = bottom - 127
        local room = min(covered or bottom, foot and footer_top or bottom) - y - 8
        local rows, none = s.list(self, x, cw, room)
        local function split(room)
            local pages = Nav.paginate(rows, room)
            if columns == 1 then return pages end
            local pairs_ = {}
            for i = 1, #pages, 2 do
                local a, b = pages[i], pages[i+1]
                pairs_[#pairs_ + 1] = { a, b, first = a.first, last = (b or a).last }
            end
            return pairs_
        end
        local end_ = covered and min(bottom, covered) or bottom
        local pages = split(end_ - y - 8)
        if foot or #pages > 1 then
            bottom = footer_top
            end_ = covered and min(bottom, covered) or bottom
            pages = split(end_ - y - 8)
        end
        choosePage(self, pages, rows)
        if #rows == 0 then
            self:empty(none[1], none[2], none[3], x, y, w, bottom - y)
        elseif columns == 1 then drawPage(pages[self.page], y)
        else
            local shown = pages[self.page]
            for i = 1, 2 do
                if shown[i] then
                    -- Rows were measured at the left column. Move what the
                    -- right one draws.
                    local items, controls = #self.items, #self.controls
                    drawPage(shown[i], y)
                    if i == 2 then
                        for k = items + 1, #self.items do self.items[k].x = self.items[k].x + cw + 56 end
                        for k = controls + 1, #self.controls do self.controls[k].x = self.controls[k].x + cw + 56 end
                    end
                end
            end
        end
    end
    local paged = s.list and self.pages > 1
    if foot or paged then
        self:rect(0, bottom, W_, 3, "line")
        local fy, left, right = bottom + 3 + 16, 30, W_ - 30
        foot = foot or {}
        local lists = { foot.left or {}, foot.right or {} }
        local widths, total = {}, 0
        for side = 1, 2 do
            for _, b in ipairs(lists[side]) do
                b.size = 35
                widths[b] = self:buttonWidth(b)
                total = total + widths[b] + 14
            end
        end
        local room = W_ - 60 - (paged and 360 or 0)
        local shrink = total > room and room / total or 1
        for _, b in ipairs(lists[1]) do
            local bw = floor(widths[b] * shrink)
            self:button(b, left, fy, bw, 92)
            left = left + bw + 14
        end
        for i = #lists[2], 1, -1 do
            local b = lists[2][i]
            local bw = floor(widths[b] * shrink)
            right = right - bw
            self:button(b, right, fy, bw, 92)
            right = right - 14
        end
        if paged then
            local pw = 340
            local px = #lists[1] == 0 and #lists[2] == 0 and (s.pager == "left" and 10 or (W_ - pw) / 2)
                or #lists[2] == 0 and right - pw or left + (right - left - pw) / 2
            self:pager(floor(px), fy, pw, 92)
        end
    end
    return W_, H_
end

local function composeWindow(self)
    local s = self.spec
    local W_, H_ = Screen:getWidth(), Screen:getHeight()
    local kb = self:keyboardHeight()
    local land = W_ > H_
    local tight = kb > 0 and land
    self.field_ids = {}
    local w = min(tight and 1560 or get(s.width, self) or 1072, W_ - 64)
    if s.wide then w = W_ end
    local footer = get(s.footer, self) or {}
    local head_actions
    if tight then
        head_actions = {}
        for _, line in ipairs(footer) do
            for _, b in ipairs(line) do head_actions[#head_actions + 1] = b end
        end
        footer = {}
    end
    local x, inner = 36, w - 72
    local y = 4
    if s.title then
        local lead = get(s.left, self) and 18 or 38
        y = y + heading(self, lead, y, w - lead - 24, tight and 100 or 134, tight, head_actions)
        self:rect(4, y, w - 8, 3, "line")
        y = y + 3
    end
    -- The footer is measured before the body, which gets what is left.
    local foot_h = 0
    for _, line in ipairs(footer) do
        local two = false
        local each = floor((inner - (#line - 1) * 18) / #line)
        for _, b in ipairs(line) do
            if self:measure(b.label, BUTTON, b.primary and "bold") + 6 > each - 28 - (b.icon and 56 or 0) then two = true end
        end
        line.height = two and max(96, 2 * lineHeight(BUTTON) + 22) or 96
        foot_h = foot_h + line.height + 16
    end
    if foot_h > 0 then foot_h = foot_h + 24 + 14 end
    local room = H_ - kb - 40 - y - foot_h - 4
    if s.list then
        local rows, none = s.list(self, x, inner)
        local pages = Nav.paginate(rows, room - 12)
        local paged = #pages > 1
        if paged then pages = Nav.paginate(rows, room - 112) end
        choosePage(self, pages, rows)
        if #rows == 0 then
            y = y + 60 + self:empty(none[1], none[2], none[3], x, y + 60, inner, 0) + 60
        else
            local top = s.pad and 22 or 0
            drawPage(pages[self.page], y + top)
            y = y + top + (paged and room - 112 or pages[self.page].height) + (s.pad and 10 or 0)
        end
        if paged then
            self:pager(x, y, inner, 96)
            y = y + 100
        end
    elseif s.body then
        y = y + s.body(self, x, y, inner, room)
    end
    if #footer > 0 then
        y = y + 24
        for _, line in ipairs(footer) do
            self:buttons(line, x, y, inner, line.height)
            y = y + line.height + 16
        end
        y = y + 14
    end
    local h = y + 4
    local items = self.items
    self.items = {}
    self:rect(0, 0, w, h, "paper", s.wide and 0 or 28)
    self:rect(0, 0, w, h, "edge", s.wide and 0 or 28, 4)
    for _, item in ipairs(items) do table.insert(self.items, item) end
    return w, h
end

function View.build(self) return (self.full and composePage or composeWindow)(self) end

-- FernWindow centers and paints a modal canvas at its own place, and leaves a
-- plain one to its owner. The flag is up only while it does.
function View:layout()
    self.modal = not self.full
    Canvas.layout(self)
    self.modal = false
    self.kb = self:keyboardHeight()
    if self.full then
        self.dimen.x, self.dimen.y = 0, 0
    else
        local H_ = Screen:getHeight()
        local place = get(self.spec.place, self)
        if self.kb > 0 then self.dimen.y = max(8, floor((H_ - self.kb - self.dimen.h) / 2))
        elseif place == "bottom" then self.dimen.y = H_ - self.dimen.h - (self.spec.wide and 0 or 50)
        elseif place == "top" then self.dimen.y = self.spec.wide and 0 or 50 end
    end
end

function View:paintTo(bb, x, y)
    if self.closed then return end
    if self.theme ~= Nav.Theme.resolved() or self.rgb ~= Screen:isColorEnabled()
            or self.screen_w ~= Screen:getWidth() or self.screen_h ~= Screen:getHeight()
            or self.kb ~= self:keyboardHeight() then self:layout() end
    self.modal = not self.full
    Canvas.paintTo(self, bb, x, y)
    self.modal = false
end

function View:refresh(mode)
    if self.closed then return end
    local old = self.dimen
    self:layout()
    local moved = not self.full and (old.w ~= self.dimen.w or old.h ~= self.dimen.h or old.y ~= self.dimen.y)
    UI:setDirty(moved and "all" or self, mode or "ui", old:combine(self.dimen))
end

function View:clearItems()
    Canvas.clearItems(self)
end

function View:onSetDimensions() self:refresh() end

function View:onSuspend()
    for _, field in pairs(self.inputs or {}) do
        field.shown = false -- cancel a pending reopen after rotation
        field.input:onCloseKeyboard()
    end
end

function View:free()
    if self.closed then return end
    local inputs = self.inputs
    self.inputs = {}
    for _, field in pairs(inputs or {}) do if field.input then W.closeInput(field.input) end end
    Canvas.free(self)
end

function View:onCloseWidget()
    if self.closed then return end
    self:free()
    UI:setDirty(nil, "ui", self.dimen)
    if self.spec.onClose then self.spec.onClose(self.reason or "close") end
end

-- The × and a tap outside end the visit. Back goes to the window before.
function View:dismiss()
    if self.closed then return true end
    if self.spec.leave and self.spec.leave(self) then return true end
    self:close("cancel")
    if self.spec.cancel then self.spec.cancel() end
    return true
end

function View:onBack()
    if self.closed then return true end
    if self:hideKeyboard() then return true end
    if self.spec.back then
        self:close("back")
        self.spec.back()
        return true
    end
    return self:dismiss()
end

-- Close this window, then do the next thing.
function View:after(run)
    return function()
        self:close("next")
        if run then run() end
    end
end

function View:onPageForward()
    if self:control("next") then return self:activate("next") end
    return true
end
function View:onPageBack()
    if self:control("prev") then return self:activate("prev") end
    return true
end
function View:onKeyPress(key) return Canvas.onKeyPress(self, key) or true end
function View:onKeyRepeat() return true end

-- A window under another one hears nothing, except under its own keyboard and
-- under the narration player: that one hands on every touch that isn't its own.
local function handsOn(w) return w._plugin_chrome and w._minimized and w.ui_widget ~= nil end
function View:reached()
    local input = self:keyboardShown()
    local stack = UI._window_stack
    if type(stack) ~= "table" then return true end
    for i = #stack, 1, -1 do
        local w = stack[i].widget
        if w == self then return true end
        if not w.toast and not w.invisible and not handsOn(w) and not (input and w == input.keyboard) then return false end
    end
    return true
end

function View:handleEvent(event)
    if event.handler == "onGesture" and not self.closed then
        if not self:reached() then return false end
        local ev = event.args[1]
        for _, id in ipairs(self.field_ids or {}) do
            local input = self.inputs[id] and self.inputs[id].input
            if input and input.dimen and input:handleEvent(event) then
                if self.kb ~= self:keyboardHeight() then self:refresh() end
                return true
            end
        end
        return self:onGesture(ev)
    end
    return Canvas.handleEvent(self, event)
end

local function sliderAt(self, ev, pos)
    local d = self.dimen
    for _, c in ipairs(self.controls) do
        if c.slide then
            local p = ev.pos
            local x, y = p.x - d.x, p.y - d.y
            local mine = self.sliding and self.sliding.id == c.id
            if mine or (x >= c.x and y >= c.y and x < c.x + c.w and y < c.y + c.h) then
                pos = pos or p
                return c, max(0, min(1, (pos.x - d.x - c.slide.x) / c.slide.w))
            end
        end
    end
end

function View:slideTo(c, at)
    self.sliding = nil
    c.slide.go(at)
end

function View:onGesture(ev)
    if self.closed then return end
    local d, ges = self.dimen, ev.ges
    local x, y = ev.pos.x - d.x, ev.pos.y - d.y
    if not self.sliding and (x < 0 or y < 0 or x >= d.w or y >= d.h) then
        if ges == "tap" and not self:hideKeyboard() then self:onBack() end
        return true
    end
    if ges == "pan" or ges == "hold_pan" or ges == "pan_release" or ges == "hold_release" or ges == "tap" or ges == "swipe" then
        local c, at = sliderAt(self, ev, ges == "swipe" and ev.end_pos or nil)
        if c then
            if ges == "pan" or ges == "hold_pan" then
                if not self.sliding or math.abs(self.sliding.at - at) >= 0.01 then
                    self.sliding = { id = c.id, at = at }
                    self:refresh("fast")
                end
            else self:slideTo(c, at) end
            return true
        end
    end
    if ges == "tap" or ges == "hold" then
        for _, c in ipairs(self.controls) do
            if x >= c.x and y >= c.y and x < c.x + c.w and y < c.y + c.h then
                return self:activate(c.id, ges == "hold")
            end
        end
    elseif ges == "swipe" then
        local way = BD.flipDirectionIfMirroredUILayout(ev.direction)
        if way == "west" then return self:onPageForward()
        elseif way == "east" then return self:onPageBack()
        elseif way == "south" and self.full then return self:dismiss()
        elseif way ~= "north" and way ~= "south" then
            -- The diagonal swipe that cleans the screen everywhere else.
            UI:setDirty(nil, "full")
            return false
        end
    elseif ges == "multiswipe" and self.full then return self:dismiss() end
    return true
end

-- spec: title, subtitle, icon, left, tools, close, tabs, list or body, footer,
-- place, width, keyboard (a field id), onClose, back, cancel, start
function Nav.open(spec, full)
    local view = View:new{ spec = spec, full = full and true or false }
    UI:show(view)
    if spec.keyboard then
        view.is_always_active = true
        view:keyboard(spec.keyboard)
    end
    return view
end
function Nav.page(spec) return Nav.open(spec, true) end
function Nav.window(spec) return Nav.open(spec, false) end

function Nav.cancel(view, label)
    return { label = label or _("Cancel"), id = "cancel", run = function() view():dismiss() end }
end

function Nav.disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end
Nav.Theme = package.loaded.kobo_theme or dofile(dir .. "KoboThemeLoad.lua")
Nav.lineHeight = lineHeight
-- A line in a text field, which stock spaces wider.
function Nav.fieldLine(px) return floor(1.3 * face(px).size + 0.5) end

-- ── The open book ───────────────────────────────────────────────────────
function Nav.bookTitle(ui)
    local props = ui.doc_props
    return props and (props.display_title or props.title) or ""
end

function Nav.pageLabel(ui, page)
    if ui.pagemap and ui.pagemap:wantsPageLabels() then
        local xp = ui.document:getPageXPointer(page)
        local label = xp and ui.pagemap:getXPointerPageLabel(xp, true)
        if label and label ~= "" then return label end
    end
    if ui.document:hasHiddenFlows() then
        local flow = ui.document:getPageFlow(page)
        local n = ui.document:getPageNumberInFlow(page)
        return flow > 0 and T("[%1]%2", n, flow) or tostring(n)
    end
    return tostring(page)
end

local function lastLabel(ui)
    if ui.pagemap and ui.pagemap:wantsPageLabels() then return ui.pagemap:getLastPageLabel(true) end
    return tostring(ui.document:getPageCount())
end

function Nav.chapterAt(ui, page)
    local title = ui.toc and ui.toc:getTocTitleByPage(page) or ""
    return title ~= "" and title or nil
end

function Nav.where(ui, page)
    local chapter = Nav.chapterAt(ui, page)
    local at = T(_("Page %1"), Nav.pageLabel(ui, page))
    return chapter and at .. " · " .. chapter or at
end

function Nav.jump(ui, page, xpointer)
    ui.link:addCurrentLocationToStack()
    if xpointer then ui:handleEvent(Event:new("GotoXPointer", xpointer, xpointer))
    else ui:handleEvent(Event:new("GotoPage", page)) end
end

-- A return offered for one jump may only consume that jump's origin.
function Nav.returnToLocation(link, origin)
    local stack = link.location_stack
    if not stack or stack[#stack] ~= origin then return false end
    local same, current = link:compareLocationToCurrent(origin)
    if not same then
        link:onGoBackLink()
        return true
    end

    link:popFromLocationStack()
    local paging = link.ui.paging
    -- ReaderLink matches PDFs by page number alone.
    if paging and not util.tableEquals(origin, current) then
        local saved, here = origin[1], current[1]
        -- Closing Skim may already have restored the reading zoom.
        if saved.zoom ~= here.zoom or saved.rotation ~= here.rotation
            or (saved.visible_area == nil) ~= (here.visible_area == nil) then return true end
        -- Like a pinned PDF position, recalculate before restoring the viewport.
        -- A same-page restore otherwise emits PageUpdate after the restore.
        if paging.current_page == origin[1].page then paging.current_page = 0 end
        paging:onRestoreBookLocation(origin)
        paging.visible_area = paging.view.visible_area
    end
    return true
end

-- ── Chapters ────────────────────────────────────────────────────────────
-- The page number of a contents entry, in each of stock's forms
-- (ReaderToc:onShowToc): labels, hidden flows, a corrected bogus page.
function Nav.tocPage(ui, v)
    local doc = ui.document
    if ui.pagemap and ui.pagemap:wantsPageLabels() then
        return ui.pagemap:cleanPageLabel(ui.pagemap:getXPointerPageLabel(v.xpointer) or "")
    end
    if doc:hasHiddenFlows() then
        local flow, n = doc:getPageFlow(v.page), doc:getPageNumberInFlow(v.page)
        if v.orig_page then
            local old_flow, old = doc:getPageFlow(v.orig_page), doc:getPageNumberInFlow(v.orig_page)
            if flow == 0 and old_flow == flow then return T("(%1) %2", old, n)
            elseif flow == 0 then return T("[%1]%2", old, old_flow)
            elseif old_flow == flow then return T("[(%1) %2]%3", old, n, flow) end
            return T("([%1]%2) [%3]%4", old, old_flow, n, flow)
        end
        return flow == 0 and tostring(n) or T("[%1]%2", n, flow)
    end
    if v.orig_page then return T("(%1) %2", v.orig_page, v.page) end
    return tostring(v.page)
end

local function nodeKey(i, v) return i .. ":" .. tostring(v.title) end

function Nav.chapters(toc)
    local ui = toc.ui
    toc:fillToc()
    local items = toc.toc or {}
    -- The groups the reader opened stay open while the book is.
    local open = toc._fern_open_chapters or {}
    toc._fern_open_chapters = open
    local pageno = toc.pageno or ui:getCurrentPage()
    local current = #items > 0 and toc:getTocIndexByPage(pageno) or nil
    local function reveal(index)
        local depth = items[index].depth
        for i = index - 1, 1, -1 do
            if items[i].depth < depth then
                depth = items[i].depth
                open[nodeKey(i, items[i])] = true
            end
        end
    end
    if current then
        local i = current
        repeat reveal(i); i = i + 1 until not items[i] or items[i].page ~= pageno
    end
    local lengths = G_reader_settings:isTrue("toc_items_show_chapter_length")
    if lengths and #items > 0 then
        if ui.pagemap and ui.pagemap:wantsPageLabels() then toc:completeTocWithChapterLengthsFromPagemap()
        else toc:completeTocWithChapterLengths() end
    end

    local view, asking, query
    local function jump(v)
        view:close("jump")
        Nav.jump(ui, v.page, v.xpointer)
    end
    local function full(v)
        W.notice{ text = toc:cleanUpTocTitle(v.title, true), parent = view }
    end
    local function search()
        local text = util.trim(view:text("chapters"))
        query = text ~= "" and text or nil
        view.page, view.anchor, view.placed = 1, nil, true
        if not view:hideKeyboard() then view:refresh() end
    end
    local per_page, font_size = Nav.chosenRows("toc_items")

    -- What was measured and prepared for each entry, for as long as the page is open.
    local known = {}
    local function entry(i, v)
        if not known[i] then
            local page = Nav.tocPage(ui, v)
            if lengths and v.chapter_length then page = page .. T("  (%1)", v.chapter_length) end
            known[i] = { title = toc:cleanUpTocTitle(v.title, true), page = page }
        end
        return known[i]
    end

    local function list(v_, x, w)
        local rows, wanted = {}, nil
        if query then
            wanted = {}
            local depth = 0
            for i = #items, 1, -1 do
                local v = items[i]
                if v.depth < depth or query == "*" or util.stringSearch(v.title, query) ~= 0 then
                    wanted[i], depth = true, v.depth
                end
            end
        end
        local size = font_size and Screen:scaleBySize(font_size) or nil
        local least = per_page and floor((Screen:getHeight() - 270) / per_page) or font_size and size + 50 or nil
        local skip
        for i, v in ipairs(items) do
            if skip and v.depth <= skip then skip = nil end
            if not skip and (not wanted or wanted[i]) then
                local parent = items[i+1] and items[i+1].depth > v.depth
                local shown = query or open[nodeKey(i, v)]
                local here = i == current
                local below
                if parent and not shown then
                    skip = v.depth
                    -- A closed group that holds the current chapter names it.
                    if current and current > i then
                        local inside = true
                        for j = i + 1, current do if items[j].depth <= v.depth then inside = false break end end
                        if inside then below = entry(current, items[current]).title end
                    end
                end
                local kept = entry(i, v)
                rows[#rows + 1] = v_:row({ id = nodeKey(i, v), text = kept.title, sub = below, kept = kept,
                    num = kept.page, pre = parent and (shown and "chevron-down" or "arrow") or nil,
                    hollow = parent and 52 or toc:getMaxDepth() > 1 and v.depth == 1 and 52 or 0,
                    indent = v.depth > 1 and 60 * min(v.depth - 1, 4) or 0, rule = parent and true or false,
                    current = here or below ~= nil, tick = here or below ~= nil, size = size, min = least,
                    run = function()
                        if not parent or query then return jump(v) end
                        open[nodeKey(i, v)] = not shown or nil
                        view:refresh()
                    end,
                    -- The number of a part still opens the part's own page.
                    tail = parent and function() jump(v) end or nil,
                    hold = function() full(v) end }, x, w)
            end
        end
        if #rows > 0 then return rows end
        if query then return rows, { "search", _("No results in table of contents") } end
        return rows, { "list", _("This book has no contents"), _("Book map and Go to page still work.") }
    end

    local symbol = (toc:getTitle():gsub("^" .. _("Table of contents"):gsub("%p", "%%%0"), ""))
    view = Nav.page{
        title = _("Chapters") .. symbol, subtitle = Nav.bookTitle(ui), list = list,
        tools = #items > 0 and { { id = "search", icon = "search", run = function()
            asking = not asking
            query = nil
            view.anchor, view.placed = nil, false
            if not asking then
                W.closeInput(view.inputs.chapters.input)
                view.inputs.chapters, view.is_always_active = nil, nil
                return view:refresh()
            end
            view.is_always_active = true
            view:refresh()
            view:keyboard("chapters")
        end } } or nil,
        tabs = function(v, x, y, w)
            if not asking then return 0 end
            local button = { label = _("Search"), primary = true, run = search, id = "find" }
            local bw = v:buttonWidth(button)
            v:field("chapters", { hint = _("Search chapters"), enter = search }, x, y + 22, w - bw - 18, 96)
            v:button(button, x + w - bw, y + 22, bw, 96)
            return 128
        end,
    }
    toc.toc_menu = nil
    return view
end

-- ── Rows per page, for Chapters and the marks list ──────────────────────
-- Stock saves both numbers of a list as soon as a book opens, copied from the
-- file browser's or 14, and shows them in its settings from then on. Those
-- start values are no choice: the rows stay as drawn. What was copied is noted
-- here, so the file browser's number can change later. Without a note, its
-- number of today has to do.
function Nav.noteStart(class, list)
    local init = type(class) == "table" and class.init
    if type(init) ~= "function" then return end
    class.init = function(...)
        local fresh = G_reader_settings:hasNot(list .. "_per_page")
        init(...)
        local per_page = G_reader_settings:readSetting(list .. "_per_page")
        if fresh and per_page then
            G_reader_settings:saveSetting("fern_" .. list .. "_start",
                { per_page = per_page, font_size = G_reader_settings:readSetting(list .. "_font_size") })
        end
    end
end

-- The rows per page and the font size the reader chose for a list, else nil.
function Nav.chosenRows(list)
    local Menu = require("ui/widget/menu")
    local drawn = Menu.items_per_page_default
    local start = G_reader_settings:readSetting("fern_" .. list .. "_start")
        or { per_page = G_reader_settings:readSetting("items_per_page"), font_size = G_reader_settings:readSetting("items_font_size") }
    local first = start.per_page or drawn
    local per_page = G_reader_settings:readSetting(list .. "_per_page")
    local size = G_reader_settings:readSetting(list .. "_font_size")
    -- Stock's settings also save the size that goes with the rows.
    for _i, rows in ipairs({ per_page or first, first, drawn }) do
        if size == Menu.getItemFontSize(rows) then size = nil end
    end
    if size == start.font_size then size = nil end
    if per_page == first or per_page == drawn then per_page = nil end
    return per_page, size
end

-- ── Go to page ──────────────────────────────────────────────────────────
-- What the number pad holds, as a page. Nil and a message when it is none.
function Nav.typedPage(ui, text)
    if text == "" then return nil end
    local doc = ui.document
    local last = doc:getPageCount()
    if ui.pagemap and ui.pagemap:wantsPageLabels() then
        local _index, page = ui.pagemap:getPageLabelProps(ui.pagemap:cleanPageLabel(text))
        if page then return page end
        return nil, T(_("This book has no page %1."), text)
    end
    local n, flow = text:match("^%[(%d+)%](%d*)$")
    if n and doc:hasHiddenFlows() then
        n, flow = tonumber(n), tonumber(flow) or 0
        local total = doc.flows[flow] ~= nil and doc:getTotalPagesInFlow(flow) or 0
        if n < 1 or n > total then return nil, T(_("This book has no page %1."), text) end
        if flow > 0 then return doc:getFirstPageInFlow(flow) + n - 1 end
        local page = 0
        for _i = 1, n do page = doc:getNextPage(page) end
        return page > 0 and page or nil
    end
    n = tonumber(text)
    if not n then return nil, _("Invalid value. Please enter a valid value.") end
    if n > last then return nil, T(_("This value should be %1 or less."), last) end
    if n < 1 then return nil, T(_("This value should be %1 or more."), 1) end
    return n
end

function Nav.goTo(goto_module)
    local ui = goto_module.ui
    local doc = ui.document
    local typed, percent = "", false
    local here = ui:getCurrentPage()
    local labels = ui.pagemap and ui.pagemap:wantsPageLabels()
    local letters = false
    if labels then
        for _i, entry in ipairs(doc:getPageMap()) do
            if ui.pagemap:cleanPageLabel(entry.label):find("%D") then letters = true break end
        end
    end
    local flows = not labels and doc:hasHiddenFlows()
    local view

    local function target()
        if typed == "" then return nil end
        if percent then
            local n = tonumber(typed)
            if n > 100 then return nil, T(_("This value should be %1 or less."), 100) end
            -- Match ReaderPaging:onGotoPercent for Skim, including the order of operations.
            if ui.paging then return max(1, floor(ui.paging.number_of_pages * n * 0.01)) end
            return max(1, min(doc:getPageCount(), floor(n / 100 * doc:getPageCount() + 0.5)))
        end
        return Nav.typedPage(ui, typed)
    end
    local function go()
        local page = target()
        if not page then return end
        view:close("jump")
        ui.link:addCurrentLocationToStack()
        if percent then ui:handleEvent(Event:new("GotoPercent", tonumber(typed)))
        else ui:handleEvent(Event:new("GotoPage", page)) end
    end
    local function key(k)
        if k == "clear" then typed = ""
        elseif k == "delete" then typed = typed:gsub("[^\128-\191][\128-\191]*$", "")
        elseif #typed < 9 then
            typed = typed .. k
            if not labels then typed = typed:gsub("^0+(%d)", "%1") end
        end
        view:refresh()
    end
    local function writeLabel()
        local window
        local function done()
            typed = util.trim(window:text("label"))
            window:close("next")
            view:refresh()
        end
        window = Nav.window{ title = _("Go to page"), keyboard = "label",
            body = function(v, x, y, w)
                v:field("label", { text = typed, hint = _("Page number"), enter = done }, x, y + 30, w, 96)
                return 136
            end,
            footer = { { Nav.cancel(function() return window end), { label = _("Set"), primary = true, id = "set", run = done } } } }
    end

    local function output(v, x, y, w, message)
        local top = y
        local size = min(84, floor(84 * (w * 0.6) / max(1, v:measure(typed .. (percent and " %" or ""), 84, "serif"))))
        local shown = typed ~= "" and typed or percent and "0" or Nav.pageLabel(ui, here)
        local box = v:box(shown .. (percent and " %" or ""), size, floor(w * 0.6), { serif = true, fg = typed ~= "" and "ink" or "rule", lines = 1 })
        local range = percent and "0–100 %" or (labels and ui.pagemap:getFirstPageLabel(true) or "1") .. "–" .. lastLabel(ui)
        local side = v:box(range, 38, floor(w * 0.36), { align = "right", fg = "muted", lines = 1 })
        v:place(box, x + 12, y + 112 - box:getSize().h)
        v:place(side, x + w - 12 - floor(w * 0.36), y + 106 - side:getSize().h)
        y = y + 122
        v:rect(x, y, w, 6, message and "ink" or "accent")
        y = y + 26
        if message then
            local text = v:box(message, 34, w - 48, { bg = "warning", lines = 2 })
            local h = text:getSize().h + 28
            v:rect(x, y, w, h, "warning")
            v:rect(x, y, 8, h, "ink")
            v:place(text, x + 26, y + 14)
            y = y + h + 20
        end
        y = y + v:segments({ { false, _("Page") }, { true, "%" } }, percent, x, y, w, function(value)
            if percent ~= value then percent, typed = value, "" end
            v:refresh()
        end)
        return y - top
    end
    local function pad(v, x, y, w)
        local keys = { "1", "2", "3", "4", "5", "6", "7", "8", "9", "clear", "0", "delete" }
        if flows and not percent then keys[13], keys[14] = "[", "]"
        elseif letters and not percent then keys[13] = "letters" end
        local kw = floor((w - 28) / 3)
        for i, k in ipairs(keys) do
            local each = i > 12 and floor((w - (#keys - 13) * 14) / (#keys - 12)) or kw
            local left = x + (i > 12 and (i - 13) * (each + 14) or (i - 1) % 3 * (kw + 14))
            local top = y + floor((i - 1) / 3) * 122
            v:rect(left, top, each, 108, "rule", 18, 3)
            if k == "delete" then v:icon("backspace", 54, left + (each - 54) / 2, top + 27, "ink")
            else
                local label = k == "clear" and _("Clear") or k == "letters" and _("Page with letters") or k
                local box = v:box(label, #label > 1 and 40 or 50, each - 20, { align = "center", lines = 1 })
                v:place(box, left + 10, top + (108 - box:getSize().h) / 2)
            end
            v:target("key:" .. k, left, top, each, 108, k == "letters" and writeLabel or function() key(k) end)
        end
        return math.ceil(#keys / 3) * 122 - 14
    end
    local function pins(v, x, y, w)
        local pinned = ui.doc_settings:has("pinned_page")
        local at = pinned and goto_module:getPinnedPageNumber()
        local pin = { label = _("Pin current page"), icon = "pin", id = "pin", enabled = at ~= here, run = function()
            goto_module:onPinPage()
            v:refresh()
        end }
        local go_there = { label = _("Go to pinned page"), id = "pinned", enabled = pinned, run = v:after(function() goto_module:onGoToPinnedPage() end) }
        local h
        if Nav.landscape() then
            h = v:buttons({ pin }, x, y, w) + 18
            h = h + v:buttons({ go_there }, x, y + h, w)
        else h = v:buttons({ pin, go_there }, x, y, w) end
        if not pinned then return h end
        local label = _("Remove pinned page") .. (at and " · " .. Nav.pageLabel(ui, at) or "")
        return h + 18 + v:buttons({ { label = label, icon = "trash", id = "unpin", run = function()
            W.question{ title = _("Remove pinned page?"), consequence = at and Nav.where(ui, at) or "", parent = v,
                primary = W.primary(_("Remove"), function()
                    goto_module:onPinPage(nil, true)
                    v:refresh()
                end) }
        end } }, x, y + h + 18, w)
    end

    view = Nav.window{ title = _("Go to page"), subtitle = Nav.where(ui, here), close = false,
        width = function() return Nav.landscape() and 1360 or 1072 end,
        body = function(v, x, y, w)
            local _page, message = target()
            if Nav.landscape() then
                local each = floor((w - 44) / 2)
                local left = output(v, x, y + 14, each, message)
                left = left + 22 + pins(v, x, y + 36 + left, each)
                return max(left, pad(v, x + each + 44, y + 28, each) + 14) + 14
            end
            local h = 14 + output(v, x, y + 14, w, message) + 26
            h = h + pad(v, x, y + h, w) + 22
            return h + pins(v, x, y + h, w)
        end,
        footer = function(v)
            local page = target()
            return { {
                { label = _("Skim"), icon = "columns", id = "skim", run = function()
                    v:close("next")
                    Nav.skim(goto_module, page)
                end },
                Nav.cancel(function() return v end),
                { label = percent and _("Go to %") or _("Go to page"), primary = true, enabled = page ~= nil, id = "go", run = go },
            } }
        end }
    -- Stock closes this field by name when a jump comes from elsewhere.
    goto_module.goto_dialog = view
    return view
end

-- ── Skim ────────────────────────────────────────────────────────────────
function Nav.skim(goto_module, start)
    local ui = goto_module.ui
    local doc = ui.document
    if ui.paging then ui.paging:enterSkimMode() end
    local count = doc:getPageCount()
    local page = ui:getCurrentPage()
    local origin
    local view
    local mirrored = ui.view:shouldInvertBiDiLayoutMirroring()

    local function remember()
        if not origin then
            ui.link:addCurrentLocationToStack()
            local stack = ui.link.location_stack
            origin = stack and stack[#stack] or true
        end
    end
    local function go(to)
        remember()
        page = max(1, min(count, to))
        ui:handleEvent(Event:new("GotoPage", page))
        view:refresh()
    end
    local function event(name)
        remember()
        ui:handleEvent(Event:new(name, false))
        page = ui:getCurrentPage()
        view:refresh()
    end
    local function goBack()
        if origin and Nav.returnToLocation(ui.link, origin) then view.wentBack() end
    end
    local function chapter(way)
        local to
        if way < 0 then to = ui.toc:getPreviousChapter(page) else to = ui.toc:getNextChapter(page) end
        if to and to >= 1 and to <= count then go(to) end
    end
    local function marked() return ui.view.dogear_visible and true or false end
    local function toggle()
        ui:handleEvent(Event:new("ToggleBookmark"))
        view:refresh()
    end
    local function toGoTo()
        view:close("next")
        goto_module:onShowGotoDialog()
    end
    local function hasMark(way)
        for _i, item in ipairs(ui.annotation and ui.annotation.annotations or {}) do
            local at = ui.bookmark:getBookmarkPageNumber(item)
            if at and (way < 0 and at < page or way > 0 and at > page) then return true end
        end
        return false
    end
    local function bar(v, x, y, w)
        local ticks = {}
        local span = max(1, count - 1)
        local function place(p)
            local at = max(0, min(1, (p - 1) / span))
            return mirrored and 1 - at or at
        end
        for _i, tick in ipairs(ui.toc:getTocTicksFlattened()) do if tick > 1 then ticks[#ticks + 1] = place(tick) end end
        v:slider("bar", x + 28, y, w - 56, place(page), ticks, function(at)
            go(floor((mirrored and 1 - at or at) * span + 1.5))
        end)
    end
    local function shown()
        local s = view and view.sliding
        if not s then return page end
        return max(1, min(count, floor((mirrored and 1 - s.at or s.at) * max(1, count - 1) + 1.5)))
    end
    local function arrows(v, x, y, w, small)
        local size = small and 80 or 96
        local prev, next_ = "←", "→"
        local list = {
            { "chapter-prev", prev, function() chapter(-1) end, ui.toc:getPreviousChapter(page) ~= nil, function() go(1) end },
            { "chapter-next", next_, function() chapter(1) end, ui.toc:getNextChapter(page) ~= nil, function() go(count) end },
            { "bookmark-prev", prev, function() event("GotoPreviousBookmarkFromPage") end, hasMark(-1), function() event("GotoFirstBookmark") end },
            { "bookmark", "mark", toggle, true, function()
                view:close("next")
                ui:handleEvent(Event:new("ShowBookmark"))
            end, marked() },
            { "bookmark-next", next_, function() event("GotoNextBookmarkFromPage") end, hasMark(1), function() event("GotoLastBookmark") end },
        }
        if mirrored then
            list[1], list[2] = list[2], list[1]
            list[3], list[5] = list[5], list[3]
            list[1][2], list[2][2], list[3][2], list[5][2] = prev, next_, prev, next_
        end
        local function put(i, left)
            local item = list[i]
            v:iconButton(item[1], item[2], left, y, item[3], { frame = true, size = size, enabled = item[4], hold = item[5], on = item[6] })
        end
        if small then return put, size end
        local first_w = floor((w - 26) * 0.42)
        for i, name in ipairs({ _("Chapter"), _("Bookmark") }) do
            local left = i == 1 and x or x + first_w + 26
            local half = i == 1 and first_w or w - first_w - 26
            v:rect(left, y - 16, half, 3, "rule")
            local first = i == 1 and 1 or 3
            local buttons = i == 1 and 2 or 3
            local bw = buttons * size + (buttons - 1) * 14
            local box = v:box(name, 34, half - bw - 10, { lines = 1 })
            v:place(box, left, y + (size - box:getSize().h) / 2)
            for b = 0, buttons - 1 do put(first + b, left + half - bw + b * (size + 14)) end
        end
        return size
    end
    local jumps = { { "−10", -10 }, { "−1", -1 }, { "+1", 1 }, { "+10", 10 } }
    if mirrored then jumps = { jumps[4], jumps[3], jumps[2], jumps[1] } end
    local function jumpButtons()
        local list = {}
        for i, j in ipairs(jumps) do list[i] = { label = j[1], id = j[1], run = function() go(page + j[2]) end } end
        return list
    end
    local position = G_reader_settings:readSetting("skim_dialog_position")
    local spec = { place = position or "bottom", onClose = function()
        if ui.paging then ui.paging:exitSkimMode() end
    end }
    if position then
        -- Navigation tools' thin bar at the top or the bottom edge.
        spec.wide = true
        spec.body = function(v, x, y, w)
            local gap = 12
            local size = Nav.landscape() and 88 or 80
            bar(v, x, position == "top" and y + 100 or y, w)
            local row = position == "top" and y + 16 or y + 116
            local put, side = arrows(v, x, row, w, true)
            for i = 1, 5 do put(i, x + (i - 1) * (side + gap)) end
            local left = x + 5 * (side + gap)
            local list = jumpButtons()
            table.insert(list, 1, { label = Nav.pageLabel(ui, shown()), id = "page", run = toGoTo, hold = goBack })
            list[#list + 1] = { label = "", id = "origin", run = goBack, enabled = origin and true or false }
            local each = floor((x + w - left - (#list - 1) * gap) / #list)
            for i, b in ipairs(list) do
                b.size = 32
                local bx = left + (i - 1) * (each + gap)
                if b.id == "origin" then
                    v:iconButton(b.id, "refresh", bx + (each - side) / 2, row, b.run, { frame = true, size = side, enabled = b.enabled })
                else v:button(b, bx, row, each, side) end
            end
            return 116 + size + 14
        end
    else
        spec.title = function() return Nav.chapterAt(ui, shown()) or Nav.bookTitle(ui) end
        spec.subtitle = function()
            local at = shown()
            return T(_("Page %1 of %2"), Nav.pageLabel(ui, at), lastLabel(ui)) .. " · " .. floor(at / count * 100 + 0.5) .. " %"
        end
        spec.tapped, spec.tapped_hold = toGoTo, goBack
        spec.body = function(v, x, y, w)
            bar(v, x, y, w)
            local h = 120 + v:buttons(jumpButtons(), x, y + 124, w) + 4
            return h + 34 + arrows(v, x, y + h + 34, w) + 30
        end
    end
    view = Nav.window(spec)
    goto_module.skimto = view
    -- The "Back to p. 12" bar the first move offers (2-fern-consistency-jump-undo.lua):
    -- it stands clear of the window, and Skim shows the page it went back to.
    function view.undoAbove()
        if position == "top" then return nil end
        local gap = floor(8 * min(Screen:getWidth(), Screen:getHeight()) / 420 + 0.5)
        local _x, usual = package.loaded.kobo_undo.place(Screen:getWidth(), 0)
        return min(usual, view.dimen.y - gap)
    end
    function view.wentBack()
        page, origin = ui:getCurrentPage(), nil
        view:refresh()
    end
    if start and start ~= page then go(start) end
    return view
end

-- ── Publisher page numbers ──────────────────────────────────────────────
function Nav.pageNumbers(pagemap)
    local ui = pagemap.ui
    local here, current = ui.document:getCurrentPage(), 0
    local entries = ui.document:getPageMap()
    for i, v in ipairs(entries) do if v.page <= here then current = i end end
    local own = pagemap.chars_per_synthetic_page
    local known = {}
    local view
    view = Nav.page{ title = own and _("Stable page numbers") or _("Publisher page numbers"),
        pager = "left", subtitle = own and _("Counted by characters, and on this screen") or _("In the printed book, and on this screen"),
        list = function(v, x, w)
            local rows = {}
            for i, entry in ipairs(entries) do
                local kept = known[i] or { title = T(_("Page %1"), pagemap:cleanPageLabel(entry.label)) }
                known[i] = kept
                rows[i] = v:row({ id = i, text = kept.title, kept = kept, num = entry.page,
                    current = i == current, tick = i == current, run = v:after(function()
                        ui.link:addCurrentLocationToStack()
                        ui.rolling:onGotoXPointer(entry.xpointer)
                    end) }, x, w)
            end
            return rows, { "pages", _("No page numbers") }
        end }
    return view
end

-- ── Book map ────────────────────────────────────────────────────────────
local function gestureWindow(back, list)
    local view
    view = Nav.window{ title = _("Available gestures"), left = { id = "back", icon = "back", run = function() view:onBack() end }, back = back,
        list = function(v, x, w)
            local rows = {}
            for i, item in ipairs(list) do rows[i] = v:row({ text = item[1], sub = item[2], rule = i < #list }, x, w) end
            return rows
        end }
    return view
end
local function helpWindow(title, back, text)
    local view
    view = Nav.window{ title = title, left = { id = "back", icon = "back", run = function() view:onBack() end }, back = back, pad = true,
        list = function(v, x, w) return v:paragraphs(text, x, w) end }
    return view
end
Nav.gestureWindow, Nav.helpWindow = gestureWindow, helpWindow

function Nav.leaveThumbnails(ui)
    ui.thumbnail:tidyCache()
    UI:scheduleIn(0.5, function() collectgarbage(); collectgarbage() end)
    ui.view.footer:setTocMarkers(true)
    UI:broadcastEvent(Event:new("UpdateFooter"))
    ui.bookmark:onPageUpdate(ui:getCurrentPage())
    UI:setDirty(ui.dialog, "full")
end

-- Book map and Page browser can open each other repeatedly. Only a
-- committed jump leaves the whole chain, with cleanup at its root.
local function leaveForPage(view, ui, page)
    while view and not view.closed do
        local parent = view.spec.navigation_parent
        view:close("jump")
        view = parent
    end
    Nav.jump(ui, page)
end

function Nav.bookMap(thumbnail, overview, focus, parent)
    local ui = thumbnail.ui
    local doc, settings = ui.document, ui.doc_settings
    local count = doc:getPageCount()
    local here = ui.toc.pageno or ui:getCurrentPage()
    local custom = ui.handmade:isHandmadeTocEnabled()
    local depth_key = (overview and "book_map_overview_toc_depth" or "book_map_toc_depth") .. (custom and "_handmade_toc" or "")
    local tap_key = overview and "book_map_overview_tap_to_page_browser" or "book_map_tap_to_page_browser"
    local levels = max(1, ui.toc:getMaxDepth())
    local view

    local function flat() return overview or settings:readSetting("book_map_flat") and true or false end
    local function depth() return max(1, min(levels, settings:readSetting(depth_key) or levels)) end
    local function markers() return G_reader_settings:readSetting("book_map_ten_pages_markers", 0) end
    local function initial() return not settings:readSetting("book_map_flat") and depth() == levels end

    -- Chapters down to the chosen level, each to the page before the next one.
    local function chapters()
        ui.toc:fillToc()
        local list, group = {}, nil
        for i, v in ipairs(ui.toc.toc) do
            if v.depth <= depth() then
                local parent = v.depth < depth() and ui.toc.toc[i+1] and ui.toc.toc[i+1].depth > v.depth
                local name = ui.toc:cleanUpTocTitle(v.title, true)
                if list[#list] and not list[#list].last then list[#list].last = max(list[#list].page, v.page - 1) end
                if parent then
                    group = name
                    -- Pages between a part and its first chapter belong to it.
                    if ui.toc.toc[i+1].page > v.page then list[#list + 1] = { name = name, page = v.page, group = group } end
                else
                    if v.depth == 1 then group = nil end
                    list[#list + 1] = { name = name, page = v.page, group = group }
                end
            end
        end
        if #list == 0 then list[1] = { name = Nav.bookTitle(ui), page = 1 } end
        if list[1].page > 1 then table.insert(list, 1, { name = _("Beginning"), page = 1, last = list[1].page - 1 }) end
        list[#list].last = count
        for _i, c in ipairs(list) do
            c.last = c.last or c.page
            c.length = c.last - c.page + 1
            c.now = here >= c.page and here <= c.last
        end
        return list
    end
    local function browse(page) return Nav.pageBrowser(thumbnail, page, view) end
    local function pick(page)
        if G_reader_settings:nilOrTrue(tap_key) then return browse(page) end
        leaveForPage(view, ui, page)
    end
    local function changed()
        view.anchor, view.placed = nil, false
        view:refresh()
    end

    local menu
    local function about()
        helpWindow(overview and _("About book map (overview)") or _("About book map"), menu,
            _("Each line is a chapter. A longer bar is a longer chapter.") .. "\n" ..
            _("The filled part is what you have read. Tap a line to go there.") .. "\n" ..
            _("The flat view puts ten pages in each row, one after another."))
    end
    local function gestures()
        gestureWindow(menu, { { _("Tap a chapter"), _("Opens it") }, { _("Hold a chapter"), _("Shows its first page") },
            { _("Swipe left or right"), _("Turns the page of the map") }, { _("Swipe down"), _("Closes the map") } })
    end
    local function switchInitial()
        if initial() then
            settings:saveSetting("book_map_flat", settings:readSetting("book_map_previous_flat"))
            settings:saveSetting(depth_key, settings:readSetting("book_map_previous_toc_depth"))
        else
            settings:saveSetting("book_map_previous_flat", settings:readSetting("book_map_flat"))
            settings:saveSetting("book_map_previous_toc_depth", settings:readSetting(depth_key))
            settings:delSetting("book_map_flat")
            settings:delSetting(depth_key)
        end
        changed()
    end
    menu = function()
        local window
        window = Nav.window{ title = _("Book map"), list = function(v, x, w)
            local had = settings:has("book_map_previous_flat") or settings:has("book_map_previous_toc_depth")
            local rows = {
                v:row({ id = "tap", text = _("Open pages in Page browser"), check = G_reader_settings:nilOrTrue(tap_key), rule = false, min = 88, run = function()
                    G_reader_settings:flipNilOrTrue(tap_key)
                    v:refresh()
                end }, x, w),
                v:row({ id = "theme", text = _("Alternative theme"), check = G_reader_settings:isTrue("book_map_alt_theme"), rule = false, min = 88, run = function()
                    G_reader_settings:flipTrue("book_map_alt_theme")
                    v:refresh()
                    view:refresh()
                end }, x, w),
            }
            if not overview then
                rows[#rows + 1] = v:row({ id = "initial", text = _("Switch current/initial view"), value = initial() and _("Initial") or _("Current"),
                    enabled = had or not initial(), run = function() switchInitial(); v:refresh() end }, x, w)
                rows[#rows + 1] = v:row({ id = "flat", text = _("Switch grid/flat views"), value = flat() and _("Flat") or _("Grid"), run = function()
                    settings:saveSetting("book_map_flat", not flat())
                    changed()
                    v:refresh()
                end }, x, w)
            end
            rows[#rows + 1] = v:stepRow({ id = "levels", label = _("Chapter levels"), min = 1, max = levels, get = depth, set = function(n)
                settings:saveSetting(depth_key, n)
                changed()
            end }, x, w)
            rows[#rows + 1] = v:stepRow({ id = "markers", label = _("10-page markers"), min = 0, max = 3, get = markers, set = function(n)
                G_reader_settings:saveSetting("book_map_ten_pages_markers", n)
                changed()
            end }, x, w)
            rows[#rows + 1] = v:row({ text = _("Available gestures"), icon = "tap", chevron = true, run = v:after(gestures) }, x, w)
            rows[#rows + 1] = v:row({ text = _("About book map"), icon = "info", chevron = true, run = v:after(about), rule = false }, x, w)
            return rows
        end }
        return window
    end

    local function lineRow(v, c, longest, x, w)
        local num = Nav.pageLabel(ui, c.page)
        local nw = v:measure(num, 33) + 6
        local tw = w - 16 - nw - 24
        local lines = v:lines(c.name, 38, tw, 3)
        local height = 9 + lines * lineHeight(38) + 6 + 20 + 12
        return { id = c.id, height = height, current = c.now, draw = function(y)
            local bg = c.now and "warning" or "paper"
            if c.now then v:rect(x - 8, y, w + 16, height, "warning") end
            v:place(v:box(c.name, 38, tw, { lines = lines, bg = bg }), x + 8, y + 9)
            local box = v:box(num, 33, nw, { align = "right", fg = "muted", bg = bg })
            v:place(box, x + w - 8 - nw, y + 9)
            local by = y + height - 32
            local bw = max(24, floor((w - 16) * c.length / longest))
            v:rect(x + 8, by, bw, 20, G_reader_settings:isTrue("book_map_alt_theme") and "warning" or "paper", 6)
            local read = here > c.last and c.length or max(0, here - c.page + 1)
            if read > 0 then v:rect(x + 8, by, max(12, floor(bw * read / c.length)), 20, "accent", 6) end
            v:rect(x + 8, by, bw, 20, "edge", 6, 3)
            local step = markers()
            if step > 0 then
                for p = math.ceil((c.page + 1) / 10) * 10, c.last, 10 do
                    v:rect(x + 8 + floor(bw * (p - c.page) / c.length), by, 2 + step, 20, "edge")
                end
            end
            v:target("line:" .. c.id, x, y, w, height, function() pick(c.page) end, nil, function() browse(c.page) end)
        end }
    end
    -- Ten pages in a row, one row after another. A chapter's name stands in
    -- its longest piece; the others point to it.
    local function flatRows(v, list, x, w)
        local rows, pieces, named = {}, {}, {}
        for i, c in ipairs(list) do
            local best = 0
            local a = c.page
            while a <= c.last do
                local r = floor((a - 1) / 10)
                local b = min(c.last, r * 10 + 10)
                pieces[r] = pieces[r] or {}
                table.insert(pieces[r], { chapter = i, a = a, b = b })
                if b - a + 1 > best then best, named[i] = b - a + 1, a end
                a = b + 1
            end
        end
        local side = markers() > 0 and 110 or 0
        for r = 0, floor((count - 1) / 10) do
            rows[#rows + 1] = { id = "ten:" .. r, height = 130, current = floor(((focus or here) - 1) / 10) == r, draw = function(y)
                y = y + 26
                if side > 0 then
                    local box = v:box(Nav.pageLabel(ui, r * 10 + 1), 28, side - 16, { fg = "muted", lines = 1 })
                    v:place(box, x, y + (104 - box:getSize().h) / 2)
                end
                local left, width = x + side, w - side
                v:rect(left, y, width, 104, "edge", 12, 3)
                for _i, piece in ipairs(pieces[r] or {}) do
                    local c = list[piece.chapter]
                    local px = left + floor((piece.a - r * 10 - 1) / 10 * width)
                    local pw = left + floor((piece.b - r * 10) / 10 * width) - px
                    local bg = c.now and "fill" or G_reader_settings:isTrue("book_map_alt_theme") and "warning" or "paper"
                    if bg ~= "paper" then v:rect(px + 3, y + 3, pw - 6, 98, bg) end
                    if piece.a > r * 10 + 1 then v:rect(px, y, 3, 104, "edge") end
                    local fg = c.now and "white" or "ink"
                    if named[piece.chapter] == piece.a then
                        if pw > 70 then
                            local box = v:box(c.name, 28, pw - 20, { align = "center", bold = c.now, fg = fg, bg = bg, lines = 2 })
                            v:place(box, px + 10, y + (104 - box:getSize().h) / 2)
                        end
                    elseif pw > 40 then
                        v:icon(named[piece.chapter] > piece.a and "arrow" or "back", 36, px + (pw - 36) / 2, y + 34, c.now and "white" or "muted")
                    end
                    v:target("piece:" .. piece.a, px, y, pw, 104, function() pick(piece.a) end, nil, function() browse(piece.a) end)
                end
            end }
        end
        return rows
    end

    local spec = {
        navigation_parent = parent,
        title = overview and _("Book map (overview)") or _("Book map"),
        subtitle = function() return Nav.bookTitle(ui) .. " · " .. T(_("Page %1 of %2"), Nav.pageLabel(ui, here), lastLabel(ui)) end,
        left = { id = "menu", icon = "menu", run = function() menu() end, hold = not overview and switchInitial or nil },
        -- The flat view keeps one column on a wide screen.
        columns = function() return not flat() end,
        list = function(v, x, w)
            local list = chapters()
            if flat() then return flatRows(v, list, x, w) end
            local rows, longest, heads, seen = {}, 1, {}, {}
            for i, c in ipairs(list) do
                longest = max(longest, c.length)
                -- A page and a numbered title can form the same key as another pair.
                local key = c.page .. c.name
                c.id = seen[key] and "row:" .. i or key
                seen[key] = true
            end
            for i, c in ipairs(list) do
                rows[i] = lineRow(v, c, longest, x, w)
                -- Only placement follows Page browser. The fill still tracks the reading page.
                if focus then rows[i].current = c.page <= focus and focus <= c.last end
                if c.group then
                    heads[c.group] = heads[c.group] or v:section(c.group, x, w, { top = 14 })
                    rows[i].group = heads[c.group]
                end
            end
            return rows
        end,
        onClose = function() if not parent and not (view and view.quiet) then Nav.leaveThumbnails(ui) end end,
    }
    view = Nav.page(spec)
    focus = nil
    return view
end

-- ── Page browser ────────────────────────────────────────────────────────
local batch = 0
function Nav.pageBrowser(thumbnail, start, parent)
    local ui = thumbnail.ui
    local doc, settings = ui.document, ui.doc_settings
    local count, here = doc:getPageCount(), ui:getCurrentPage()
    local chosen = max(1, min(count, start or here))
    local waiting, failed = {}, {}
    local view

    local function number(key, default)
        return settings:readSetting(key) or G_reader_settings:readSetting(key) or default
    end
    local function columns() return max(1, min(6, number("page_browser_nb_cols", 3))) end
    local function rows() return max(1, min(6, number("page_browser_nb_rows", Nav.landscape() and 2 or 3))) end
    local function keep(key, value)
        settings:saveSetting(key, value)
        G_reader_settings:saveSetting(key, value)
    end
    -- Page numbers: 0 none, 1 the first page of each row, 2 every page. The book's own value first.
    local NUMBERS = "page_browser_thumbnails_pagenums"
    local function numbers() return max(0, min(2, number(NUMBERS, 2))) end
    -- Chapter levels on the bar, from 0. Contents the reader made keep their own.
    local LEVELS = "page_browser_toc_depth" .. (ui.handmade:isHandmadeTocEnabled() and "_handmade_toc" or "")
    local function deepest() return max(1, ui.toc:getMaxDepth()) end
    local function levels() return max(0, min(deepest(), settings:readSetting(LEVELS) or deepest())) end
    -- A box switched off saves 0. What stood there before comes back with it, in a later visit too.
    local function before(key) return settings:readSetting("fern_" .. key .. "_before") end
    local function switch(key, value, save)
        if value ~= 0 then
            settings:saveSetting("fern_" .. key .. "_before", value)
            save(0)
        else
            save(before(key))
            settings:delSetting("fern_" .. key .. "_before")
        end
    end
    -- The first page of every chapter down to that level.
    local function ticks()
        local pages, seen, deep = {}, {}, levels()
        for _i, v in ipairs(ui.toc.toc or {}) do
            if v.depth <= deep and v.page > 1 and not seen[v.page] then
                seen[v.page] = true
                pages[#pages + 1] = v.page
            end
        end
        return pages
    end
    local function first()
        local n = columns() * rows()
        return floor((chosen - 1) / n) * n + 1
    end
    batch = batch + 1
    local mine = "fern_pages_" .. batch
    -- Other pages come up: what the last ones still waited for is off.
    local function forget()
        thumbnail:cancelPageThumbnailRequests(mine)
        waiting, failed = {}, {}
    end
    local function leave(jump)
        leaveForPage(view, ui, jump)
    end
    local function show(page)
        chosen = max(1, min(count, page))
        view:refresh()
    end
    local function edited() view:refresh() end
    local function hold(page)
        local hand = ui.handmade
        local chapters = hand:isHandmadeTocEnabled() and hand:isHandmadeTocEditEnabled()
        local flows = hand:isHandmadeHiddenFlowsEnabled() and hand:isHandmadeHiddenFlowsEditEnabled()
        local function toggle()
            ui.bookmark:toggleBookmark(page)
            edited()
        end
        if not chapters and not flows then return toggle() end
        local window
        window = Nav.window{ title = T(_("Page %1"), Nav.pageLabel(ui, page)), subtitle = Nav.chapterAt(ui, page), list = function(v, x, w)
            local list = { v:row({ id = "bookmark", text = _("Toggle page bookmark"), icon = "mark", run = v:after(toggle) }, x, w) }
            if chapters then
                local has = hand:hasPageTocItem(page)
                list[#list + 1] = v:row({ id = "chapter", text = has and _("Edit or remove TOC chapter") or _("Start TOC chapter here"), icon = "list",
                    run = v:after(function() hand:addOrEditPageTocItem(page, edited) end),
                    hold = v:after(function() hand:addOrEditPageTocItem(page, edited, nil, true) end) }, x, w)
            end
            if flows then
                list[#list + 1] = v:row({ id = "flow", icon = "skip", text = hand:isInHiddenFlow(page) and _("Restart regular flow here") or _("Start hidden flow here"),
                    run = v:after(function()
                        hand:toggleHiddenFlow(page)
                        edited()
                    end) }, x, w)
            end
            return list
        end }
    end

    -- The cache holds about five screens of thumbnails and frees the oldest, so
    -- none is kept here: each is asked for again whenever it is painted. One
    -- that can't be drawn is asked for once, and its box stays empty until its
    -- page comes up again.
    local function ask(page, tw, th)
        if waiting[page] or failed[page] then return nil end
        local tile
        waiting[page] = thumbnail:getPageThumbnail(page, tw, th, mine, function(done, _id, async)
            if not async then tile = done return end
            waiting[page] = nil
            if view.closed then return end
            if not done then failed[page] = true return end
            local d = view.shown[page]
            if d then UI:setDirty(view, "ui", require("ui/geometry"):new(d)) end
        end) or nil
        return tile
    end
    local ImageWidget = require("ui/widget/imagewidget")
    local Thumb = require("ui/widget/widget"):extend{}
    function Thumb:paintTo(bb, x, y)
        local tile = ask(self.page, self.width - 12, self.height - 12)
        if not tile then return end
        local picture = tile.bb
        ImageWidget:new{ image = picture, image_disposable = false, original_in_nightmode = false }:paintTo(bb,
            x + floor((self.width - picture:getWidth()) / 2), y + floor((self.height - picture:getHeight()) / 2))
    end
    local function preload(from, n, tw, th)
        if not G_reader_settings:isTrue("page_browser_preload_thumbnails") then return end
        for _i, a in ipairs({ from + n, from - n }) do
            for p = a, a + n - 1 do
                if p >= 1 and p <= count then thumbnail:getPageThumbnail(p, tw, th, mine, function() end) end
            end
        end
    end

    local menu
    menu = function()
        Nav.window{ title = _("Page browser"), list = function(v, x, w)
            local function check(id, text, value, run, active)
                return v:row({ id = id, text = text, check = value, rule = false, min = 88, enabled = active, run = function()
                    run()
                    v:refresh()
                    view:refresh()
                end }, x, w)
            end
            local list = {
                v:stepRow({ id = "columns", label = _("Columns"), min = 1, max = 6, get = columns,
                    set = function(n) keep("page_browser_nb_cols", n); view:refresh() end }, x, w),
                v:stepRow({ id = "rows", label = _("Rows"), min = 1, max = 6, get = rows,
                    set = function(n) keep("page_browser_nb_rows", n); view:refresh() end }, x, w),
                check("numbers", _("Page numbers"), numbers() > 0, function()
                    switch(NUMBERS, numbers(), function(value) keep(NUMBERS, value or 2) end)
                end),
                check("first", _("Only the first page of each row"), numbers() == 1 or numbers() == 0 and before(NUMBERS) == 1,
                    function() keep(NUMBERS, numbers() == 1 and 2 or 1) end, numbers() > 0),
                check("ticks", _("Chapters on the bar"), levels() > 0, function()
                    -- No value of its own means every level, also when it comes back.
                    switch(LEVELS, levels() == 0 and 0 or settings:readSetting(LEVELS), function(value)
                        if value then settings:saveSetting(LEVELS, value) else settings:delSetting(LEVELS) end
                    end)
                end),
                check("ahead", _("Draw the next pages ahead"), G_reader_settings:isTrue("page_browser_preload_thumbnails"),
                    function() G_reader_settings:flipTrue("page_browser_preload_thumbnails") end),
                v:row({ text = _("Available gestures"), icon = "tap", chevron = true, run = v:after(function()
                    gestureWindow(menu, { { _("Tap a page"), _("Selects it; tap again to open it") }, { _("Hold a page"), _("Adds or removes its bookmark") },
                        { _("Swipe left or right"), _("Shows more pages") }, { _("Swipe down"), _("Closes Page browser") } })
                end) }, x, w),
                v:row({ text = _("About page browser"), icon = "info", chevron = true, rule = false, run = v:after(function()
                    helpWindow(_("About page browser"), menu, _("Small pictures of the pages, in order. The bar below is the whole book.") .. "\n" ..
                        _("Fewer pages at a time are drawn faster."))
                end) }, x, w),
            }
            if deepest() > 1 then
                table.insert(list, 6, v:stepRow({ id = "levels", label = _("Chapter levels"), min = 1, max = deepest(), enabled = levels() > 0,
                    get = function() return levels() > 0 and levels() or min(deepest(), before(LEVELS) or deepest()) end,
                    set = function(n) settings:saveSetting(LEVELS, n); view:refresh() end }, x, w))
            end
            return list
        end }
    end

    local grid
    local function build(v, x, y, w, h)
        view = view or v
        local c, r = columns(), rows()
        local ratio = Screen:getWidth() / Screen:getHeight()
        local label = numbers() > 0 and 46 or 0
        local tw = floor(min((w - 30 * (c - 1)) / c, ((h - 28 - 24 - 26 * (r - 1)) / r - label) * ratio))
        local th = floor(tw / ratio)
        local from = first()
        local now_shown = table.concat({ from, c, r, tw, th, tostring(G_reader_settings:isTrue("page_browser_preload_thumbnails")) }, " ")
        local turned = now_shown ~= grid
        if turned then
            grid = now_shown
            forget()
        end
        v.shown = {}
        local left = x + floor((w - c * tw - (c - 1) * 30) / 2)
        for i = 0, c * r - 1 do
            local page = from + i
            if page <= count then
                local px, py = left + i % c * (tw + 30), y + 28 + floor(i / c) * (th + label + 26)
                ask(page, tw - 12, th - 12)
                v:place(Thumb:new{ page = page, width = tw, height = th }, px, py)
                local now = page == chosen
                -- Hidden pages keep a sign of their own.
                if doc:hasHiddenFlows() and doc:getPageFlow(page) ~= 0 then v:rect(px + 6, py + th - 18, tw - 12, 12, "disabled") end
                v:rect(px, py, tw, th, now and "accent" or "rule", 10, now and 9 or 3)
                if numbers() == 2 or numbers() == 1 and i % c == 0 then
                    local box = v:box(Nav.pageLabel(ui, page), 31, tw, { align = "center", bold = now, fg = now and "ink" or "muted", lines = 1 })
                    v:place(box, px, py + th + 6)
                end
                v.shown[page] = { x = px, y = py, w = tw, h = th }
                v:target("page:" .. page, px, py, tw, th + label, function()
                    if page == chosen then return leave(page) end
                    show(page)
                end, nil, function() hold(page) end)
            end
        end
        if turned then preload(from, c * r, tw - 12, th - 12) end
    end
    local function move(step)
        local n = columns() * rows()
        local to = first() + step * n
        if to >= 1 and to <= count then show(to) end
        return true
    end
    view = Nav.page{ title = _("Page browser"), subtitle = function() return Nav.chapterAt(ui, chosen) or Nav.bookTitle(ui) end,
        left = { id = "menu", icon = "menu", run = function() menu() end },
        body = build,
        under = function(v, _x, bottom, w)
            local y = bottom - 123
            v:rect(0, y, w, 3, "line")
            local marks, span = {}, max(1, count - 1)
            for _i, tick in ipairs(ticks()) do marks[#marks + 1] = (tick - 1) / span end
            v:slider("bar", 72, y + 3, w - 144, (chosen - 1) / span, marks, function(at) show(floor(at * span + 1.5)) end)
            v.controls[#v.controls].hold = function() Nav.bookMap(thumbnail, false, chosen, v) end
            return 123
        end,
        navigation_parent = parent,
        onClose = function(reason)
            thumbnail:cancelPageThumbnailRequests(mine)
            if not parent then Nav.leaveThumbnails(ui)
            elseif reason ~= "jump" and not parent.closed then parent:refresh() end
        end }
    view.onPageForward = function() return move(1) end
    view.onPageBack = function() return move(-1) end
    return view
end

-- ── Bars inside stock's screens ─────────────────────────────────────────
-- Image viewer and Manual crop keep stock's code, layout, gestures and
-- actions. The bars stock builds for them are these: the page's own title,
-- buttons and slider, in a strip that stock places.
local Bar = View:extend{}

-- { width, bare, draw(bar) -> height, at }. `bare` leaves the paper to the frame.
function Bar:init()
    self.inputs, self.page, self.field_ids = {}, 1, {}
    self:layout()
end
function Bar.build(self)
    local h = self:draw()
    if not self.bare then
        self:rect(0, 0, self.width, h, "paper")
        table.insert(self.items, 1, table.remove(self.items))
    end
    return self.width, h
end
function Bar:layout()
    if self.closed then return end
    self.kb = 0
    Canvas.layout(self)
end
function Bar:paintTo(bb, x, y) return Canvas.paintTo(self, bb, x, y) end
function Bar:getSize() return self.dimen end
function Bar:onCloseWidget() self:free() end
-- Only its own controls, and long texts that scroll. The keys, the swipes and the rest are stock's.
function Bar:handleEvent(event)
    if event.handler == "onCloseWidget" then self:free() return false end
    if event.handler ~= "onGesture" or self.closed then return false end
    for _i, text in ipairs(self.textViews or {}) do if text:handleEvent(event) then return true end end
    local ev = event.args[1]
    local x, y = ev.pos.x - self.dimen.x, ev.pos.y - self.dimen.y
    if ev.ges ~= "tap" or x < 0 or y < 0 or x >= self.dimen.w or y >= self.dimen.h then return false end
    for _i, c in ipairs(self.controls) do
        if x >= c.x and y >= c.y and x < c.x + c.w and y < c.y + c.h then return self:activate(c.id) end
    end
    return true
end

-- For stock's ButtonTable: one row of buttons. `primary` is the label of the main one.
function Nav.buttonBar(o, width, primary, bare)
    local list, by = {}, {}
    for _i, line in ipairs(o.buttons) do
        for _j, b in ipairs(line) do
            local id = b.id or b.text
            by[id] = { id = id, label = b.text, primary = b.text == primary, run = b.callback, enabled = b.enabled }
            list[#list + 1] = by[id]
        end
    end
    local bar = Bar:new{ width = width, bare = bare, draw = function(v)
        v:rect(0, 0, width, 3, "line")
        return 19 + v:buttons(list, 30, 19, width - 60, 92) + 16
    end }
    function bar:labelOf(id) return by[id].label end
    function bar:getButtonById(id)
        return by[id] and { width = width, setText = function(_button, text)
            if by[id].label == text then return end
            by[id].label = text
            self:layout()
        end }
    end
    return bar
end

-- For stock's TitleBar: the title, the caption that opens and closes, and the ×.
function Nav.titleBar(o, width, bare)
    local spec = { title = o.title or "", title_lines = 6, close = false,
        left = o.left_icon and { id = "caption", icon = o.subtitle and "chevron-down" or "arrow", run = o.left_icon_tap_callback } or nil,
        tools = { { id = "close", icon = "x", run = o.close_callback } } }
    return Bar:new{ spec = spec, width = width, bare = bare, draw = function(v)
        local lead = spec.left and 20 or 44
        local h = heading(v, lead, 0, width - lead - 24, 112, true)
        if o.subtitle then
            -- A caption longer than a third of the screen scrolls.
            local box = v:limitText(v:box(o.subtitle, 35, width - 100, { fg = "muted" }), floor(Screen:getHeight() / 3))
            box.show_parent = o.show_parent
            v:place(box, 44, h)
            h = h + box:getSize().h + 22
        end
        v:rect(0, h, width, 3, "line")
        return h + 3
    end }
end

-- For stock's ProgressWidget: which picture of several.
function Nav.progressBar(o, width, bare)
    local bar = Bar:new{ width = width, at = o.percentage or 0, bare = bare, draw = function(v)
        if v.at > 0 then v:rect(0, 0, max(16, floor(width * min(1, v.at))), 16, "accent", 8) end
        v:rect(0, 0, width, 16, "edge", 8, 3)
        return 16
    end }
    function bar:setPercentage(at)
        self.at = at
        self:layout()
    end
    return bar
end

-- Run stock's `build` while each class of `bars` makes Fern's bar. A fault in
-- one leaves stock's, and stock's classes are back in every case.
function Nav.withBars(bars, build, ...)
    local kept = {}
    for path, make in pairs(bars) do
        local class = require("ui/widget/" .. path)
        local new = class.new
        kept[class] = rawget(class, "new") or false
        class.new = function(self, o)
            local ok, bar = pcall(make, o)
            if ok and bar then return bar end
            logger.warn("Fern navigation: stock bar kept:", bar)
            return new(self, o)
        end
    end
    local results = { pcall(build, ...) }
    for class, new in pairs(kept) do class.new = new or nil end
    if not results[1] then error(results[2], 0) end
    return unpack(results, 2, table.maxn(results))
end

function Nav.imageViewer(viewer, init, ...)
    -- Stock has set the width before it builds the first bar. In a window the
    -- picture stays clear of the round corners.
    if not viewer.fullscreen then viewer.image_padding = max(viewer.image_padding, 24) end
    return Nav.withBars({
        buttontable = function(o) return Nav.buttonBar(o, viewer.width, nil, true) end,
        titlebar = function(o) return Nav.titleBar(o, viewer.width, true) end,
        progresswidget = function(o) return Nav.progressBar(o, viewer.width - 88, true) end,
    }, init, viewer, ...)
end
-- The frame around them, after each of stock's updates.
function Nav.imageFrame(viewer)
    local colors = W.colors()
    viewer.main_frame.background = Nav.Theme.color(colors.paper, Screen:isColorEnabled())
    viewer.main_frame.color = Nav.Theme.color(colors.edge, false)
    viewer.main_frame.radius = not viewer.fullscreen and 28 or nil
end

function Nav.crop(cropping, build, ...)
    return Nav.withBars({ buttontable = function(o) return Nav.buttonBar(o, Screen:getWidth(), _("Apply crop")) end }, build, cropping, ...)
end

-- ── Small windows ───────────────────────────────────────────────────────
-- Value with −, + and the number pad behind it. Nothing is written before Set.
-- fields: { label, value, min, max, step, hold_step, default, format }
function Nav.number(o)
    local fields = o.fields or { o }
    local draft = {}
    for i, f in ipairs(fields) do draft[i] = f.value end
    local view
    local function changed()
        for i, f in ipairs(fields) do if draft[i] ~= f.value then return true end end
        return o.always and true or false
    end
    local function defaults()
        for _i, f in ipairs(fields) do if f.default == nil then return nil end end
        for i, f in ipairs(fields) do if draft[i] ~= f.default then return true end end
        return false
    end
    local function shown(i, value) return fields[i].format and fields[i].format(value) or tostring(value) end
    view = Nav.window{ title = o.title, width = #fields > 1 and 1072 or 900, close = false, onClose = o.onClose,
        body = function(v, x, y, w, room)
            local h = 0
            if o.text and o.text ~= "" then h = v:paragraph(o.text, x + 8, y + 30, w - 16, room - 260, 38) + 30 end
            local each = floor(w / #fields)
            if #fields > 1 then
                h = h + 30
                for i, f in ipairs(fields) do
                    v:place(v:box(f.label, 38, each, { bold = true, align = "center", lines = 1 }), x + (i - 1) * each, y + h)
                end
                h = h + lineHeight(38) + 6
            end
            h = h + 30
            for i, f in ipairs(fields) do
                v:minusPlus({ id = tostring(i), label = f.label or o.title, get = function() return draft[i] end, set = function(n) draft[i] = n end,
                    min = f.min, max = f.max, step = f.step, hold_step = f.hold_step, default = f.default, format = f.format }, x + (i - 1) * each, y + h, each)
            end
            return h + 110
        end,
        footer = function(v)
            local lines = {}
            if defaults() then
                local text = {}
                for i, f in ipairs(fields) do text[i] = shown(i, f.default) end
                lines[#lines + 1] = { { label = T(_("Reset to %1"), table.concat(text, " · ")), id = "reset", run = function()
                    for i, f in ipairs(fields) do draft[i] = f.default end
                    v:refresh()
                end } }
            end
            for _i, extra in ipairs(o.extra or {}) do
                lines[#lines + 1] = { { label = extra.label, id = extra.id or extra.label, run = function()
                    if not extra.stay then v:close("extra") end
                    extra.run(v)
                end } }
            end
            lines[#lines + 1] = { { label = _("Cancel"), id = "cancel", run = function()
                v:dismiss()
                if o.cancel then o.cancel() end
            end }, { label = o.ok or _("Set"), id = "set", primary = true, enabled = changed(), run = function()
                v:close("set")
                o.set(unpack(draft))
            end } }
            return lines
        end }
    return view
end

-- One line to write, with stock's own actions around it.
function Nav.write(o)
    local view
    local function done()
        local text = view:text("text")
        if o.required and util.trim(text) == "" then return end
        view:close("set")
        o.set(text)
    end
    view = Nav.window{ title = o.title, subtitle = o.subtitle, close = false, keyboard = "text", onClose = o.onClose,
        body = function(v, x, y, w)
            v:field("text", { text = o.text, hint = o.hint, enter = done, cursor_at_end = o.cursor_at_end }, x, y + 30, w, 96)
            return 130
        end,
        footer = function(v)
            local lines = {}
            if o.extra and #o.extra > 0 then
                local line = {}
                for i, extra in ipairs(o.extra) do
                    line[i] = { label = extra.label, id = extra.label, icon = extra.icon, run = function()
                        if not extra.stay then v:close("extra") end
                        extra.run(v)
                    end }
                end
                lines[1] = line
            end
            lines[#lines + 1] = { { label = _("Cancel"), id = "cancel", run = function() v:dismiss() end },
                { label = o.ok, id = "set", primary = true, run = done } }
            return lines
        end }
    return view
end

-- One of a list, chosen at once.
function Nav.choose(o)
    local view
    view = Nav.window{ title = o.title, subtitle = o.subtitle, back = o.back, onClose = o.onClose,
        left = o.back and { id = "back", icon = "back", run = function() view:onBack() end } or nil,
        list = function(v, x, w)
            local rows = {}
            for i, item in ipairs(o.items) do
                local chosen = item[1] == get(o.current)
                rows[i] = v:row({ id = "choose:" .. tostring(item[1]), text = item[2], swatch = item.color, sub = item.sub, num = item.num,
                    current = chosen, tick = chosen, rule = i < #o.items, run = function()
                        if not o.stay then v:close("set") end
                        if o.always or not chosen then o.set(item[1]) end
                        if o.stay then v:refresh() end
                    end }, x, w)
            end
            return rows
        end }
    return view
end

-- Chapters the reader makes: stock's dialog asks for the title inside its own
-- function, so its fields are read from the dialog it builds.
function Nav.chapterTitle(dialog, selected)
    local actions = {}
    for _i, line in ipairs(dialog.buttons or {}) do
        for _j, button in ipairs(line) do actions[button.text] = button end
    end
    local save = actions[_("Save")] or actions[_("Create")]
    if not save then return nil end
    local extra = {}
    if actions[_("Use selected text")] and selected then
        extra[#extra + 1] = { label = _("Use selected text"), stay = true, run = function(v) v:setText("text", selected) end }
    end
    if actions[_("Remove")] then
        extra[#extra + 1] = { label = _("Remove"), icon = "trash", run = actions[_("Remove")].callback }
    end
    return Nav.write{ title = _("Chapter title"), text = dialog.input, hint = _("Chapter title"),
        cursor_at_end = dialog.cursor_at_end, ok = actions[_("Save")] and _("Save") or _("Add"), extra = extra,
        set = function(text)
            dialog.getInputText = function() return text end
            save.callback()
        end }
end

-- ── Stock's small windows, by what they say ─────────────────────────────
-- The stock widget is built and never shown: its texts and callbacks move to
-- a Fern window as they are.
local questions, notices, values = {}, {}, {}
local function question(msgid, title, body, ok, more)
    local q = more or {}
    q[1], q[2], q[3] = _(title), type(body) == "function" and body or body and _(body) or "", ok and _(ok)
    questions[_(msgid)] = q
end

question("Clear location history?", "Clear location history?", "The Back action will have nowhere to return.", "Clear")
question("Clear forward location history?", "Clear forward location history?", "The next location action will have nowhere to go.", "Clear")
question(_("Exit KOReader?"), "Exit Fern?", "You return to Kobo Home.", "Exit")
question("Are you sure you want to clear your custom table of contents?", "Clear your custom contents?", "The book’s own chapters come back.", "Clear")
question("Inactive marked pages are pages that you tagged as start hidden flow or restart regular flow, but that other marked pages made them have no effect.\nAre you sure you want to clear them?",
    "Clear inactive marked pages?", "They start or end a hidden flow, but other marked pages keep them from having any effect.", "Clear")
question("Are you sure you want to clear all your custom hidden flows?", "Clear all your hidden flows?", "Every page is part of the book again.", "Clear")
question("Use publisher page numbers?\nThe document will be reloaded.", "Use publisher page numbers?", "The book opens again.", "Use")
question("The table of contents for this book is currently an alternative one built from the document headings.\nDo you want to get back the original table of contents? (The book will be reloaded.)",
    "Use the book’s own contents?", "The chapters now come from the headings in the text. The book opens again.", "Use")
question("Do you want to use an alternative table of contents built from the document headings?",
    "Build contents from the headings?", "The chapters come from the headings in the text. You can go back to the book’s own contents.", "Build")

local help = {
    [_([[
If the book has no table of contents or you would like to substitute it with your own, you can create a custom TOC. The original TOC (if available) will not be altered.

You can create, edit and remove chapters:
- in Page browser, by long-pressing on a thumbnail;
- on a book page, by selecting some text to be used as the chapter title.
(Once you're done building it and don't want to see the buttons anymore, you can disable Edit mode.)

This custom table of contents is currently limited to a single level and can't have sub-chapters.]])] = { _("Custom contents"),
        _("If the book has no table of contents, or you want your own, you can create one. The original stays as it is.") .. "\n" ..
        _("Create, edit and remove chapters") .. "\n" .. _("In Page browser, hold a page.") .. "\n" ..
        _("On a book page, select the text that will be the title of the chapter.") .. "\n" ..
        _("When you finish") .. "\n" .. _("Turn off Edit mode, and its buttons no longer appear.") .. "\n" ..
        _("One level only") .. "\n" .. _("Your chapters cannot hold other chapters inside."),
        { _("Create, edit and remove chapters"), _("When you finish"), _("One level only") } },
    [_([[
Custom hidden flows can be created to exclude sections of the book from your normal reading flow:
- hidden flows will automatically be skipped when turning pages within the regular flow;
- pages part of hidden flows are assigned distinct page numbers and won't be considered in the various book & chapter progress and time to read features;
- following direct links to pages in hidden flows will still work, including from the TOC or Book map.

This can be useful to exclude long footnotes or bibliography sections.
It can also be handy when interested in reading only a subset of a book.

In Page browser, you can long-press on a thumbnail to start a hidden flow or restart the regular flow on this page.
(Once you're done building it and don't want to see the button anymore, you can disable Edit mode.)

Hidden flows are shown with gray or hatched background in Book map and Page browser.]])] = { _("Custom hidden flows"),
        _("A hidden flow is a part of the book you do not want to read, such as long notes or a bibliography. Page turns skip it, and it does not count in the pages and times left.") .. "\n" ..
        _("Create and remove hidden flows") .. "\n" ..
        _("In Page browser, hold the page where the hidden flow starts, then the page where the book goes on.") .. "\n" ..
        _("When you finish") .. "\n" .. _("Turn off Edit mode, and its buttons no longer appear.") .. "\n" ..
        _("Opening a hidden page") .. "\n" ..
        _("Links, Chapters and Book map still open it. Book map and Page browser show it in gray."),
        { _("Create and remove hidden flows"), _("When you finish"), _("Opening a hidden page") } },
}

local function spinner(title, o) values[_(title)] = o end
spinner("Characters per page", {})
spinner("Page numbers font size", {})
spinner("Number of overlapped lines", { title = _("Overlapped lines"), text = _("Lines repeated on the next page.") })
spinner("Set horizontal overlap", { title = _("Horizontal overlap"), unit = "%" })
spinner("Set vertical overlap", { title = _("Vertical overlap"), unit = "%" })
spinner("Scrolling distance", { text = _("How much of the page each step moves. 1 is a whole page.") })
spinner("ToC entries per page", { title = _("Chapters per page") })
spinner("ToC entry font size", { title = _("Chapter font size") })
Nav.questions, Nav.notices, Nav.values, Nav.help = questions, notices, values, help
Nav.question, Nav.spinner = question, spinner

function Nav.fromQuestion(box)
    local q = questions[box.text]
    if not q then return nil end
    local body = get(q[2])
    if q.stay then
        -- Here the main action goes on, and only its own button ends the job:
        -- Back and a tap outside change nothing.
        local view
        view = Nav.window{ title = q[1], close = false, body = function(v, x, y, w, room) return v:paragraph(body, x + 8, y + 30, w - 16, room - 40, 38) + 40 end,
            footer = { { { label = q.stay, id = "stop", run = function() view:after(box.ok_callback)() end },
                { label = q[3], id = "primary", primary = true, run = function() view:after(box.cancel_callback)() end } } } }
        return view
    end
    return W.question{ title = q[1], consequence = body ~= "" and body or nil,
        primary = W.primary(q[3] or box.ok_text or _("OK"), box.ok_callback),
        cancel = { label = q.cancel or box.cancel_text or _("Cancel"), run = box.cancel_callback } }
end

function Nav.fromSpin(spin, o)
    o = o or values[spin.title_text]
    if not o then return nil end
    local decimals = tonumber((spin.precision or ""):match("%%%.(%d)f") or 0)
    if decimals == 2 and (spin.value_step or 1) >= 0.1 then decimals = 1 end
    local unit, scale = o.unit or spin.unit, o.scale or 1
    if scale ~= 1 then decimals = 0 end
    local function format(n)
        local text = decimals > 0 and string.format("%." .. decimals .. "f", n) or tostring(n)
        return unit and text .. " " .. unit or text
    end
    local window
    local function up(n) return n and tonumber(string.format("%.6f", n * scale)) end
    local function handle(value) return { value = value, onClose = function() if window and not window.closed then window:close("set") end end } end
    local extra = {}
    if spin.extra_text and spin.extra_callback then
        extra[1] = { label = spin.extra_text, run = function() spin.extra_callback(handle(spin.value)) end }
    end
    if spin.option_text and spin.option_callback then
        extra[#extra + 1] = { label = spin.option_text, run = function() spin.option_callback(handle(spin.value)) end }
    end
    window = Nav.number{ title = o.title or spin.title_text, text = o.text or spin.info_text, value = up(spin.value), min = up(spin.value_min), max = up(spin.value_max),
        step = up(spin.value_step or 1), hold_step = up(spin.value_hold_step), default = up(spin.default_value), format = format, always = spin.ok_always_enabled,
        extra = extra, onClose = spin.close_callback, cancel = spin.cancel_callback, set = function(n)
            spin.value = n / scale
            spin.callback(handle(spin.value))
        end }
    return window
end

function Nav.fromTime(picker)
    if picker.title_text ~= _("Autoturn time") then return nil end
    return Nav.number{ title = _("Autoturn time"), text = _("Turns the page by itself."), always = picker.ok_always_enabled,
        fields = {
            { label = _("Minutes"), value = picker.min, min = 0, max = picker.min_max or 1440, default = picker.min_default or 0, hold_step = 10 },
            { label = _("Seconds"), value = picker.sec, min = 0, max = picker.sec_max or 59, default = picker.sec_default or 0, hold_step = 10 },
        },
        extra = { { label = _("Disable"), run = picker.cancel_callback } },
        set = function(minutes, seconds) picker.callback({ min = minutes, sec = seconds }) end }
end

local function classOf(widget, name)
    local class = package.loaded[name]
    if type(class) ~= "table" then return false end
    local meta = getmetatable(widget)
    for _i = 1, 8 do
        if meta == nil then return false end
        if meta == class then return true end
        meta = getmetatable(meta)
    end
    return false
end
Nav.classOf = classOf

-- The notices these tools give in stock's words.
local ZOOM = { "In combination with continuous view (scroll mode)", "Manual zoom works best with page view.", "Continuous view (scroll mode) works best" }
function Nav.fromNotice(box)
    local text = box.text
    if type(text) ~= "string" then return nil end
    if help[text] then
        local page = help[text]
        return W.notice{ title = page[1], text = page[2], headings = page[3], onClose = box.dismiss_callback }
    end
    -- The values after a change, one line each. Closing them goes back to the settings.
    local zoom = _([[Zoom set to:

    mode: %1
    number of columns: %2
    number of rows: %4
    horizontal overlap: %3 %
    vertical overlap: %5 %
    zoom factor: %6]]):match("^[^\n]+")
    if text:sub(1, #zoom) == zoom then
        local lines = {}
        for line in text:sub(#zoom + 1):gmatch("[^\n]+") do
            line = util.trim(line)
            if line ~= "" then lines[#lines + 1] = line:sub(1, 1):upper() .. line:sub(2) end
        end
        return W.notice{ title = _("Zoom"), text = table.concat(lines, "\n"), onClose = box.dismiss_callback }
    end
    for _i, part in ipairs(ZOOM) do
        if text:find(_(part), 1, true) or text:find(part, 1, true) then
            return W.notice{ text = _("This zoom mode works best with page view."), timeout = box.timeout }
        end
    end
    for _i, start in ipairs({ _("Autoturn is now active and will automatically turn the page every %1."),
        _("Autoturn is now active and will automatically scroll %1 % of the page every %2 seconds.") }) do
        local head = start:match("^(.-)%%")
        if head and #head > 12 and text:sub(1, #head) == head then
            return W.notice{ text = (text:gsub("^" .. _("Autoturn is now active and will automatically "):gsub("%p", "%%%0"), _("Autoturn is on. It will ")
                )), timeout = box.timeout }
        end
    end
    local change = notices[text]
    if not change then return nil end
    local shown = W.notice{ title = change.title, text = change.text or text, timeout = box.timeout, icon = change.icon, onClose = box.dismiss_callback }
    -- The work this announces holds the screen until it is done.
    if change.busy then UI:forceRePaint() end
    return shown
end

-- A window to show in the place of a stock one, or nil to leave it.
Nav.takers = {
    function(w) return type(w.ok_callback) == "function" and classOf(w, "ui/widget/confirmbox") and Nav.fromQuestion(w) end,
    function(w) return classOf(w, "ui/widget/spinwidget") and Nav.fromSpin(w) end,
    function(w) return classOf(w, "ui/widget/datetimewidget") and Nav.fromTime(w) end,
    function(w) return classOf(w, "ui/widget/infomessage") and Nav.fromNotice(w) end,
}

function Nav.install()
    if UI._fern_navigation_show then return end
    UI._fern_navigation_show = true
    local show = UI.show
    UI.show = function(manager, widget, ...)
        if type(widget) == "table" and not Nav.disabled() then
            for _i, take in ipairs(Nav.takers) do
                local ok, done = pcall(take, widget)
                if ok and done then return end
                if not ok then logger.warn("Fern navigation: stock window kept:", done) end
            end
        end
        return show(manager, widget, ...)
    end
end

package.loaded.fern_navigation = Nav
return Nav
