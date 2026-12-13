--[[
Theme & colors: the panel page that picks the palette, how strong the color is
and where it appears (approved preview: docs/menu-redesign/theme.html; notes:
docs/menu-redesign/theme-notes.md).

The page lives in the attached panel, under Settings at Home and under
More › Settings in a book. Every control stores a setting through KoboTheme.lua
and the panel repaints with the new tokens at once. Rows that the stock panel
cannot draw (the palette card, the quick chips, the live preview, the palette
tiles and the intensity levels) are widgets the panel pages like its own rows
(item.kobo_widget).

Shared by kobo-menu-screens.lua: `dofile(...)(Kobo).row(native)` is the
Theme & colors row.
]]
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
local u, ut, rect, face, icon = kit.u, kit.ut, kit.rect, kit.face, kit.icon
local fill, fillRound, outline, token = kit.fill, kit.fillRound, kit.outline, kit.token
local TextWidget, MEDIUM, Press, insetTint = kit.TextWidget, kit.MEDIUM, kit.Press, kit.insetTint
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

-- Whether anything outside the panel shows the theme right now: colored bars,
-- toned shelves, or the battery's Soft fill in the Status Bar.
local function showsOutside()
    return Theme.get("bars") or Theme.get("shelves")
        or (Theme.batteryGet("style") == "inside" and Theme.batteryGet("contrast") == "soft")
end

-- Whether a change of setting `name` (nil: Restore the default look) alters
-- something outside the panel. `before` is showsOutside() before the change.
-- The bars, shelves and Soft fill paint with the palette and intensity (the
-- night palette and night hues only in night mode); the other settings show
-- only in the panel, or in sheets and presses that are not on screen now.
local function altersOutside(name, before)
    if name == "bars" or name == "shelves" then return true end
    if name == nil or name == "palette" or name == "intensity" then return before or showsOutside() end
    if name == "night_palette" or name == "night_hues" then
        return Theme.night() and (before or showsOutside())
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
    local before = showsOutside()
    if Theme.set(name, value) then sync(panel, altersOutside(name, before), updating) end
end

-- ── Drawing ─────────────────────────────────────────────────────────────
local function disc(bb, x, y, d, c)
    fillRound(bb, x, y, d, d, c, floor(d / 2))
end

-- A palette chip: the tint with the accent at its center.
local function chip(bb, x, y, size, tint, accent, selected)
    if selected then
        -- A paper gap and an accent ring, as in the preview.
        local ring, gap = max(2, u(3.5)), max(1, u(2))
        disc(bb, x - ring, y - ring, size + 2 * ring, token(accent))
        disc(bb, x - gap, y - gap, size + 2 * gap, colors().paper)
    end
    disc(bb, x, y, size, token(Theme.rounded(Theme.mix(tint, { 0, 0, 0 }, 0.13))))
    local rim = max(1, u(0.5))
    disc(bb, x + rim, y + rim, size - 2 * rim, token(tint))
    local dot = floor(size * 0.46)
    local inset = floor((size - dot) / 2)
    disc(bb, x + inset, y + inset, dot, token(accent))
end

local function currentTokens()
    return Theme.tokens(Theme.get("palette"), Theme.get("intensity"))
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

function Block:zoneRegion(zone)
    return rect(self.dimen.x + zone.x, self.dimen.y + zone.y, zone.w, zone.h)
end

-- A small accent caption above a group (the preview's .label).
local Label = Block:extend{}

function Label:init()
    self:setup(u(32))
    self:add(TextWidget:new{ text = self.text, face = face(u(12)), bold = true, fgcolor = colors().green,
        max_width = self.width }, 0, u(13))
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

-- The palette card: three swatches, the palette's name, its family and level.
local PaletteCard = Block:extend{ enabled = true }

function PaletteCard:init()
    local p = colors()
    self.top, self.box_h = u(10), ut(82)
    self:setup(self.top + self.box_h + u(4))
    local palette = Theme.palettes[Theme.get("palette")]
    local level = Theme.level[Theme.get("intensity")]
    local pad, fan = u(11), u(56)
    self.fan = { x = pad, y = self.top + floor((self.box_h - fan) / 2), size = fan }
    local x = pad + fan + u(12)
    local glyph = u(20)
    local text_w = self.width - x - pad - glyph - u(8)
    local lines = {
        TextWidget:new{ text = _("Palette"), face = face(u(12)), bold = true, fgcolor = p.green, max_width = text_w },
        TextWidget:new{ text = palette.name, face = face(u(23), true), fgcolor = p.ink, max_width = text_w },
        TextWidget:new{ text = T(_("%1 · %2 intensity"), palette.family, level.name), face = face(u(13)),
            fgcolor = p.muted, max_width = text_w },
    }
    local middle = self.top + self.box_h / 2
    for i, offset in ipairs{ -24, 0, 24 } do
        local line = lines[i]
        local center = middle + (offset < 0 and -ut(-offset) or ut(offset))
        self:add(line, x, floor(center - line:getSize().h / 2 + 0.5))
    end
    self:add(icon("arrow", glyph, "green"), self.width - pad - glyph, self.top + floor((self.box_h - glyph) / 2))
end

function PaletteCard:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = colors()
    local top = y + self.top
    fillRound(bb, x, top, self.width, self.box_h, p.card, u(6))
    outline(bb, x, top, self.width, self.box_h, max(1, u(1)), p.card_line, u(6))
    -- The fan: tint, card and accent circles with a white edge.
    local t = currentTokens()
    local f = self.fan
    local white, edge = token(Theme.WHITE), max(1, u(1.5))
    local function swatch(dx, dy, d, c)
        disc(bb, x + f.x + dx, y + f.y + dy, d, token(Theme.rounded(Theme.mix(c, { 0, 0, 0 }, 0.2))))
        disc(bb, x + f.x + dx + 1, y + f.y + dy + 1, d - 2, white)
        disc(bb, x + f.x + dx + 1 + edge, y + f.y + dy + 1 + edge, d - 2 - 2 * edge, token(c))
    end
    local big, small = floor(f.size * 0.62), floor(f.size * 0.58)
    swatch(0, 0, big, t.tint)
    swatch(f.size - big, floor(f.size * 0.12), big, t.card)
    swatch(floor(f.size * 0.21), f.size - small, small, t.accent)
    self:paintParts(bb, x, y)
    self._painted = true
    if Press.isDown(self.panel, self) then insetTint(bb, x, top, self.width, self.box_h, u(6)) end
end

function PaletteCard:pressTarget()
    return self, rect(self.dimen.x, self.dimen.y + self.top, self.width, self.box_h)
end

function PaletteCard:onTapSelect()
    if self._painted then self.open() end
    return true
end

-- Eight quick-pick chips and "All 28".
local Chips = Block:extend{ enabled = true }

function Chips:init()
    local p = colors()
    self:setup(u(4) + u(35) + u(10))
    local size, gap = u(35), u(7)
    self.zones = {}
    for i, id in ipairs(Theme.quick) do
        local x = (i - 1) * (size + gap)
        self.zones[i] = { id = id, x = x, y = u(4), w = size, h = size,
            hit = { x = x - floor(gap / 2), y = 0, w = size + gap, h = self.height } }
    end
    local arrow = u(14)
    local label = TextWidget:new{ text = T(_("All %1"), #Theme.order), face = face(u(14)), fgcolor = p.muted }
    local label_w = label:getSize().w
    local left = self.width - arrow - u(2) - label_w
    self:add(label, left, u(4) + floor((size - label:getSize().h) / 2))
    self:add(icon("arrow", arrow, "soft"), self.width - arrow, u(4) + floor((size - arrow) / 2))
    local chips_end = #Theme.quick * (size + gap)
    local all_x = max(chips_end, left - u(10))
    self.all = { all = true, x = left - u(6), y = u(4), w = self.width - left + u(6), h = size,
        hit = { x = all_x, y = 0, w = self.width - all_x, h = self.height } }
    self.zones[#self.zones + 1] = self.all
end

function Chips:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local selected, level = Theme.get("palette"), Theme.get("intensity")
    for _, zone in ipairs(self.zones) do
        if zone.id then
            local t = Theme.tokens(zone.id, level)
            chip(bb, x + zone.x, y + zone.y, zone.w, t.tint, t.accent, zone.id == selected)
        end
    end
    self:paintParts(bb, x, y)
    fill(bb, x, y + self.height - max(1, u(1)), self.width, max(1, u(1)), colors().row_line)
    self._painted = true
    for _, zone in ipairs(self.zones) do
        if Press.isDown(self.panel, zone) then
            insetTint(bb, x + zone.x, y + zone.y, zone.w, zone.h, zone.all and u(4) or floor(zone.w / 2), 0)
        end
    end
end

function Chips:pressTarget(pos)
    local zone = self:zoneAt(pos, self.zones)
    if zone then return zone, self:zoneRegion(zone) end
end

function Chips:onTapSelect(_, ges)
    if not self._painted then return true end
    local zone = ges and ges.pos and self:zoneAt(ges.pos, self.zones)
    if not zone then return true end
    if zone.all then self.open() else self.pick(zone.id) end
    return true
end

-- The live preview: a mini rail, a normal row, a pressed row and a ✓ row.
local Specimen = Block:extend{ enabled = true }

function Specimen:init()
    local p = colors()
    local row_h, border = ut(41), max(1, u(1))
    self.top, self.box_h = u(2), 3 * row_h + 2 * border
    self:setup(self.top + self.box_h + u(6))
    self.rail_w = u(48)
    local glyph = u(17)
    local cell = floor((self.box_h - 2 * border - 2 * u(5)) / 3)
    self.cells = {}
    for i, entry in ipairs{ { "library", "rail" }, { "setting", "rail-active" }, { "ellipsis", "rail" } } do
        local cy = self.top + border + u(5) + (i - 1) * cell
        self.cells[i] = { y = cy, h = cell - u(2), active = i == 2 }
        self:add(icon(entry[1], glyph, entry[2]), floor((self.rail_w - glyph) / 2), cy + floor((cell - u(2) - glyph) / 2))
    end
    local left, pad = self.rail_w + u(10), u(10)
    local right = self.width - pad
    self.rows = {}
    local specs = {
        { glyph = "clock", text = _("Recently opened"), trailing = "arrow" },
        { glyph = "layers", text = _("Collections"), tag = _("· pressed"), trailing = "arrow", pressed = true },
        { text = "Bookerly", trailing = "check" },
    }
    for i, spec in ipairs(specs) do
        local ry = self.top + border + (i - 1) * row_h
        local zone = { x = self.rail_w, y = ry, w = self.width - self.rail_w - border, h = row_h, pressed = spec.pressed }
        self.rows[i] = zone
        local text_x = left
        if spec.glyph then
            self:add(icon(spec.glyph, glyph, "green"), left, ry + floor((row_h - glyph) / 2))
            text_x = left + glyph + u(10)
        end
        local name = TextWidget:new{ text = spec.text, face = face(u(14.5)), bold = MEDIUM, fgcolor = p.ink }
        local name_w = self:add(name, text_x, ry + floor((row_h - name:getSize().h) / 2)).w
        if spec.tag then
            local tag = TextWidget:new{ text = spec.tag, face = face(u(10.5)), fgcolor = p.muted }
            self:add(tag, text_x + name_w + u(5), ry + floor((row_h - tag:getSize().h) / 2))
        end
        if spec.trailing == "check" then
            self:add(icon("check", u(20), "check"), right - u(20), ry + floor((row_h - u(20)) / 2))
        else
            self:add(icon("arrow", u(14), "soft"), right - u(14), ry + floor((row_h - u(14)) / 2))
        end
    end
end

function Specimen:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = colors()
    local top, h, r, border = y + self.top, self.box_h, u(6), max(1, u(1))
    fillRound(bb, x, top, self.width, h, p.paper, r)
    -- The rail keeps the frame's rounded left corners.
    fillRound(bb, x, top, self.rail_w + r, h, p.rail, r)
    fill(bb, x + self.rail_w, top, r, h, p.paper)
    for _, cell in ipairs(self.cells) do
        if cell.active then
            fill(bb, x + border, y + cell.y, self.rail_w - border, cell.h, p.rail_active)
            fill(bb, x + border, y + cell.y, u(3), cell.h, p.mark)
        end
    end
    fill(bb, x + self.rail_w - border, top, border, h, p.rail_line)
    for i = 1, #self.rows - 1 do
        local row = self.rows[i]
        fill(bb, x + self.rail_w + u(10), y + row.y + row.h - border, self.width - self.rail_w - 2 * u(10), border,
            p.row_line)
    end
    self:paintParts(bb, x, y)
    for _, row in ipairs(self.rows) do
        if row.pressed or Press.isDown(self.panel, row) then
            Press.paint(bb, x + row.x, y + row.y, row.w, row.h)
        end
    end
    outline(bb, x, top, self.width, h, border, p.card_line, r)
    self._painted = true
end

function Specimen:pressTarget(pos)
    local zone = self:zoneAt(pos, self.rows)
    if zone and not zone.pressed then return zone, self:zoneRegion(zone) end
end

-- One palette family: its name and a grid of tiles, each painted with its own
-- tint, line and accent. The chosen tile has an accent border and a ✓ badge.
local Family = Block:extend{ enabled = true, columns = 4 }

function Family:init()
    local p = colors()
    local list = self.family.palettes
    local gap, tile_h = u(7), u(66)
    local rows = math.ceil(#list / self.columns)
    local label_h = u(32)
    self:setup(label_h + u(4) + rows * tile_h + (rows - 1) * gap + u(6))
    self:add(TextWidget:new{ text = self.family.name, face = face(u(12)), bold = true, fgcolor = p.green,
        max_width = self.width }, 0, u(13))
    local tile_w = floor((self.width - (self.columns - 1) * gap) / self.columns)
    self.zones = {}
    local level = Theme.get("intensity")
    for i, palette in ipairs(list) do
        local column, line = (i - 1) % self.columns, floor((i - 1) / self.columns)
        local zone = { id = palette.id, x = column * (tile_w + gap), y = label_h + u(4) + line * (tile_h + gap),
            w = tile_w, h = tile_h, tokens = Theme.tokens(palette.id, level) }
        self.zones[i] = zone
        local name = TextWidget:new{ text = palette.name, face = face(u(13)), bold = true, fgcolor = p.ink,
            max_width = tile_w - 2 * u(6) }
        self:add(name, zone.x + u(6), zone.y + tile_h - u(6) - name:getSize().h)
    end
end

function Family:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local selected = self.selected()
    local r = u(7)
    for _, zone in ipairs(self.zones) do
        local t = zone.tokens
        local zx, zy = x + zone.x, y + zone.y
        local accent = token(t.accent)
        fillRound(bb, zx, zy, zone.w, zone.h, token(t.tint), r)
        if zone.id == selected then
            outline(bb, zx, zy, zone.w, zone.h, max(2, u(2)), accent, r)
        else
            outline(bb, zx, zy, zone.w, zone.h, max(1, u(1)), token(t.card_line), r)
        end
        local dot = u(15)
        disc(bb, zx + u(6), zy + u(7), dot, accent)
        local bar_x = zx + u(6) + dot + u(3)
        local bar_end = zx + zone.w - u(6) - (zone.id == selected and u(19) or 0)
        if bar_end > bar_x then
            fillRound(bb, bar_x, zy + u(7) + floor((dot - u(3)) / 2), bar_end - bar_x, max(2, u(3)),
                token(Theme.rounded(Theme.mix(t.accent, t.tint, 0.15))), u(1))
        end
        if zone.id == selected then
            local badge = u(17)
            local bx, by = zx + zone.w - u(4) - badge, zy + u(4)
            disc(bb, bx, by, badge, accent)
            self.check = self.check or Theme.tintedIcon(icon_dir .. "ink/check.svg", u(12), Theme.WHITE)
            local size = self.check:getSize()
            self.check:paintTo(bb, bx + floor((badge - size.w) / 2), by + floor((badge - size.h) / 2))
        end
    end
    self:paintParts(bb, x, y)
    self._painted = true
    for _, zone in ipairs(self.zones) do
        if Press.isDown(self.panel, zone) then insetTint(bb, x + zone.x, y + zone.y, zone.w, zone.h, r, 0) end
    end
end

function Family:pressTarget(pos)
    local zone = self:zoneAt(pos, self.zones)
    if zone then return zone, self:zoneRegion(zone) end
end

function Family:onTapSelect(_, ges)
    if not self._painted then return true end
    local zone = ges and ges.pos and self:zoneAt(ges.pos, self.zones)
    if zone then self.pick(zone.id) end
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
    local t = Theme.tokens(Theme.get("palette"), self.level.id)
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
    if Press.isDown(self.panel, self) then Press.paint(bb, x, y, self.width, self.height) end
end

function Level:onTapSelect()
    if self._painted then self.pick(self.level.id) end
    return true
end

-- A panel row with a small caption under its label, and optional dots under a
-- stepper's value. Taps, holds, checks and steppers are the panel Row's own.
local CaptionRow = Row:extend{}

function CaptionRow:init()
    Row.init(self)
    local item = self.item
    local p = colors()
    local caption = item.kobo_caption
    if type(caption) == "function" then caption = caption() end
    if caption and caption ~= "" then
        local label = self.parts[#self.parts]
        local label_h = label.widget:getSize().h
        local widget = TextWidget:new{ text = caption, face = face(u(13)),
            fgcolor = self.enabled and p.muted or p.disabled, max_width = label.widget.width }
        local top = floor((self.height - label_h - widget:getSize().h) / 2)
        label.y = top
        self.parts[#self.parts + 1] = { widget = widget, x = label.x, y = top + label_h }
    end
    local dots = item.kobo_dots and item.kobo_dots()
    if dots then
        for _, part in ipairs(self.parts) do
            if part.widget.text == self.shown_value and part ~= self.parts[#self.parts] and part.widget.face then
                local size = part.widget:getSize()
                local dot, gap = max(3, u(6)), max(1, u(3))
                local total = dots.total * dot + (dots.total - 1) * gap
                part.y = floor((self.height - size.h - gap - dot) / 2)
                self.dots = { x = part.x + floor((size.w - total) / 2), y = part.y + size.h + gap, size = dot, gap = gap,
                    on = dots.on, total = dots.total }
                break
            end
        end
    end
end

function CaptionRow:paintTo(bb, x, y)
    local dots = self.dots
    if dots then
        local accent = token(Theme.resolved().accent)
        for i = 1, dots.total do
            local dx = x + dots.x + (i - 1) * (dots.size + dots.gap)
            disc(bb, dx, y + dots.y, dots.size, accent)
            if i > dots.on then disc(bb, dx + 1, y + dots.y + 1, dots.size - 2, colors().paper) end
        end
    end
    Row.paintTo(self, bb, x, y)
end

-- ── Rows ────────────────────────────────────────────────────────────────
-- Self-drawn blocks have no label of their own: the stock menu search skips them.
local function widget(build)
    return { kobo_widget = build, ignored_by_menu_search = true }
end

local function label(text)
    return widget(function(_panel, width) return Label:new{ width = width, text = text } end)
end

local function note(text)
    return widget(function(_panel, width) return Note:new{ width = width, text = text } end)
end

-- A panel row drawn with a caption (and stepper dots). `indent` aligns a row
-- without a glyph with the iconed rows around it.
local function captioned(item, caption, indent)
    item.kobo_caption = caption
    item.kobo_widget = function(panel, width)
        item.kobo_panel = panel
        return CaptionRow:new{ panel = panel, item = item, width = width, height = panel.row_h, indent = indent }
    end
    return item
end

local function radio(text, caption, checked, choose)
    return captioned({
        text = text, radio = true, checked_func = checked,
        callback = function(panel) choose(panel) end,
    }, caption, false)
end

local function checkbox(text, caption, checked, toggle)
    return captioned({
        text = text, kobo_icon = false, checked_func = checked,
        callback = function(panel) toggle(panel) end,
    }, caption, false)
end

local function switch(text, caption, name)
    return checkbox(text, caption, function() return Theme.get(name) end,
        function(panel) set(panel, name, not Theme.get(name), true) end)
end

-- ── Pages ───────────────────────────────────────────────────────────────
local function palettePage(title, selected, pick, lead)
    return page(title, function()
        local rows = {}
        for _, row in ipairs(lead or {}) do rows[#rows + 1] = row end
        for _, family in ipairs(Theme.families) do
            rows[#rows + 1] = widget(function(panel, width)
                return Family:new{ panel = panel, width = width, family = family, selected = selected,
                    pick = function(id) pick(panel, id) end }
            end)
        end
        -- R17: no standing note; the tiles show their tint, and the choice shows at once.
        return rows
    end)
end

local function intensityPage()
    return page(_("Intensity"), function()
        -- R17: one line that states what the screen can't show (how the tint reads on the device).
        local rows = { note(_("Stronger levels show more tint on color e-ink.")) }
        for _, level in ipairs(Theme.levels) do
            rows[#rows + 1] = widget(function(panel, width)
                return Level:new{ panel = panel, width = width, level = level,
                    selected = function() return Theme.get("intensity") end,
                    pick = function(id) set(panel, "intensity", id) end }
            end)
        end
        return rows
    end)
end

local function applyPage()
    return page(_("Where colors apply"), function()
        local rows = { label(_("Press highlight")) }
        for _, scope in ipairs(Theme.scopes) do
            rows[#rows + 1] = radio(scope.name, scope.desc, function() return Theme.get("press") == scope.id end,
                function(panel) set(panel, "press", scope.id, true) end)
        end
        rows[#rows + 1] = label(_("Accent color on"))
        for _, accent in ipairs(Theme.accents) do
            rows[#rows + 1] = checkbox(accent[2], nil, function() return Theme.get("accent")[accent[1]] end,
                function(panel)
                    if Theme.setAccent(accent[1], not Theme.get("accent")[accent[1]]) then sync(panel, false, true) end
                end)
        end
        rows[#rows + 1] = label(_("Soft surfaces"))
        rows[#rows + 1] = switch(_("Tint the selected tab and cards"), _("Off uses neutral paper grays"), "surfaces")
        return rows
    end)
end

local function extrasPage()
    return page(_("More color"), function()
        return {
            label(_("Backgrounds and bars")),
            switch(_("Tint menu and sheet backgrounds"), _("A soft wash of the palette instead of white"), "background"),
            switch(_("Color the top and bottom bars"), _("The status bar, Home's bottom bar and the reading footer"), "bars"),
            label(_("Library and reading")),
            switch(_("Shelves follow the palette"), _("Wood palettes keep the real wood"), "shelves"),
            switch(_("Highlights follow the palette"), _("New highlights only; saved ones keep their color"),
                "highlight"),
            label(_("E-ink")),
            switch(_("Contrast boost"), _("Darkens tinted text and icons slightly"), "contrast"),
        }
    end)
end

local function nightPaletteName()
    local id = Theme.get("night_palette")
    return id and Theme.palettes[id].name or _("Same as day")
end

local function nightPage(native)
    return page(_("Grayscale & night"), function()
        local rows = {
            label(_("Night mode")),
            radio(_("Invert like the page"), _("Pine icons turn rose, the sage press plum"),
                function() return not Theme.get("night_hues") end,
                function(panel) set(panel, "night_hues", false, true) end),
            radio(_("Keep palette hues"), _("Icons and presses keep their day colors"),
                function() return Theme.get("night_hues") end,
                function(panel) set(panel, "night_hues", true, true) end),
            captioned({
                text = _("Night palette"), kobo_icon = false, mandatory_func = nightPaletteName,
                sub_item_table_func = function()
                    return palettePage(_("Night palette"),
                        function() return Theme.get("night_palette") or nil end,
                        function(panel, id) set(panel, "night_palette", id) end,
                        { radio(_("Same as day"), _("One palette for day and night"),
                            function() return not Theme.get("night_palette") end,
                            function(panel) set(panel, "night_palette", false, true) end) })
                end,
            }, _("Used automatically in night mode"), false),
            label(_("Color rendering off")),
            note(_("Icons switch to ink and the press darkens by the intensity amount. Palettes still change the gray of the selected tab and cards slightly.")),
        }
        -- The native Color rendering switch (Settings › Screen), reachable from here too:
        -- this row forwards to the live item and holds no copy of its logic.
        local rendering = native and native("color_rendering")
        if rendering then
            rows[#rows + 1] = {
                text = _("Color rendering"), kobo_icon = false,
                checked_func = function()
                    if rendering.checked_func then return rendering.checked_func() end
                    return rendering.checked
                end,
                enabled_func = rendering.enabled_func,
                callback = function(panel)
                    local outside = showsOutside()
                    if rendering.callback then rendering.callback(panel) end
                    sync(panel, outside, true)
                end,
            }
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
    return Theme.level[Theme.get("intensity")].name
end

local function scopeName()
    for _, scope in ipairs(Theme.scopes) do
        if scope.id == Theme.get("press") then return scope.name end
    end
end

local function accentSummary()
    local on, accent = 0, Theme.get("accent")
    for _, entry in ipairs(Theme.accents) do
        if accent[entry[1]] then on = on + 1 end
    end
    if on == #Theme.accents then return _("Everywhere") end
    if on == 0 then return _("Off") end
    return T(_("%1 of %2"), on, #Theme.accents)
end

local function extrasSummary()
    local on = 0
    for _, name in ipairs{ "background", "bars", "shelves", "highlight", "contrast" } do
        if Theme.get(name) then on = on + 1 end
    end
    return on == 0 and _("Off") or T(_("%1 on"), on)
end

local function mainPage(native)
    return page(_("Theme & colors"), function()
        local palette_item = { text = _("Palette"), sub_item_table_func = function()
            return palettePage(_("Palette"), function() return Theme.get("palette") end,
                function(panel, id) set(panel, "palette", id) end)
        end }
        local function openPalettes(panel) panel:onMenuSelect(palette_item) end
        local intensity_item = { text = _("Intensity"), sub_item_table_func = intensityPage }
        local intensity
        intensity = captioned({
            text = _("Intensity"), kobo_icon = "droplet", keep_menu_open = true,
            callback = function(panel) panel:onMenuSelect(intensity_item) end,
            kobo_dots = function()
                return { on = Theme.level[Theme.get("intensity")].index, total = #Theme.levels }
            end,
            kobo_stepper = {
                value = levelName,
                widest = (function()
                    local widest = ""
                    for _, level in ipairs(Theme.levels) do
                        if #level.name > #widest then widest = level.name end
                    end
                    return widest
                end)(),
                step = function(direction)
                    local index = Theme.level[Theme.get("intensity")].index + (direction == "-" and -1 or 1)
                    local level = Theme.levels[index]
                    local panel = intensity.kobo_panel
                    if level then set(panel, "intensity", level.id) elseif panel then panel.refresh_row = nil end
                end,
            },
        }, _("Compare levels ›"), true)
        local rows = {
            widget(function(panel, width)
                return PaletteCard:new{ panel = panel, width = width, open = function() openPalettes(panel) end }
            end),
            label(_("Quick pick")),
            widget(function(panel, width)
                return Chips:new{ panel = panel, width = width, open = function() openPalettes(panel) end,
                    pick = function(id) set(panel, "palette", id) end }
            end),
            label(_("Preview")),
            widget(function(panel, width) return Specimen:new{ panel = panel, width = width } end),
            intensity,
            { text = _("Where colors apply"), kobo_icon = "tap", mandatory_func = scopeName,
                sub_item_table_func = applyPage },
            { text = _("Accent color"), kobo_icon = "brush", mandatory_func = accentSummary,
                sub_item_table_func = applyPage },
            { text = _("More color"), kobo_icon = "layers", mandatory_func = extrasSummary,
                sub_item_table_func = extrasPage },
            { text = _("Grayscale & night"), kobo_icon = "moon",
                mandatory_func = function() return Theme.get("night_hues") and _("Keep hues") or _("Invert") end,
                sub_item_table_func = function() return nightPage(native) end },
            { text = _("Battery style"), kobo_icon = "battery", mandatory_func = function() return batteryName("style") end,
                sub_item_table_func = function() return batteryPage("style", _("Battery style")) end },
            { text = _("Number contrast"), kobo_icon = "contrast",
                mandatory_func = function() return batteryName("contrast") end,
                enabled_func = function() return Theme.batteryGet("style") == "inside" end,
                help_text = _("Number contrast applies to the percentage inside the battery."),
                sub_item_table_func = function() return batteryPage("contrast", _("Number contrast")) end },
        }
        if not Theme.isDefault() then
            -- No caption (R17): the reset acts at once and the Undo names it.
            rows[#rows + 1] = {
                text = _("Restore the default look"), kobo_icon = "refresh", keep_menu_open = true,
                callback = function(panel)
                    local before = showsOutside()
                    local saved = Theme.snapshot()
                    if not Theme.reset() then return end
                    sync(panel, altersOutside(nil, before))
                    -- Reversible (U1): no question first, the shared Undo after.
                    local Undo = undo()
                    if Undo then
                        Undo.show{ text = _("Default look restored"), undo = function()
                            local was = showsOutside()
                            if Theme.restore(saved) then
                                sync(shown(panel), altersOutside(nil, was))
                                if not shown(panel) and altersOutside(nil, was) then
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
end

-- The Theme & colors row: its value is a swatch and the name of the palette
-- in use (the night palette in night mode, when one is chosen).
-- `native(id, label, glyph)` binds a live menu item (the Color rendering link).
function M.row(native)
    return {
        text = _("Theme & colors"), kobo_icon = "palette",
        mandatory_func = function() return Theme.palettes[Theme.activePalette()].name end,
        kobo_swatch = function(bb, x, y, size)
            local t = Theme.tokens(Theme.activePalette(), Theme.get("intensity"))
            chip(bb, x, y, size, t.tint, t.accent)
        end,
        sub_item_table_func = function() return mainPage(native) end,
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
