-- Theme & colors in Settings on Home and in a book. See docs/menu-redesign/theme-notes.md.
local Device = require("device")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local T = require("ffi/util").template
local _ = require("gettext")
local Screen = Device.screen

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

return function(Kobo)
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboTheme.lua")
local kit = Kobo.kit
local u, ut, face, icon = kit.u, kit.ut, kit.face, kit.icon
local fill, fillRound, outline, token = kit.fill, kit.fillRound, kit.outline, kit.token
local TextWidget, MEDIUM = kit.TextWidget, kit.MEDIUM
local Row = Kobo.Row
local icon_dir = directory .. "kobo-menu-icons/"
local floor, max, min = math.floor, math.max, math.min

local M = {}

local function colors()
    return kit.palette()
end

-- ── Applying a change ───────────────────────────────────────────────────
-- Pages rebuild their rows in place, so a row that depends on the settings
-- (the palette name, "Restore the default look") follows every change.
local function page(title, build)
    local list = { kobo_title = title }
    function list.kobo_refill()
        for i = #list, 1, -1 do list[i] = nil end
        for _, item in ipairs(build()) do list[#list + 1] = item end
    end
    list.kobo_refill()
    return list
end

-- In a book the panel paints its own status bar. Only the visible reading
-- footer uses the bar tint below it, and shelves belong to Home.
local function barsVisible(panel)
    if panel.host ~= "reader" then return true end
    local view = panel.ui and panel.ui.view
    return view and view.footer_visible or false
end

local function showsOutside(panel)
    return (barsVisible(panel) and Theme.get("bars")) or (panel.host ~= "reader" and Theme.get("shelves"))
        or (Theme.batteryGet("style") == "inside" and Theme.batteryGet("contrast") == "soft")
end

-- Whether a change of setting `name` (nil: Restore the default look) alters
-- something outside the panel. `before` is showsOutside(panel) before the change.
-- The bars, shelves and Soft fill paint with the palette and intensity (the
-- Night palette and its intensity only in Night mode); the other settings show
-- only in the panel, or in sheets that are not on screen now.
local function altersOutside(panel, name, before)
    if name == "bars" then return barsVisible(panel) end
    if name == "shelves" then return panel.host ~= "reader" end
    if name == nil or name == "palette" or name == "intensity" then return before or showsOutside(panel) end
    if name == "night_palette" or name == "night_intensity" then
        return Theme.night() and (before or showsOutside(panel))
    end
    return false
end

-- The shared Undo (KoboUndo.lua); nil when it did not load.
local function undo()
    local Undo = package.loaded.kobo_undo
    if Undo then return Undo end
    local ok, loaded = pcall(dofile, directory .. "KoboUndo.lua")
    return ok and type(loaded) == "table" and loaded or nil
end

-- The panel while it is still on screen, else nil.
local function shown(panel)
    return panel and panel.show_parent and UIManager:isWidgetShown(panel.show_parent) and panel or nil
end

-- After a setting changed: rebuild the open pages and repaint. `outside` is
-- true when the change alters something outside the panel (altersOutside);
-- `updating` is true when the caller (a checkbox or radio row) updates the
-- panel itself.
local function sync(panel, outside, updating)
    if not panel then return end
    for _, list in ipairs(panel.item_table_stack or {}) do
        if list.kobo_refill then list.kobo_refill() end
    end
    if panel.item_table and panel.item_table.kobo_refill then panel.item_table.kobo_refill() end
    -- Every row changes color: never the single-row refresh of a stepper tap.
    panel.refresh_row = nil
    if outside then
        -- Bars and shelves sit outside the panel's own region.
        local dither = panel.host == "home" or nil
        UIManager:setDirty("all", function() return "ui", nil, dither end)
    end
    if not updating and panel.refreshSoon then panel:refreshSoon() end
end

local function set(panel, name, value, updating)
    local before = showsOutside(panel)
    if Theme.set(name, value) then sync(panel, altersOutside(panel, name, before), updating) end
end

-- ── Drawing ─────────────────────────────────────────────────────────────
local function disc(bb, x, y, d, c)
    fillRound(bb, x, y, d, d, c, floor(d / 2))
end

-- A palette chip: the tint with the accent at its center.
local function chip(bb, x, y, size, tint, accent)
    disc(bb, x, y, size, token(Theme.rounded(Theme.mix(tint, { 0, 0, 0 }, 0.13))))
    local rim = max(1, u(0.5))
    disc(bb, x + rim, y + rim, size - 2 * rim, token(tint))
    local dot = floor(size * 0.46)
    local inset = floor((size - dot) / 2)
    disc(bb, x + inset, y + inset, dot, token(accent))
end

-- Base of the self-drawn rows: parts are placed widgets, as in the panel's Row.
local Block = InputContainer:extend{ enabled = false }

function Block:setup(height)
    self.height = height
    kit.rowGestures(self)
    self.parts = {}
end

function Block:add(widget, x, y)
    self.parts[#self.parts + 1] = { widget = widget, x = x, y = y }
    return widget:getSize()
end

function Block:paintParts(bb, x, y)
    for _, part in ipairs(self.parts) do part.widget:paintTo(bb, x + part.x, y + part.y) end
end

function Block:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self:paintParts(bb, x, y)
    self._painted = true
end

function Block:free()
    self._painted = false
    for _, part in ipairs(self.parts or {}) do part.widget:free() end
end

function Block:onTapSelect() return true end
function Block:onHoldSelect() return true end

-- Which of `zones` ({ x, y, w, h, ... } relative to the block) holds a position.
function Block:zoneAt(pos, zones)
    local rx, ry = pos.x - self.dimen.x, pos.y - self.dimen.y
    for _, zone in ipairs(zones) do
        local hit = zone.hit or zone
        if rx >= hit.x and rx < hit.x + hit.w and ry >= hit.y and ry < hit.y + hit.h then return zone end
    end
end

-- A muted paragraph (the preview's .note).
local Note = Block:extend{}

function Note:init()
    local p = colors()
    local text = TextBoxWidget:new{ text = self.text, face = face(u(14)), width = self.width, fgcolor = p.muted,
        bgcolor = p.paper, line_height = 0.2 }
    self:setup(text:getSize().h + 2 * u(9))
    self:add(text, 0, u(9))
end

-- One widget per grid row lets the panel page long names and extra colors.
local Strip = Block:extend{ enabled = true }

function Strip:init()
    local p = colors()
    local height = u(self.columns == 6 and 80 or 84)
    self.zones = {}
    local size = u(56)
    for i, id in ipairs(self.ids) do
        local left = floor((i - 1) * self.width / self.columns)
        local width = floor(i * self.width / self.columns) - left
        local selected = id == Theme.activePalette()
        local palette = Theme.palettes[id]
        local wide = self.columns == 6
        local font = face(u(wide and #palette.name > 11 and 12.5 or 16))
        local label = TextBoxWidget:new{ text = palette.name, face = font, bold = selected,
            height = wide and 2 * floor(font.size * 1.1 + 0.5) or nil,
            height_adjust = true, height_overflow_show_ellipsis = true,
            width = width - u(4), alignment = "center", fgcolor = p.ink, bgcolor = p.paper, line_height = 0.1 }
        local zone = { x = left, y = 0, w = width, id = id, label = label, selected = selected,
            color = palette.square or Theme.tokens(id, Theme.activeLevel()).accent }
        self.zones[i] = zone
        height = max(height, u(12) + size + label:getSize().h)
    end
    self:setup(height)
    for _, z in ipairs(self.zones) do
        z.h = height
        z.left = z.x + floor((z.w - size) / 2)
        self:add(z.label, z.x + u(2), u(10) + size)
        if z.selected then
            self:add(Theme.tintedIcon(icon_dir .. "ink/check.svg", u(16), Theme.INK), z.left + size - u(10), u(2))
        end
    end
end

function Strip:paintTo(bb, x, y)
    local p, size = colors(), u(56)
    for _, z in ipairs(self.zones) do
        local left, top = x + z.left, y + u(5)
        fillRound(bb, left, top, size, size, token(z.color), u(5))
        outline(bb, left, top, size, size, u(1), z.selected and p.paper or p.muted, u(5))
        if z.selected then
            local gap = u(4.5)
            outline(bb, left - gap, top - gap, size + 2 * gap, size + 2 * gap, u(2.5), p.ink, u(9))
            disc(bb, left + size - u(13), y, u(22), p.ink)
            disc(bb, left + size - u(11.5), y + u(1.5), u(19), token(Theme.WHITE))
        end
    end
    if self.bottom then fill(bb, x, y + self.height - u(1), self.width, u(1), p.row_line) end
    Block.paintTo(self, bb, x, y)
end

function Strip:onTapSelect(_, ges)
    if not self._painted or self.panel.closed or self.generation ~= Theme.generation then return true end
    local z = ges and ges.pos and self:zoneAt(ges.pos, self.zones)
    if z and Theme.choose(z.id) then sync(self.panel, showsOutside(self.panel)) end
    return true
end

-- The draft belongs to this editor only. Color identity is its RGB value.
local function rgb(tones)
    local h, s, l = tones[1], tones[2] / 100, tones[3] / 100
    local a = s * min(l, 1 - l)
    local function channel(n)
        local k = (n + h / 30) % 12
        return floor(255 * (l - a * max(-1, min(k - 3, 9 - k, 1))) + 0.5)
    end
    return string.format("#%02x%02x%02x", channel(0), channel(8), channel(4))
end

local function hsl(id)
    local c = Theme.palettes[id].square
    local r, g, b = c[1] / 255, c[2] / 255, c[3] / 255
    local hi, lo = max(r, g, b), min(r, g, b)
    local d, l = hi - lo, (hi + lo) / 2
    local h = d == 0 and 0 or hi == r and ((g - b) / d) % 6 or hi == g and (b - r) / d + 2 or (r - g) / d + 4
    local s = d == 0 and 0 or d / (1 - math.abs(2 * l - 1))
    return { floor(h * 60 + 0.5) % 360, floor(s * 100 + 0.5), floor(l * 100 + 0.5) }
end

local function draft(id)
    if id then return { name = Theme.palettes[id].name, tones = hsl(id), id = id } end
    local used, n = {}, 1
    for _, key in ipairs(Theme.grid()) do used[Theme.palettes[key].name:lower()] = true end
    while used[T(_("My color %1"), n):lower()] do n = n + 1 end
    local tones = { (20 + 80 * #Theme.customColors()) % 360, 55, 35 }
    while Theme.palettes[rgb(tones)] do tones[1] = (tones[1] + 5) % 360 end
    return { name = T(_("My color %1"), n), tones = tones, id = rgb(tones) }
end

local function editColor(panel, id)
    local function load(name)
        local ok, module = pcall(dofile, directory .. name .. ".lua")
        if ok then return module end
    end
    local W = package.loaded.fern_window or load("FernWindow")
    local N = package.loaded.fern_number or load("FernNumber")
    if not W or not N then
        UIManager:show(require("ui/widget/infomessage"):new{ text = _("Color editor unavailable.") })
        return
    end
    if not id and #Theme.customColors() >= 12 then
        return W.notice{ title = _("Add a color"), text = _("You have 12 colors of your own, and there is room for 12. To add another, choose one of yours, tap Edit color and delete it.") }
    end
    local generation, mode, owner = Theme.generation, Theme.night(), panel.item_table
    local function current()
        return not panel.closed and panel.item_table == owner and generation == Theme.generation and mode == Theme.night()
    end
    local data = draft(id)
    -- The controls round HSL to integers. Keep the exact source RGB at the starting values.
    local hue, strength, lightness = unpack(data.tones)
    local metrics = W.metrics()
    local width = metrics.width - 2 * (metrics.inset + metrics.edge)
    local function open(errorText)
        if not current() then return end
        local body = require("ui/widget/verticalgroup"):new{}
        local window, closed, canceled
        local name = Block:new{ width = width, enabled = true }
        name:setup(ut(68))
        function name:getSize() return self.dimen end
        function name:paintTo(bb, x, y)
            self.dimen.x, self.dimen.y = x, y
            fillRound(bb, x, y + u(6), u(52), u(52), token(Theme.triple(tonumber(data.id:sub(2), 16))), u(5))
            local count = select(2, data.name:gsub("[^\128-\191]", ""))
            for i, text in ipairs{ data.name, T(_("Up to 24 characters · %1 used"), count) } do
                local label = TextWidget:new{ text = text, face = face(u(i == 1 and 16 or 13)),
                    max_width = width - u(68), fgcolor = i == 1 and colors().ink or colors().muted }
                label:paintTo(bb, x + u(64), y + ut(i == 1 and 10 or 35))
                label:free()
            end
            self._painted = true
        end
        function name:onTapSelect()
            if closed or not current() or not self._painted then return true end
            local dialog
            local function close() UIManager:close(dialog) end
            dialog = require("ui/widget/inputdialog"):new{
                title = _("Name"), input = data.name, allow_newline = false,
                modal = true, -- the editor is: a plain dialog would open behind it
                buttons = { { { text = _("Cancel"), id = "close", callback = close },
                    { text = _("Set"), is_enter_default = true, callback = function()
                        local value = dialog:getInputText()
                        close()
                        if not closed and current() then data.name = value; window:refresh() end
                    end } } },
            }
            UIManager:show(dialog)
            dialog:onShowKeyboard()
            return true
        end
        body[1] = name
        if errorText then
            body[#body + 1] = TextBoxWidget:new{ text = errorText, face = face(u(14)), width = width,
                fgcolor = colors().ink, bgcolor = colors().paper }
        end
        for i, spec in ipairs{ { _("Hue"), 0, 355 }, { _("Strength"), 10, 100 }, { _("Lightness"), 15, 60 } } do
            local row = N.row{
                label = spec[1], width = width, min = min(spec[2], data.tones[i]), max = max(spec[3], data.tones[i]), step = 5,
                get = function() return data.tones[i] end,
                set = function(value)
                    if closed or not current() then return end
                    data.tones[i] = value
                    local h, s, l = unpack(data.tones)
                    data.id = h == hue and s == strength and l == lightness and id or rgb(data.tones)
                    window:refresh()
                end,
                format = function(v) return tostring(v) .. (i == 1 and "°" or "%") end,
            }
            body[#body + 1] = row
        end
        local actions = {}
        local known = false
        for _, entry in ipairs(Theme.customColors()) do if entry.id == id then known = true end end
        if known then
            actions[1] = { id = "delete", label = _("Delete"), run = function()
                if canceled or not current() then return end
                local restore = Theme.deleteColor(id)
                if not restore then return end
                sync(panel, showsOutside(panel))
                local Undo = undo()
                if Undo then Undo.show{ text = T(_("%1 deleted"), data.name), undo = function()
                    if restore() then
                        if shown(panel) then sync(panel, showsOutside(panel)) else UIManager:setDirty("all", "ui") end
                    end
                end } end
            end }
        end
        actions[#actions + 1] = { label = _("Cancel"), cancel = true }
        actions[#actions + 1] = W.primary(_("Save"), function()
            if canceled or not current() then return end
            local ok, message = Theme.saveColor(id, data.id, data.name)
            if not ok then return open(message) end
            sync(panel, showsOutside(panel), true)
            panel:updateItems(nil, "fern_theme_selected")
        end)
        window = W.frame{ title = id and _("Edit color") or _("Add a color"), body = body,
            actions = actions, onClose = function(reason)
                closed = true
                canceled = reason ~= "primary" and reason ~= "delete"
            end }
        UIManager:show(window)
    end
    open()
end
local Header = Block:extend{ enabled = true }
function Header:init()
    local p = colors()
    local gap = u(6)
    local half = floor((self.width - gap) / 2)
    self.zones = {}
    self:setup(max(u(54), ut(54)) + u(3) + max(u(44), ut(44)))
    local function button(x, y, width, h, label, glyph, action, on, sub, dark)
        local w = width - u(12)
        local text = TextWidget:new{ text = label, face = face(u(16)), bold = on, fgcolor = p.ink,
            max_width = w - (glyph and u(28) or 0) - (on and u(26) or 0) }
        local th = text:getSize().h
        local line = sub and TextWidget:new{ text = sub.name, face = face(u(13)), fgcolor = p.ink,
            max_width = w - u(54) - u(18) }
        local text_width = max(text:getSize().w, line and line:getSize().w + u(18) or 0)
        local left = x + floor((width - text_width
            - (glyph and u(28) or 0) - (on and u(26) or 0)) / 2)
        if glyph then
            self:add(icon(glyph, u(20), on and "ink" or "green"), left, y + floor((h - u(20)) / 2))
            left = left + u(28)
        end
        local top = y + floor((h - th - (line and line:getSize().h or 0)) / 2)
        self:add(text, left, top)
        local z = { x = x, y = y, w = width, h = h, on = on, action = action }
        if line then
            z.dot = { x = left, y = top + th + floor((line:getSize().h - u(12)) / 2),
                color = sub.square or Theme.tokens(sub.id, Theme.activeLevel(dark)).accent }
            self:add(line, left + u(18), top + th)
        end
        if on then self:add(icon("check", u(18), "ink"), left + text_width + u(8), y + floor((h - u(18)) / 2)) end
        self.zones[#self.zones + 1] = z
    end
    local night, apart = Theme.night(), Theme.separate()
    local mode_h = max(u(54), ut(54))
    for i, label in ipairs{ _("Light"), _("Night") } do
        local dark = i == 2
        button((i - 1) * (half + gap), 0, half, mode_h, label, dark and "moon" or "sun", function()
            if dark == Theme.night() then return end
            UIManager:broadcastEvent(require("ui/event"):new("SetNightMode", dark))
            if dark == Theme.night() then
                if self.generation == Theme.generation then Theme.modeChanged() end
                sync(self.panel, false)
            end
        end, dark == night, apart and Theme.palettes[Theme.activePalette(dark)], dark)
    end
    local y, right = mode_h + u(3), self.width
    local chosen = Theme.palettes[Theme.activePalette()]
    local function command(label, glyph, id)
        local text = TextWidget:new{ text = label, face = face(u(16)) }
        local width = min(text:getSize().w + u(glyph and 46 or 20), floor(self.width * 0.34))
        text:free()
        right = right - width
        button(right, y, width, self.height - y, label, glyph, function() editColor(self.panel, id) end)
        right = right - u(8)
    end
    command(_("Add a color"), "plus")
    if chosen.custom then command(_("Edit color"), nil, chosen.id) end
    local title = not apart and _("Palette for Light and Night") or night and _("Palette for Night only")
        or _("Palette for Light only")
    local head = TextBoxWidget:new{ text = title, face = face(u(12)), bold = true, width = right,
        fgcolor = p.green, bgcolor = p.paper }
    local line = TextBoxWidget:new{ text = chosen.name, face = face(u(15)), width = right,
        fgcolor = p.ink, bgcolor = p.paper }
    local h = head:getSize().h + line:getSize().h
    self.height = max(self.height, y + h + u(6))
    self.dimen.h = self.height
    local top = y + floor((self.height - y - h) / 2)
    self:add(head, 0, top)
    self:add(line, 0, top + head:getSize().h)
end

function Header:paintTo(bb, x, y)
    local p = colors()
    for _, z in ipairs(self.zones) do
        if z.on then fillRound(bb, x + z.x, y + z.y, z.w, z.h, p.rail_active, u(5)) end
        if z.dot then
            disc(bb, x + z.dot.x, y + z.dot.y, u(12), p.ink)
            disc(bb, x + z.dot.x + u(1), y + z.dot.y + u(1), u(12) - 2 * u(1), token(z.dot.color))
        end
        outline(bb, x + z.x, y + z.y, z.w, z.h, z.on and u(2) or u(1), z.on and p.ink or p.card_line, u(5))
    end
    Block.paintTo(self, bb, x, y)
end

function Header:onTapSelect(_, ges)
    if self._painted and not self.panel.closed and self.generation == Theme.generation then
        local z = ges and ges.pos and self:zoneAt(ges.pos, self.zones)
        if z then z.action() end
    end
    return true
end

-- One intensity level: its name and description, then the tint, card and
-- accent at that level beside a Kaleido approximation of the tint.
local Level = Block:extend{ enabled = true }

function Level:init()
    local p = colors()
    local level = self.level
    self:setup(ut(80))
    local check = u(20)
    local text_w = self.width - check - u(13)
    local name = level.name
    if level.id == Theme.defaults.intensity then name = T(_("%1 · default"), name) end
    local title = TextWidget:new{ text = name, face = face(u(16)), bold = MEDIUM, fgcolor = p.ink, max_width = text_w }
    local desc = TextWidget:new{ text = level.desc, face = face(u(13)), fgcolor = p.muted, max_width = text_w }
    local bar_h = u(17)
    local stack = title:getSize().h + desc:getSize().h + u(5) + bar_h
    local top = floor((self.height - stack) / 2)
    self:add(title, 0, top)
    self:add(desc, 0, top + title:getSize().h)
    self.bar = { y = top + title:getSize().h + desc:getSize().h + u(5), h = bar_h, w = text_w }
    local caption = TextWidget:new{ text = _("on Kaleido"), face = face(u(10)), fgcolor = p.muted }
    self.caption_w = caption:getSize().w
    local gap = u(4)
    local used = floor(text_w * 0.38) + floor(text_w * 0.20) + floor(text_w * 0.08) + 3 * gap
    self.caption_x = used
    self:add(caption, used, self.bar.y + floor((bar_h - caption:getSize().h) / 2))
    if self.selected() == level.id then
        self:add(icon("check", check, "check"), self.width - check, floor((self.height - check) / 2))
    end
end

function Level:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = colors()
    local t = Theme.tokens(Theme.activePalette(), self.level.id)
    local bar, gap = self.bar, u(4)
    local bx = x
    for _, segment in ipairs{ { 0.38, t.tint }, { 0.20, t.card }, { 0.08, t.accent } } do
        local w = floor(bar.w * segment[1])
        fillRound(bb, bx, y + bar.y, w, bar.h, token(segment[2]), u(3))
        outline(bb, bx, y + bar.y, w, bar.h, 1, token(Theme.rounded(Theme.mix(segment[2], { 0, 0, 0 }, 0.08))), u(3))
        bx = bx + w + gap
    end
    local kx = x + self.caption_x + self.caption_w + gap
    local kaleido = Theme.kaleido(t.tint)
    fillRound(bb, kx, y + bar.y, floor(bar.w * 0.18), bar.h, token(kaleido), u(3))
    outline(bb, kx, y + bar.y, floor(bar.w * 0.18), bar.h, 1,
        token(Theme.rounded(Theme.mix(kaleido, { 0, 0, 0 }, 0.08))), u(3))
    self:paintParts(bb, x, y)
    if not self.last then
        fill(bb, x, y + self.height - max(1, u(1)), self.width, max(1, u(1)), p.row_line)
    end
    self._painted = true
end

function Level:onTapSelect()
    if self._painted and not self.panel.closed then self.pick(self.level.id) end
    return true
end

-- ── Rows ────────────────────────────────────────────────────────────────
-- Self-drawn blocks have no label of their own: the stock menu search skips them.
local function widget(build)
    return { kobo_widget = build, ignored_by_menu_search = true }
end

local function note(text)
    return widget(function(_panel, width) return Note:new{ width = width, text = text } end)
end

-- Grow captions to their measured height, including on larger type.
local function scopeRow(text, caption, glyph, checked, toggle)
    local item = { text = text, kobo_caption = caption, kobo_icon = glyph, checked_func = checked, callback = toggle }
    item.kobo_widget = function(panel, width)
        local row = Row:new{ panel = panel, item = item, width = width, height = panel.row_h }
        local label = row.parts[#row.parts]
        local p = colors()
        local note = TextBoxWidget:new{ text = caption, face = face(u(13)), width = label.widget.width,
            fgcolor = p.muted, bgcolor = p.paper, line_height = 0.12 }
        local height = label.widget:getSize().h + note:getSize().h
        -- Beside a taller row in two columns the panel asks for its height.
        function row.grow(this, to)
            local extra = max(0, to - this.height)
            for _, part in ipairs(this.parts) do part.y = part.y + floor(extra / 2) end
            this.height = this.height + extra
            this.dimen.h = this.height
        end
        row:grow(height + u(8))
        label.y = floor((row.height - height) / 2)
        row.parts[#row.parts + 1] = { widget = note, x = label.x, y = label.y + label.widget:getSize().h }
        return row
    end
    return item
end

local function intensityTitle()
    if not Theme.separate() then return _("Intensity") end
    return Theme.night() and _("Intensity for Night only") or _("Intensity for Light only")
end

local function intensityPage()
    return page(intensityTitle(), function()
        -- R17: one line that states what the screen can't show (how the tint reads on the device).
        local rows = { note(_("Stronger levels show more tint on color e-ink.")) }
        for _, level in ipairs(Theme.levels) do
            rows[#rows + 1] = widget(function(panel, width)
                return Level:new{ panel = panel, width = width, level = level,
                    selected = function() return Theme.activeLevel() end,
                    pick = function(id) set(panel, Theme.night() and Theme.separate() and "night_intensity" or "intensity", id) end }
            end)
        end
        return rows
    end)
end

local scopes = {
    { "icons", _("Icons take the accent color"), "grid" },
    { "rail", _("A bar beside the open tab"), "mark" },
    { "checks", _("Checked boxes and choices"), "list-checks" },
    { "labels", _("Small titles on cards"), "type" },
    { "surfaces", _("Off uses neutral paper grays"), "layers", _("Tint the selected tab and cards") },
    { "background", _("A soft wash of the palette instead of plain white or black"), "brush", _("Tint menu and sheet backgrounds") },
    { "bars", _("Plain bars, as in a folder, and the reading footer. Home artwork and the open panel keep theirs."),
        "footer", _("Color the top and bottom bars") },
    { "shelves", _("Wood palettes keep the real wood"), "shelf", _("Shelves follow the palette") },
    { "highlight", _("New highlights only; saved ones keep their color"), "highlight", _("Highlights follow the palette") },
    { "contrast", _("Makes tinted text and icons stand out slightly more"), "contrast", _("Contrast boost") },
}

local function applyPage()
    return page(_("Where colors apply"), function()
        local rows = {}
        for i, spec in ipairs(scopes) do
            local name, caption, glyph, label = unpack(spec)
            local function checked()
                if label then return Theme.get(name) end
                return Theme.get("accent")[name]
            end
            rows[i] = scopeRow(label or Theme.accents[i][2], caption, glyph, checked, function(panel)
                if label then set(panel, name, not checked(), true)
                elseif Theme.setAccent(name, not checked()) then sync(panel, false, true) end
            end)
        end
        return rows
    end)
end

local function batteryPage(which, title)
    local entry = Theme.battery[which]
    return page(title, function()
        local rows = {}
        for _, choice in ipairs(entry.values) do
            rows[#rows + 1] = {
                text = choice[2], radio = true,
                checked_func = function() return Theme.batteryGet(which) == choice[1] end,
                callback = function(panel)
                    if Theme.batterySet(which, choice[1]) then sync(panel, true, true) end
                end,
            }
        end
        return rows
    end)
end

local function batteryName(which)
    local value = Theme.batteryGet(which)
    for _, choice in ipairs(Theme.battery[which].values) do
        if choice[1] == value then return choice[2] end
    end
end

local function levelName()
    return Theme.level[Theme.activeLevel()].name
end

local function countOn(on)
    return on == 0 and _("Off") or T(_("%1 on"), on)
end

-- What "Where colors apply" shows: how many of its page's checks are on.
local function applySummary()
    local accent, on = Theme.get("accent"), 0
    for _, part in ipairs(Theme.accents) do
        if accent[part[1]] then on = on + 1 end
    end
    for _, spec in ipairs(scopes) do
        if spec[4] and Theme.get(spec[1]) then on = on + 1 end
    end
    return countOn(on)
end

-- `night`: the native Night mode row. The Light and Night buttons are its place in the panel.
local function mainPage(night)
    local main = page(_("Theme & colors"), function()
        local rows = { setmetatable({ text = _("Night mode"), kobo_widget = function(panel, width)
            return Header:new{ panel = panel, width = width, generation = Theme.generation }
        end }, { __index = night }) }
        local ids, selected = Theme.grid(), Theme.activePalette()
        local cols = Screen:getWidth() > Screen:getHeight() and 6 or 4
        for first = 1, #ids, cols do
            local line = { unpack(ids, first, min(first + cols - 1, #ids)) }
            rows[#rows + 1] = widget(function(panel, width)
                return Strip:new{ panel = panel, width = width, generation = Theme.generation,
                    ids = line, columns = cols, bottom = first + cols > #ids }
            end)
            -- Menu search finds the squares by their first line.
            if first == 1 then rows[#rows].text, rows[#rows].ignored_by_menu_search = _("Palette"), nil end
            for _, id in ipairs(line) do
                if id == selected then rows[#rows].menu_item_id = "fern_theme_selected" end
            end
        end
        rows[#rows + 1] = { text = intensityTitle(), kobo_icon = "contrast", mandatory_func = levelName,
            sub_item_table_func = intensityPage }
        rows[#rows + 1] = { text = _("Set Light and Night separately"), kobo_icon = "half-day",
            checked_func = Theme.separate, callback = function(panel)
                if Theme.setSeparate(not Theme.separate()) then sync(panel, Theme.night() and showsOutside(panel), true) end
            end }
        rows[#rows + 1] = { text = _("Where colors apply"), kobo_icon = "brush", mandatory_func = applySummary,
            sub_item_table_func = applyPage }
        rows[#rows + 1] = { text = _("Battery style"), kobo_icon = "battery",
            mandatory_func = function() return batteryName("style") end,
            sub_item_table_func = function() return batteryPage("style", _("Battery style")) end }
        if Theme.batteryGet("style") == "inside" then
            rows[#rows + 1] = { text = _("Number contrast"), kobo_icon = "type",
                mandatory_func = function() return batteryName("contrast") end,
                help_text = _("Number contrast applies to the percentage inside the battery."),
                sub_item_table_func = function() return batteryPage("contrast", _("Number contrast")) end }
        end
        if not Theme.isDefault() then
            -- No caption (R17): the reset acts at once and the Undo names it.
            rows[#rows + 1] = {
                text = _("Restore the default look"), kobo_icon = "refresh", keep_menu_open = true,
                callback = function(panel)
                    local before = showsOutside(panel)
                    local saved = Theme.snapshot()
                    if not Theme.reset() then return end
                    sync(panel, altersOutside(panel, nil, before))
                    -- Reversible (U1): no question first, the shared Undo after.
                    local Undo = undo()
                    if Undo then
                        local generation = Theme.generation
                        Undo.show{ text = _("Default look restored"), undo = function()
                            if generation ~= Theme.generation then return end
                            local was = showsOutside(panel)
                            if Theme.restore(saved) then
                                sync(shown(panel), altersOutside(panel, nil, was))
                                if not shown(panel) and altersOutside(panel, nil, was) then
                                    UIManager:setDirty("all", "ui")
                                end
                            end
                        end }
                    end
                end,
            }
        end
        return rows
    end)
    main.kobo_theme_grid = true
    return main
end

-- The Theme & colors row: its value is a swatch and the name of the palette
-- in use (the night palette in night mode, when one is chosen). `native` finds a live menu item.
function M.row(native)
    local night = native and native("night_mode")
    return {
        text = _("Theme & colors"), kobo_icon = "palette",
        mandatory_func = function() return Theme.palettes[Theme.activePalette()].name end,
        kobo_swatch = function(bb, x, y, size)
            local t = Theme.tokens(Theme.activePalette(), Theme.activeLevel())
            chip(bb, x, y, size, t.tint, t.accent)
        end,
        sub_item_table_func = function() return mainPage(night) end,
    }
end

-- Insert the row right after `after` (a row label), or at the end.
function M.insert(rows, row, after)
    for i, item in ipairs(rows) do
        local text = item.text_func and item.text_func() or item.text
        if text == after then
            table.insert(rows, i + 1, row)
            return rows
        end
    end
    rows[#rows + 1] = row
    return rows
end

M.Theme = Theme
return M
end
