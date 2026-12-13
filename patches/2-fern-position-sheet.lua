--[[
Fern reading-position sheet (R73, "Verdict sheet", option 3).

When the Storyteller bookmark is on another page than the Kobo's, the
Storyteller Sync plugin asks which position to keep. Stock draws that as a
ButtonDialog ("Choose a reading position", Keep Kobo / Use Storyteller /
Decide later). With this patch loaded the plugin builds the same choice as a
low sheet just above the page number, with no title:

    (glyph) Storyteller is 6.5% ahead                    Decide later
            Kobo 41.3% → Storyteller 47.8%
    [ Stay at 41.3% ]  [■ Jump ahead to 47.8% ■]

- The headline says which side is further ahead and by how much, with that
  side's glyph (headphones for Storyteller, an e-reader for Kobo) in an
  accent disc. The line under it gives both positions, behind → ahead.
- The ahead side's button is filled in the accent, the other is outlined,
  the filled one on the right. Kobo is "Stay at …"; Storyteller is "Jump
  ahead to …" when it is ahead and "Go back to …" when it is behind.
- The side ahead is where Use Storyteller actually goes: the plugin's
  where() gives the page now and the page the jump lands on, resolved the
  way the jump resolves it (fragment, then chapter progression). The
  percentages only say by how much. When the landing page is unknown, is
  the page now, or disagrees with the percentages, no side is named:
  "Kobo 41.3% · Storyteller 47.8%" with the neutral buttons below.
- When both round to the same tenth: "Both at about 47.8%", no line under
  it, and both buttons outlined with the plugin's own labels (Keep Kobo,
  Use Storyteller). The neutral case above has the same layout.
- The verdict is read again each time the sheet paints, so a page turned
  by narration while it is open never leaves it stale.
- "Decide later" is quiet gray text in the top right corner, a 40-unit tall
  target. A tap outside, Back, Menu (Left on few-key devices) or a page
  button does what it did: the plugin's tap_close_callback (Decide later).
  Unlike stock it can't be dragged: it stays above the page number.

Presentation only. The plugin passes the dialog's own fields (buttons,
dismissable, tap_close_callback) plus the two locators; each button runs
its entry's callback, read at tap time as stock's ButtonTable does, so code
that wraps the entries after construction (2-fern-reading-sync.lua) keeps
working. The percentages are the plugin's own ("%.1f" of totalProgression),
and the difference is taken between those rounded values, so the headline
always matches the line under it.

Accent: the Fern palette accent pushed dark the way the Home progress marks
(R70, 2-fern-home-progress.lua) and the download badge do; #176343 without
the theme. Text and neutrals paint in the popup family's grays.

Refresh: "ui" on the sheet's box when shown, as the stock dialog; on close
the popup family's rule (KoboPopup.lua): a regional "flashui" over the
frame and its shadow when over reader text, so no ghost stays, and "ui" over
the panel, which repaints itself. No other refresh, except one: when a
page turned by narration changes the sheet's height, a "ui" over its old
and new area, merged with that page turn's own refresh.

The plugin keeps stock's dialog when this patch is absent, when
kobo_reader_sheets_off is set, when a position has no percentage or one
outside 0..1, or when its buttons are not the three it knows. Delete this
file to remove it.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local T = require("ffi/util").template
local Screen = Device.screen

local abs, floor, max, min, sqrt = math.abs, math.floor, math.max, math.min, math.sqrt
local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local M = {}

-- ── Colors: Fern tokens, with their values as fallbacks ─────────────────
M.FALLBACK_ACCENT = { 0x17, 0x63, 0x43 }
local FALLBACK = {
    ink = { 0x25, 0x2a, 0x24 }, muted = { 0x52, 0x58, 0x49 }, paper = { 0xff, 0xfd, 0xf6 },
    edge = { 0x31, 0x38, 0x2f }, shadow = { 0xc9, 0xcb, 0xc2 },
    pair = { 0xf6, 0xf6, 0xee }, pair_line = { 0x94, 0x93, 0x8b },
}
local WHITE = { 255, 255, 255 }

-- ── Sizes in units of the short side / 500 (2.528 px on the Kobo) ───────
-- Taken from the approved mock at 1264 x 1680. Positions are from the
-- sheet's top edge.
M.size = {
    margin = 16, max_width = 470, border = 1.5, radius = 11, shadow = 2, pad = 14,
    height = 126, height_equal = 111,
    headline = 18, headline_y = 23.5, headline_y_equal = 30,
    detail = 12, detail_y = 46, arrow = 13, arrow_gap = 4,
    disc = 25, disc_y = 30, disc_halo = 1.2, disc_gap = 8, disc_glyph = 14,
    later = 13, later_y = 24.5, later_target = 40, later_inset = 2.5,
    button = 40, button_y = 73, button_y_equal = 58, button_gap = 8, secondary = 0.44,
    label = 15, label_glyph = 15, label_gap = 6,
    above_footer = 10, no_footer = 16, unknown_footer = 53,
}

local function shortSide() return min(Screen:getWidth(), Screen:getHeight()) end
local function u(n) return floor(n * shortSide() / 500 + 0.5) end
M.u = u

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

local function luma(c) return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5) end

local function theme()
    local Theme = package.loaded.kobo_theme
    return type(Theme) == "table" and Theme or nil
end

function M.tokens()
    local Theme, r = theme(), nil
    if Theme and Theme.resolved then
        local ok, resolved = pcall(Theme.resolved)
        if ok and type(resolved) == "table" then r = resolved end
    end
    local out = {}
    for name, value in pairs(FALLBACK) do out[name] = r and type(r[name]) == "table" and r[name] or value end
    out.accent = r and type(r.accent) == "table" and r.accent or nil
    return out
end

-- The Home tile module, for its badge fill (as 2-fern-home-progress.lua).
local tile_module
local function tile()
    if tile_module == nil then
        tile_module = false
        local load = loadfile(patch_dir .. "storyteller-home/StorytellerHomeTile.lua")
        local ok, module = pcall(function() return load and load() end)
        if ok and type(module) == "table" and module.badgeFill then tile_module = module end
    end
    return tile_module or nil
end
M._setTile = function(module) tile_module = module end -- tests

-- The accent fill: the palette accent pushed dark (badge fill), else #176343.
function M.accentFill()
    local accent, t = M.tokens().accent, tile()
    if accent and t then
        local ok, fill = pcall(t.badgeFill, accent)
        if ok and type(fill) == "table" and #fill == 3 then return fill end
    end
    return M.FALLBACK_ACCENT
end

-- A color triple for a target: RGB32 on a color buffer, its gray otherwise.
function M.color(c, rgb)
    local Theme = theme()
    if Theme and Theme.color then
        local ok, value = pcall(Theme.color, c, rgb)
        if ok and value then return value end
    end
    if rgb then return Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF) end
    return Blitbuffer.Color8(luma(c))
end

local function gray(c) return Blitbuffer.Color8(luma(c)) end

-- ── The verdict ─────────────────────────────────────────────────────────
-- A position in tenths of a percent, rounded as the plugin shows it
-- ("%.1f%%"), and that text. nil without a number in 0..1.
function M.tenths(locator)
    local locations = type(locator) == "table" and locator.locations
    local part = type(locations) == "table" and locations.totalProgression
    if type(part) ~= "number" or not (part >= 0 and part <= 1) then return nil end
    local text = string.format("%.1f", part * 100)
    local value = tonumber(text)
    if not value then return nil end
    return floor(value * 10 + 0.5), text .. "%"
end

local function tenthsText(n)
    return string.format("%d.%d%%", floor(n / 10), n % 10)
end

-- Where Use Storyteller goes from the page now: "storyteller" (forward,
-- so Storyteller is ahead), "kobo" (back), nil when unknown or no move.
function M.direction(page, landing)
    if type(page) ~= "number" or type(landing) ~= "number" or landing == page then return nil end
    return landing > page and "storyteller" or "kobo"
end

-- Texts and sides for two positions in tenths and the jump's direction.
-- A side is named ahead only when the direction and the percentages agree.
function M.verdict(kobo, storyteller, direction)
    local k, s = tenthsText(kobo), tenthsText(storyteller)
    if kobo == storyteller then
        return {
            neutral = true,
            headline = T(_("Both at about %1"), k),
            kobo_label = _("Keep Kobo"), storyteller_label = _("Use Storyteller"),
        }
    end
    if direction ~= (storyteller > kobo and "storyteller" or "kobo") then
        return {
            neutral = true,
            headline = T(_("Kobo %1 · Storyteller %2"), k, s),
            kobo_label = _("Keep Kobo"), storyteller_label = _("Use Storyteller"),
        }
    end
    local diff = tenthsText(abs(storyteller - kobo))
    if storyteller > kobo then
        return {
            ahead = "storyteller",
            headline = T(_("Storyteller is %1 ahead"), diff),
            behind_text = T(_("Kobo %1"), k), ahead_text = T(_("Storyteller %1"), s),
            kobo_label = T(_("Stay at %1"), k), storyteller_label = T(_("Jump ahead to %1"), s),
        }
    end
    return {
        ahead = "kobo",
        headline = T(_("Kobo is %1 ahead"), diff),
        behind_text = T(_("Storyteller %1"), s), ahead_text = T(_("Kobo %1"), k),
        kobo_label = T(_("Stay at %1"), k), storyteller_label = T(_("Go back to %1"), s),
    }
end

-- The plugin's three entries, by their labels and the close id; nil if
-- the buttons are not those three.
function M.entries(buttons)
    if type(buttons) ~= "table" then return nil end
    local found, count = {}, 0
    for _i, row in ipairs(buttons) do
        if type(row) ~= "table" then return nil end
        for _j, entry in ipairs(row) do
            count = count + 1
            if type(entry) ~= "table" then return nil end
            if entry.text == _("Keep Kobo") then found.kobo = entry
            elseif entry.text == _("Use Storyteller") then found.storyteller = entry
            elseif entry.id == "close" then found.later = entry end
        end
    end
    if count ~= 3 or not (found.kobo and found.storyteller and found.later) then return nil end
    return found
end

-- ── Device glyphs, as alpha masks (24-unit grid, the mock's strokes) ────
local function segment(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    local ex, ey = px - (ax + t * dx), py - (ay + t * dy)
    return sqrt(ex * ex + ey * ey)
end

-- Signed distance to a rounded box (x0, y0)-(x1, y1) with radius r.
local function roundBox(px, py, x0, y0, x1, y1, r)
    local cx, cy, hx, hy = (x0 + x1) / 2, (y0 + y1) / 2, (x1 - x0) / 2 - r, (y1 - y0) / 2 - r
    local qx, qy = abs(px - cx) - hx, abs(py - cy) - hy
    local ox, oy = max(qx, 0), max(qy, 0)
    return sqrt(ox * ox + oy * oy) + min(max(qx, qy), 0) - r
end

M.GLYPHS = {
    kobo = function(px, py, sw)
        return min(abs(roundBox(px, py, 5, 2, 19, 22, 2.5)) - sw / 2,
            segment(px, py, 9.5, 18, 14.5, 18) - sw / 2,
            segment(px, py, 8.5, 7, 15.5, 7) - sw * 0.4,
            segment(px, py, 8.5, 11, 15.5, 11) - sw * 0.4)
    end,
    storyteller = function(px, py, sw)
        local band
        if py <= 12 then
            local dx, dy = px - 12, py - 12
            band = abs(sqrt(dx * dx + dy * dy) - 9) - sw / 2
        else
            band = min(segment(px, py, 3, 12, 3, 18), segment(px, py, 21, 12, 21, 18)) - sw / 2
        end
        return min(band, roundBox(px, py, 3, 13, 8, 21, 1.8), roundBox(px, py, 16, 13, 21, 21, 1.8))
    end,
    arrow = function(px, py, sw)
        return min(segment(px, py, 3, 12, 20, 12), segment(px, py, 14, 6.5, 20, 12),
            segment(px, py, 14, 17.5, 20, 12)) - sw / 2
    end,
}

local masks = {}
function M.glyphMask(kind, size)
    local key = kind .. "@" .. size
    if masks[key] then return masks[key] end
    local shape = M.GLYPHS[kind]
    local k = size / 24
    local sw = max(2.2 / k, 1.9)
    local mask = Blitbuffer.new(size, size, Blitbuffer.TYPE_BB8)
    mask:fill(Blitbuffer.Color8(0))
    for y = 0, size - 1 do
        for x = 0, size - 1 do
            local d = shape((x + 0.5) / k, (y + 0.5) / k, sw) * k
            local alpha = floor(max(0, min(1, 0.5 - d)) * 255 + 0.5)
            if alpha > 0 then mask:setPixel(x, y, Blitbuffer.Color8(alpha)) end
        end
    end
    masks[key] = mask
    return mask
end

local function paintGlyph(bb, kind, size, x, y, c, rgb)
    local mask = M.glyphMask(kind, size)
    if rgb and bb.colorblitFromRGB32 then
        local Theme = theme()
        local shown = Theme and Theme.display and select(2, pcall(Theme.display, c))
        if type(shown) ~= "table" then shown = c end
        bb:colorblitFromRGB32(mask, x, y, 0, 0, size, size, Blitbuffer.ColorRGB32(shown[1], shown[2], shown[3], 0xFF))
    else
        bb:colorblitFrom(mask, x, y, 0, 0, size, size, gray(c))
    end
end

-- ── Fonts ───────────────────────────────────────────────────────────────
local function face(px, file)
    local scale = Screen:scaleBySize(100) / 100
    local size = max(8, floor(px / scale + 0.5))
    return Font:getFace("noto/" .. file, size) or Font:getFace(file, size) or Font:getFace("cfont", size)
end

-- ── The sheet ───────────────────────────────────────────────────────────
local Sheet = InputContainer:extend{
    name = "fern_position_sheet",
    dismissable = true,
}
M.Sheet = Sheet

local function text(value, size, file, fgcolor, max_width)
    return TextWidget:new{ text = value, face = face(u(size), file), fgcolor = fgcolor, max_width = max_width }
end

-- Where the sheet's bottom sits: above the reader's footer (page number)
-- when it shows, near the bottom when it is hidden, else as in the mock.
local function bottomGap()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = type(ReaderUI) == "table" and ReaderUI.instance
    local view = type(ui) == "table" and ui.view
    if type(view) ~= "table" then return u(M.size.unknown_footer) end
    if view.footer_visible and view.footer and view.footer.getHeight then
        local ok, h = pcall(view.footer.getHeight, view.footer)
        if ok and type(h) == "number" then return h + u(M.size.above_footer) end
    end
    if view.footer_visible == false then return u(M.size.no_footer) end
    return u(M.size.unknown_footer)
end

function Sheet:freeTexts()
    for _i, widget in ipairs(self.texts or {}) do
        if widget.free then widget:free() end
    end
    self.texts = {}
end

-- Lay the sheet out for the current screen.
function Sheet:layout()
    self:freeTexts()
    local S, v = M.size, self.verdict
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    local L = {}
    L.border, L.radius, L.shadow = max(1, u(S.border)), u(S.radius), max(1, u(S.shadow))
    L.w = min(sw - 2 * u(S.margin), u(S.max_width))
    L.h = u(v.neutral and S.height_equal or S.height)
    L.x = floor((sw - L.w) / 2)
    L.y = sh - bottomGap() - L.shadow - L.h
    local inner_x = L.x + L.border + u(S.pad)
    local inner_w = L.w - 2 * (L.border + u(S.pad))
    local t = M.tokens()
    local ink, muted = gray(t.ink), gray(t.muted)

    -- Decide later: top right; its target runs to the frame's inner edge.
    local later = text(_("Decide later"), S.later, "NotoSans-Regular.ttf", muted)
    local later_size = later:getSize()
    local later_cy = L.y + u(S.later_y)
    L.later = { widget = later, x = inner_x + inner_w - u(S.later_inset) - later_size.w,
        y = later_cy - floor(later_size.h / 2) }
    local target_h = u(S.later_target)
    L.later_hit = Geom:new{ x = L.later.x - u(S.later_inset * 2), y = later_cy - floor(target_h / 2),
        w = L.x + L.w - L.border - (L.later.x - u(S.later_inset * 2)), h = target_h }

    -- Verdict: disc with the ahead side's glyph, headline, positions line.
    local text_x = inner_x
    if not v.neutral then
        local d = u(S.disc)
        L.disc = { x = inner_x, y = L.y + u(S.disc_y) - floor(d / 2), d = d, halo = max(1, u(S.disc_halo)),
            glyph = u(S.disc_glyph), kind = v.ahead }
        text_x = inner_x + d + u(S.disc_gap)
    end
    local headline_max = L.later_hit.x - u(S.disc_gap) - text_x
    local headline = text(v.headline, S.headline, "NotoSerif-Bold.ttf", ink, headline_max)
    local hs = headline:getSize()
    local headline_cy = L.y + u(v.neutral and S.headline_y_equal or S.headline_y)
    L.headline = { widget = headline, x = text_x, y = headline_cy - floor(hs.h / 2) }
    if not v.neutral then
        local detail_cy = L.y + u(S.detail_y)
        local room = inner_x + inner_w - text_x
        local behind = text(v.behind_text, S.detail, "NotoSans-Regular.ttf", muted, floor(room * 0.45))
        local ahead = text(v.ahead_text, S.detail, "NotoSans-Bold.ttf", ink, floor(room * 0.45))
        local bs, as, arrow = behind:getSize(), ahead:getSize(), u(S.arrow)
        L.detail = { { widget = behind, x = text_x, y = detail_cy - floor(bs.h / 2) } }
        L.arrow = { size = arrow, x = text_x + bs.w + u(S.arrow_gap), y = detail_cy - floor(arrow / 2) }
        L.detail[2] = { widget = ahead, x = L.arrow.x + arrow + u(S.arrow_gap), y = detail_cy - floor(as.h / 2) }
        self.texts[#self.texts + 1] = behind
        self.texts[#self.texts + 1] = ahead
    end

    -- Buttons: behind (outlined) left, ahead (filled) right; neutral: both
    -- outlined, Kobo left, half and half.
    local by, bh, gap = L.y + u(v.neutral and S.button_y_equal or S.button_y), u(S.button), u(S.button_gap)
    local left_w = v.neutral and floor((inner_w - gap) / 2) or floor((inner_w - gap) * S.secondary)
    local left_side = (v.neutral or v.ahead == "storyteller") and "kobo" or "storyteller"
    local right_side = left_side == "kobo" and "storyteller" or "kobo"
    L.buttons = {}
    for i, side in ipairs({ left_side, right_side }) do
        local primary = not v.neutral and side == v.ahead
        local x = i == 1 and inner_x or inner_x + left_w + gap
        local w = i == 1 and left_w or inner_w - left_w - gap
        local glyph, glyph_gap = u(S.label_glyph), u(S.label_gap)
        local label = text(v[side .. "_label"], S.label, primary and "NotoSans-Bold.ttf" or "NotoSans-Regular.ttf",
            primary and Blitbuffer.COLOR_WHITE or ink, max(1, w - glyph - glyph_gap - 2 * u(S.label_gap)))
        local ls = label:getSize()
        local start = x + floor((w - (glyph + glyph_gap + ls.w)) / 2)
        L.buttons[i] = {
            side = side, primary = primary, entry = self.entries[side],
            box = Geom:new{ x = x, y = by, w = w, h = bh },
            glyph = { kind = side, size = glyph, x = start, y = by + floor((bh - glyph) / 2) },
            label = { widget = label, x = start + glyph + glyph_gap, y = by + floor((bh - ls.h) / 2) },
        }
        self.texts[#self.texts + 1] = label
    end
    self.texts[#self.texts + 1] = later
    self.texts[#self.texts + 1] = headline
    self.geom = L
    self.dimen = self:bounds()
    -- Taps anywhere: on the sheet's targets, or outside it to close.
    self.ges_events = self.ges_events or {}
    self.ges_events.TapSheet = { GestureRange:new{ ges = "tap", range = Geom:new{ x = 0, y = 0, w = sw, h = sh } } }
end

-- The verdict from the positions now: the plugin's where() gives the page,
-- the page Use Storyteller lands on and the Kobo position (narration can
-- turn the page while the sheet is open). Without it no side is named.
function Sheet:readVerdict()
    local page, landing, kobo_locator
    if type(self.where) == "function" then
        local ok, now, target, locator = pcall(self.where)
        if ok then
            page, landing, kobo_locator = now, target, locator
        else
            logger.warn("Fern position sheet: positions:", now)
        end
    end
    self.kobo_tenths = M.tenths(kobo_locator) or self.kobo_tenths
    return M.verdict(self.kobo_tenths, self.storyteller_tenths, M.direction(page, landing))
end

local function verdictKey(v)
    return table.concat({ v.headline, v.kobo_label, v.storyteller_label, v.ahead or "",
        v.behind_text or "", v.ahead_text or "" }, "\n")
end

-- Read the verdict again; lay out again if it changed. Returns the area
-- the sheet covered before when its size changed, else nil.
function Sheet:update()
    local v = self:readVerdict()
    if self.verdict and verdictKey(v) == verdictKey(self.verdict) then return nil end
    local before = self.geom and self:bounds()
    self.verdict = v
    if not self.geom then return nil end
    self:layout()
    local after = self:bounds()
    if before.x ~= after.x or before.y ~= after.y or before.w ~= after.w or before.h ~= after.h then
        return before
    end
end

function Sheet:init()
    self.texts = {}
    self:update()
    self:layout()
    self.key_events = self.key_events or {}
    if self.dismissable and Device:hasKeys() then
        -- Back plus Menu (Left on few-key devices) as stock; the page
        -- buttons as Fern's shared dialogs bind them.
        local group = Device.input and Device.input.group or {}
        local back = {}
        for _i, key in ipairs(group.Back or {}) do back[#back + 1] = key end
        back[#back + 1] = Device.hasFewKeys and Device:hasFewKeys() and "Left" or "Menu"
        local close = { { back } }
        if group.PgFwd then close[#close + 1] = { group.PgFwd } end
        if group.PgBack then close[#close + 1] = { group.PgBack } end
        self.key_events.Close = close
    end
end

-- The painted area: the frame and the offset shadow below it.
function Sheet:bounds()
    local L = self.geom
    return Geom:new{ x = L.x, y = L.y, w = L.w, h = L.h + L.shadow }
end

-- What a tap at pos hits: a button's entry, "outside", or nil (the sheet).
function Sheet:hitAt(pos)
    local L = self.geom
    for _i, button in ipairs(L.buttons) do
        if button.box:contains(pos) then return button.entry end
    end
    if L.later_hit:contains(pos) then return self.entries.later end
    if Geom:new{ x = L.x, y = L.y, w = L.w, h = L.h }:contains(pos) then return nil end
    return "outside"
end

function Sheet:onTapSheet(_, ges)
    local pos = ges and ges.pos
    if not pos then return true end
    local hit = self:hitAt(pos)
    if hit == "outside" then
        if self.dismissable then return self:onClose() end
    elseif hit and hit.callback then
        -- Read at tap time, as stock's ButtonTable does.
        hit.callback()
    end
    return true
end

function Sheet:onClose()
    if self.tap_close_callback then self.tap_close_callback() end
    UIManager:close(self)
    return true
end

function Sheet:onShow()
    UIManager:setDirty(self, "ui", self:bounds())
    return true
end

-- A rotation lays the sheet out again; the screen repaints in full.
function Sheet:onSetDimensions()
    self:update()
    self:layout()
end

function Sheet:onCloseWidget()
    local flash = true
    local rules = package.loaded.kobo_popup_rules
    if type(rules) == "table" and rules.overReader then
        local ok, over = pcall(rules.overReader)
        if ok then flash = over and true or false end
    end
    UIManager:setDirty(nil, flash and "flashui" or "ui", self.painted or self:bounds())
    self.painted = nil
    self:freeTexts()
end

-- A rounded fill in a color triple: through the RGB32 painter on a color
-- target (the plain one flattens its middle to gray), its gray otherwise.
local function fillRound(bb, x, y, w, h, c, r, rgb)
    if rgb and bb.paintRoundedRectRGB32 then
        return bb:paintRoundedRectRGB32(x, y, w, h, M.color(c, true), r)
    end
    return bb:paintRoundedRect(x, y, w, h, M.color(c, false), r)
end

local function paintPair(bb, box, t)
    local Popup = package.loaded.kobo_popup
    if type(Popup) == "table" and Popup.pairBox then
        local ok = pcall(Popup.pairBox, bb, box.x, box.y, box.w, box.h)
        if ok then return end
    end
    local border, r = max(1, u(1)), max(0, min(u(5), floor(min(box.w, box.h) / 2) - 1))
    bb:paintRoundedRect(box.x, box.y, box.w, box.h, Blitbuffer.Color8(min(luma(t.pair_line), 0x88)), r)
    bb:paintRoundedRect(box.x + border, box.y + border, box.w - 2 * border, box.h - 2 * border, gray(t.pair),
        max(0, r - border))
end

function Sheet:paintTo(bb, x, y)
    -- Narration may have turned the page: name the side ahead from where
    -- the reader is now. A page turn repaints the screen in full; should
    -- the sheet change size, its old area is refreshed with it too.
    local before = self:update()
    if before then UIManager:setDirty(nil, "ui", before:combine(self:bounds())) end
    local L, t = self.geom, M.tokens()
    -- Color on a color buffer with color rendering on; grays otherwise.
    local rgb = bb.getType and bb:getType() == Blitbuffer.TYPE_BBRGB32
        and not (Screen.isColorEnabled and not Screen:isColorEnabled())
    local ox, oy = x or 0, y or 0
    local fx, fy = ox + L.x, oy + L.y
    -- Shadow, outline, paper.
    bb:paintRoundedRect(fx, fy + L.shadow, L.w, L.h, gray(t.shadow), L.radius)
    bb:paintRoundedRect(fx, fy, L.w, L.h, gray(t.edge), L.radius)
    fillRound(bb, fx + L.border, fy + L.border, L.w - 2 * L.border, L.h - 2 * L.border, t.paper,
        max(0, L.radius - L.border), rgb)
    local accent = M.accentFill()
    -- The ahead side's disc: white halo, 1 px dark rim, accent fill.
    local disc = L.disc
    if disc then
        local dx, dy, d, halo = ox + disc.x, oy + disc.y, disc.d, disc.halo
        bb:paintRoundedRect(dx - halo, dy - halo, d + 2 * halo, d + 2 * halo, Blitbuffer.COLOR_WHITE,
            floor((d + 2 * halo) / 2))
        bb:paintRoundedRect(dx - 1, dy - 1, d + 2, d + 2, Blitbuffer.COLOR_BLACK, floor((d + 2) / 2))
        fillRound(bb, dx, dy, d, d, accent, floor(d / 2), rgb)
        local g = disc.glyph
        paintGlyph(bb, disc.kind, g, dx + floor((d - g) / 2), dy + floor((d - g) / 2), WHITE, rgb)
    end
    local function place(item) item.widget:paintTo(bb, ox + item.x, oy + item.y) end
    place(L.headline)
    for _i, item in ipairs(L.detail or {}) do place(item) end
    if L.arrow then paintGlyph(bb, "arrow", L.arrow.size, ox + L.arrow.x, oy + L.arrow.y, t.muted, rgb) end
    place(L.later)
    for _i, button in ipairs(L.buttons) do
        local box = Geom:new{ x = ox + button.box.x, y = oy + button.box.y, w = button.box.w, h = button.box.h }
        if button.primary then
            fillRound(bb, box.x, box.y, box.w, box.h, accent, u(5), rgb)
        else
            paintPair(bb, box, t)
        end
        local g = button.glyph
        paintGlyph(bb, g.kind, g.size, ox + g.x, oy + g.y, button.primary and WHITE or t.ink, rgb)
        place(button.label)
    end
    self.painted = Geom:new{ x = fx, y = fy, w = L.w, h = L.h + L.shadow }
end

-- ── The factory the plugin calls (as it calls ButtonDialog:new) ─────────
function M.build(spec)
    if disabled() then return nil end
    local kobo = M.tenths(spec.kobo_locator)
    local storyteller = M.tenths(spec.storyteller_locator)
    if not (kobo and storyteller) then return nil end
    local entries = M.entries(spec.buttons)
    if not entries then return nil end
    -- A copy, so a failed build leaves the spec as the plugin gave it.
    local o = {}
    for key, value in pairs(spec) do o[key] = value end
    o.entries, o.kobo_tenths, o.storyteller_tenths = entries, kobo, storyteller
    return Sheet:new(o)
end

function M:new(spec)
    local ok, sheet = pcall(M.build, spec)
    if ok and sheet then return sheet end
    if not ok then logger.warn("Fern position sheet: stock dialog kept:", sheet) end
    return require("ui/widget/buttondialog"):new(spec)
end

package.loaded.fern_position_sheet = M
return M
