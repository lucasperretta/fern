--[[
Floating action sheet for the approved Kobo redesign ("Context menus").

A presentation layer only: every row carries the native handler, enabled
state and hold callback it was given. The sheet never decides what an action
does and does not close itself when a row runs, exactly like a stock
ButtonDialog: the native handler owns closing. Rows that open a subpage
(`page`) navigate inside the sheet, with Back in the header.

API (also published as package.loaded.kobo_action_sheet):

    local Sheet = dofile(patch_dir .. "KoboActionSheet.lua")
    local sheet = Sheet:new{
        -- root page fields (see Page below)
        title = "Selected passage", icon = "mark", quote = "…", rows = { … },
        anchor = function(sheet) return { y = 900, h = 40 }, true end, -- optional
        limits_func = function(top, bottom) return top, bottom end, -- optional
        tap_close_callback = function() end,  -- outside tap, ×, Back key
        close_callback = function() end,      -- after any close
        name = "kobo_selection_sheet",
    }
    UIManager:show(sheet)        -- regional "ui" refresh of the sheet only
    sheet:push(page) / sheet:back() / sheet:refresh() / sheet:onClose()
    sheet:reanchor(moved)        -- after the anchored text moved (page repainted);
                                 -- moved: "start" or "end", the end of the text
                                 -- that was adjusted, if one was
    sheet:getContentSize()       -- for stock-style anchor functions

Page = { title, icon, quote | quote_func, quote_lines = 3, quote_min_lines, intro,
         pairs = { {a, b}, … }, rows = { … }, on_leave = function(reason) end }
         on_leave runs when Back pops the page ("back") or the reader dismisses
         the sheet with ×, an outside tap or the Back key ("dismiss").
         quote_min_lines: how far the quote may shrink when the page does not
         fit beside the text (0 drops it); unset, the quote never shrinks.
         quote_style = "body": the quote is body text to read (a definition,
         a note), in the book's regular serif and ink, without quote marks.
Row  = { text | text_func, icon (kobo-menu-icons name), native_icon (stock
         resources icon name, as ButtonDialog's `icon`), enabled | enabled_func,
         checked_func (appends ✓ like Button), callback, hold_callback,
         allow_hold_when_disabled, page (Page or function -> Page), arrow, id }
Disabled rows draw muted/<icon>-off.svg (#999); add that variant for new glyphs.

Like ButtonDialog the sheet is not modal: a window a row opens (dictionary,
translation, View HTML) stacks above it and takes the gestures first.
Pair buttons take { text | text_func, enabled | enabled_func, callback, hold_callback,
         swatch = {r, g, b} (a color chip) | sample = "lighten" | "underscore" | "strikeout" | "invert" }.

`anchor` returns a Geom-like band { x?, y, w?, h?, pad? } to keep clear (the
selected text; `pad` is the spacing included at each end of it) and an
optional prefers_pop_down flag. The first page goes on the preferred side when
it fits, else on the other side, and subpages keep that side, so the edge next
to the text never moves. A page that fits on neither side first shortens its
quote (quote_min_lines). A page that then misses fitting by a few pixels is
still shown whole: it takes them from the screen margin (down to the frame's
shadow) and then from the band's `pad`. Otherwise its rows are paged on the
roomier side with a footer; the header with Back and × always stays visible.
When fewer than three rows would fit there, the whole page goes to a screen
edge instead, between `limits_func` (default: an 8 unit screen margin), unless
that would hide more than half of the text while two or more rows per page do
fit beside it. The edge is the roomier side, or the one that leaves the end of
the text named by `reanchor(moved)` in view. With no anchor the sheet keeps
the edge that was next to the text, or opens at the bottom of the screen when
it has no position yet. It is never centered.
]]
local BB = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local IconWidget = require("ui/widget/iconwidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Press = dofile(directory .. "KoboPressFeedback.lua")
Press.zone = "sheet"
-- Paper and the glyph accent come from the shared theme (Settings › Theme & colors).
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")
local icon_dir = directory .. "kobo-menu-icons/"

local Sheet = InputContainer:extend{
    name = "kobo_action_sheet",
    -- Stock ButtonDialog uses a regional flashing refresh when it closes so the
    -- page underneath comes back without ghosting. Opening and page changes
    -- stay regional "ui".
    close_refresh = "flashui",
}

-- ── Units, color and type ────────────────────────────────────────────────
-- Design units are CSS pixels of the approved 500 px wide context preview.
local function rect(x, y, w, h)
    return Geom:new{ x = x, y = y, w = w, h = h }
end

local function u(n)
    return math.floor(n * math.min(Screen:getWidth(), Screen:getHeight()) / 500 + 0.5)
end
Sheet.u = u

local rgb = false
local function color(r, g, b)
    if rgb then return BB.ColorRGB32(r, g, b, 0xFF) end
    return BB.Color8(math.floor(0.299 * r + 0.587 * g + 0.114 * b + 0.5))
end

local function fill(bb, x, y, w, h, c)
    if rgb then bb:paintRectRGB32(x, y, w, h, c) else bb:paintRect(x, y, w, h, c) end
end

local function fillRound(bb, x, y, w, h, c, r)
    if rgb then bb:paintRoundedRectRGB32(x, y, w, h, c, r) else bb:paintRoundedRect(x, y, w, h, c, r) end
end

local function outline(bb, x, y, w, h, bw, c, r)
    if rgb then bb:paintBorderRGB32(x, y, w, h, bw, c, r) else bb:paintBorder(x, y, w, h, bw, c, r) end
end

-- The menu panel palette (KoboMenuPanel.lua) with the context preview's lines.
-- Paper and green are theme tokens; their defaults are the constants below.
function Sheet.palette()
    rgb = Screen.isColorEnabled and Screen:isColorEnabled() and true or false
    local t = Theme.resolved()
    local function token(c)
        if rgb then c = Theme.display(c) end
        return color(c[1], c[2], c[3])
    end
    return {
        paper = token(t.paper),         -- #FFFDF6
        -- The fixed neutrals are the theme's shared tokens (KoboTheme), the
        -- same ones the panel and the popups read.
        ink = token(t.ink),             -- #252A24
        green = token(t.icon),          -- #3C6252
        muted = token(t.muted),         -- #525849
        quote = token(t.quote or { 0x4C, 0x4B, 0x47 }), -- #4C4B47
        disabled = token(t.disabled),   -- #999999
        edge = token(t.edge),           -- #31382F, shared by every sheet
        shadow = token(t.shadow),       -- #C9CBC2
        head_line = token(t.head_line), -- #8E9486
        row_line = token(t.row_line),   -- #C7CABD
        pair = token(t.pair),           -- #F6F6EE
        pair_line = token(t.pair_line), -- #94938B
    }
end

-- Bundled serif files live in fonts/noto/: naming the path avoids Font's
-- font-list scan on the first use of each size. Fall back to a search by
-- file name, then the UI font, should a build move them.
local function face(px, file)
    local font_scale = Screen:scaleBySize(100) / 100
    local size = math.max(8, math.floor(px / font_scale + 0.5))
    if not file then return Font:getFace("cfont", size) end
    return Font:getFace("noto/" .. file, size) or Font:getFace(file, size) or Font:getFace("cfont", size)
end

-- tone: "green", "ink", "muted" or "off" (disabled, #999). Green glyphs take
-- the palette accent: painted from the ink glyph unless the generated green
-- set is that exact color.
local function icon(name, size, tone)
    tone = tone or "green"
    if tone == "green" then
        local set, tint = Theme.iconTone("green")
        if tint then
            -- Without color the glyph takes the accent's gray.
            if not rgb then local l = Theme.luma(tint); tint = { l, l, l } end
            return Theme.tintedIcon(icon_dir .. "ink/" .. name .. ".svg", size, tint)
        end
        tone = set
    end
    local file = tone == "off" and (icon_dir .. "muted/" .. name .. "-off.svg")
        or (icon_dir .. tone .. "/" .. name .. ".svg")
    return IconWidget:new{ file = file, width = size, height = size, alpha = true }
end
-- For Fern frames built around stock widgets (the footnote sheet).
-- (Not `icon` or `face`: a sheet reads its root page's `icon` from itself.)
Sheet.fontFace, Sheet.glyphWidget = face, icon

local function evaluate(spec)
    local text = spec.text
    if spec.text_func then text = spec.text_func() end
    -- Stock Button appends its checkmark to the label.
    if spec.checked_func and spec.checked_func() then text = (text or "") .. "  \u{2713}" end
    local enabled = spec.enabled
    if spec.enabled_func then enabled = spec.enabled_func() end
    return text or "", enabled ~= false
end

-- ── Construction ────────────────────────────────────────────────────────
function Sheet:init()
    local w, h = Screen:getWidth(), Screen:getHeight()
    self.dimen = rect(0, 0, w, h)
    self.ges_events = {
        TapSheet = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldSheet = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
        -- One exit rule (OW3, U3): a page press turns the sheet's row pages
        -- when it has them, else closes it like ×, never trapping the keys.
        local group = Device.input.group
        if group.PgFwd and group.PgBack then
            self.key_events.PageNext = { { group.PgFwd } }
            self.key_events.PagePrev = { { group.PgBack } }
        end
    end
    self.stack = { {
        title = self.title, icon = self.icon, quote = self.quote, quote_func = self.quote_func,
        quote_lines = self.quote_lines, quote_min_lines = self.quote_min_lines, intro = self.intro,
        pairs = self.pairs, rows = self.rows,
        on_leave = self.on_leave,
    } }
    self:layout()
    Press.attach(self, self, function(sheet, pos)
        if not sheet.visible or not sheet._painted or not pos then return end
        local target = sheet:targetAt(pos)
        if target and ((target.enabled and target.run) or sheet.canHold(target)) then
            return target, target.screen:copy()
        end
    end)
end

function Sheet:page()
    return self.stack[#self.stack]
end

function Sheet:free_parts()
    for _, part in ipairs(self.parts or {}) do
        if part.widget then part.widget:free() end
    end
    self.parts = nil
end

-- Lay out the current page and place the frame (see the placement rules in
-- the header). The page is measured whole, and with its quote shortened only
-- when the whole page does not fit.
function Sheet:layout()
    Press.cancel(self)
    self:free_parts()
    local built
    self._sizes = {}
    local function size(compact)
        if not self._sizes[compact] then
            self:free_parts()
            self._sizes[compact] = self:build(nil, compact)
            built = compact
        end
        return self._sizes[compact]
    end
    size(false)
    local state = self:anchorState()
    local plan = self:plan(size, state, self.side)
    if plan.range or plan.compact ~= built then
        self:free_parts()
        self:build(plan.range, plan.compact)
    end
    if plan.range then self:page()._row_page = plan.range.index end
    self.side = self.side or plan.keep or plan.side
    self._anchor, self._plan = state, plan
    self.frame_x, self.frame_y = self:place(plan, state, self.frame_h)
    -- The frame as placed: what a sheet that loses its anchor holds on to,
    -- with the side of the text it actually sits on (a page may sit on the
    -- other side from the one the sheet keeps).
    local placed_side = self.side
    if plan.mode == "beside" then
        placed_side = plan.side
    elseif plan.mode == "keep" then
        placed_side = self.placed and self.placed.side or self.side
    elseif state.band then
        local band = state.band
        placed_side = self.frame_y + self.frame_h / 2 < band.y + band.h / 2 and "above" or "below"
    end
    self.placed = { x = self.frame_x, y = self.frame_y, h = self.frame_h, side = placed_side }
    for _, target in ipairs(self.targets) do
        local r, t = target.rect, target.tint
        target.screen = rect(self.frame_x + r.x, self.frame_y + r.y, r.w, r.h)
        target.tint_screen = rect(self.frame_x + t.x, self.frame_y + t.y, t.w, t.h)
    end
end

-- Build the parts of the current page (rows first..last, with a pager
-- footer when `range` is given; the quote at its shortest when `compact`).
-- Returns the frame height, the fixed height above the rows, each row's
-- height, the height below them and whether the page has a quote.
function Sheet:build(range, compact)
    local p = Sheet.palette()
    self.p = p
    local page = self:page()
    local sw = Screen:getWidth()
    local width = math.min(math.floor(sw * 0.85 + 0.5), u(425), sw - 2 * u(8))
    local border = math.max(1, u(1.5))
    local parts, targets = {}, {}
    local function add(widget, x, y)
        parts[#parts + 1] = { widget = widget, x = x, y = y }
        return widget:getSize()
    end
    local function line(x, y, w, h, c)
        parts[#parts + 1] = { line = true, x = x, y = y, w = w, h = h, color = c }
    end

    -- Header: Back (subpages) or topic glyph, serif title, ×.
    local head_pad = u(14)
    local button = u(36)
    local title_x = border + head_pad
    local title_w = width - 2 * border - 2 * head_pad - button - u(10)
    local lead
    if #self.stack > 1 then
        lead = { kind = "back", glyph = "back", tone = "ink" } -- the panel's Back arrow (←)
    elseif page.icon then
        lead = { kind = "topic", glyph = page.icon, tone = "green" }
    end
    if lead then
        title_x = title_x + u(21) + u(10)
        title_w = title_w - u(21) - u(10)
    end
    local title = TextBoxWidget:new{
        text = page.title or "", face = face(u(21), "NotoSerif-Bold.ttf"), width = title_w,
        fgcolor = p.ink, bgcolor = p.paper, line_height = 0.1,
        height = 2 * math.floor(u(21) * 1.25), height_adjust = true, height_overflow_show_ellipsis = true,
    }
    local title_h = title:getSize().h
    local head_h = math.max(u(52), title_h + u(24))
    local y0 = border
    add(title, title_x, y0 + math.floor((head_h - title_h) / 2))
    if lead then
        local g = add(icon(lead.glyph, u(21), lead.tone), border + head_pad, y0 + math.floor((head_h - u(21)) / 2))
        if lead.kind == "back" then
            -- The press shows as the panel's rounded button chip around the
            -- glyph; the hit area stays the whole lead.
            local gx, gy = border + head_pad, y0 + math.floor((head_h - u(21)) / 2)
            targets[#targets + 1] = { rect = rect(border, y0, head_pad + g.w + u(10), head_h), enabled = true,
                run = function() self:back() end, id = "back", round = u(5),
                chip = rect(gx - u(5), gy - math.floor((u(32) - u(21)) / 2), u(21) + u(10), u(32)) }
        end
    end
    local close_x = width - border - head_pad - button + u(8)
    local cx, cy = close_x + math.floor((button - u(19)) / 2), y0 + math.floor((head_h - u(19)) / 2)
    add(icon("x", u(19), "ink"), cx, cy)
    targets[#targets + 1] = { rect = rect(close_x - u(6), y0, width - border - close_x + u(6), head_h),
        enabled = true, run = function() self:onClose() end, id = "close", round = u(5),
        chip = rect(cx - u(5), cy - math.floor((u(32) - u(19)) / 2), u(19) + u(10), u(32)) }
    local y = y0 + head_h
    line(border, y, width - 2 * border, math.max(1, u(1)), p.head_line)
    y = y + math.max(1, u(1))

    -- Body.
    local pad = u(12)
    local body_x, body_w = border + pad, width - 2 * border - 2 * pad
    y = y + u(3)
    local quote_text = page.quote
    if page.quote_func then quote_text = page.quote_func() end
    local has_quote = quote_text ~= nil and quote_text ~= ""
    local lines = page.quote_lines or 3
    if compact and page.quote_min_lines then lines = math.min(lines, page.quote_min_lines) end
    if has_quote and lines > 0 then
        local size = u(15)
        local body = page.quote_style == "body"
        local quote = TextBoxWidget:new{
            text = body and quote_text or ("\u{201C}" .. quote_text .. "\u{201D}"),
            face = face(size, body and "NotoSerif-Regular.ttf" or "NotoSerif-Italic.ttf"),
            width = body_w, fgcolor = body and p.ink or p.quote, bgcolor = p.paper, line_height = 0.35,
            height = lines * math.floor(size * 1.5), height_adjust = true, height_overflow_show_ellipsis = true,
        }
        y = y + u(10)
        y = y + add(quote, body_x, y).h + u(10)
    end
    if page.intro and page.intro ~= "" then
        local intro = TextBoxWidget:new{ text = page.intro, face = face(u(14)), width = body_w,
            fgcolor = p.muted, bgcolor = p.paper, line_height = 0.3 }
        y = y + u(8)
        y = y + add(intro, body_x, y).h + u(8)
    end
    for _, pair in ipairs(page.pairs or {}) do
        y = y + u(7)
        local gap = u(8)
        local bw = math.floor((body_w - gap) / 2)
        local bh = u(40)
        for i, spec in ipairs(pair) do
            local text, enabled = evaluate(spec)
            local bx = body_x + (i - 1) * (bw + gap)
            -- An optional `swatch` ({r, g, b}, day space) paints a small
            -- rounded chip of that color before the label (CR4: a color
            -- choice shows its color, the word stays the cue without color).
            -- An optional `sample` (a highlight style: "lighten",
            -- "underscore", "strikeout" or "invert") paints the same chip as
            -- a sample of that style (R-S2).
            local SAMPLES = { lighten = true, underscore = true, strikeout = true, invert = true }
            local sample = not spec.swatch and SAMPLES[spec.sample] and spec.sample or nil
            local chip = (spec.swatch or sample) and u(14) or 0
            local chip_gap = (spec.swatch or sample) and u(6) or 0
            local label = TextWidget:new{ text = text, face = face(u(15)),
                max_width = bw - u(8) - chip - chip_gap, fgcolor = enabled and p.ink or p.disabled }
            local ls = label:getSize()
            parts[#parts + 1] = { box = true, x = bx, y = y, w = bw, h = bh }
            local lx = bx + math.floor((bw - ls.w - chip - chip_gap) / 2)
            if spec.swatch then
                local c = spec.swatch
                if rgb then c = Theme.display(c) end
                parts[#parts + 1] = { swatch = color(c[1], c[2], c[3]), edge = p.pair_line,
                    x = lx, y = y + math.floor((bh - chip) / 2), w = chip, h = chip, r = u(3) }
                lx = lx + chip + chip_gap
            elseif sample then
                local cy = y + math.floor((bh - chip) / 2)
                local mark = math.max(1, u(2))
                local fills = { lighten = color(0xCC, 0xCC, 0xCC), invert = p.ink }
                parts[#parts + 1] = { swatch = fills[sample] or p.paper, edge = p.pair_line,
                    x = lx, y = cy, w = chip, h = chip, r = u(3) }
                if sample == "underscore" then
                    line(lx + u(3), cy + chip - u(3) - mark, chip - 2 * u(3), mark, p.ink)
                elseif sample == "strikeout" then
                    line(lx + u(3), cy + math.floor((chip - mark) / 2), chip - 2 * u(3), mark, p.ink)
                end
                lx = lx + chip + chip_gap
            end
            add(label, lx, y + math.floor((bh - ls.h) / 2))
            targets[#targets + 1] = { rect = rect(bx, y, bw, bh), enabled = enabled, round = u(5),
                run = spec.callback, hold = spec.hold_callback, hold_disabled = spec.allow_hold_when_disabled,
                id = spec.id or text }
        end
        y = y + bh + u(7)
    end

    local rows = page.rows or {}
    local fixed, heights = y, {}
    local first, last = range and range.first or 1, range and range.last or #rows
    -- Rows without a glyph keep the text edge of the iconed rows beside them.
    local icon_column = false
    for i = first, last do
        if rows[i] and (rows[i].icon or rows[i].native_icon) then icon_column = true; break end
    end
    for i = first, last do
        local spec = rows[i]
        local text, enabled = evaluate(spec)
        local tone = enabled and "green" or "off"
        local gap = u(10)
        local x = body_x + u(2)
        local right = body_x + body_w - u(2)
        local has_page = spec.page ~= nil
        local arrow = has_page or spec.arrow
        if arrow then right = right - u(17) - u(6) end
        -- The row's current value, right-aligned before the › (the panel's
        -- trailing value: Style "Lighten", Color "Yellow"), muted, at most a
        -- third of the row.
        local value = spec.value_func and spec.value_func() or spec.value
        local value_widget
        if value ~= nil and value ~= "" then
            value_widget = TextWidget:new{ text = tostring(value), face = face(u(14)),
                fgcolor = enabled and p.muted or p.disabled, max_width = math.floor(body_w / 3) }
            right = right - value_widget:getSize().w - u(8)
        end
        local glyph = spec.icon and icon(spec.icon, u(18), tone)
        if not glyph and spec.native_icon then
            glyph = IconWidget:new{ icon = spec.native_icon, width = u(18), height = u(18),
                alpha = true, dim = not enabled }
        end
        local text_x = x + ((glyph or icon_column) and (u(18) + gap) or 0)
        local label = TextBoxWidget:new{
            text = text, face = face(u(15)), width = math.max(u(40), right - text_x),
            fgcolor = enabled and p.ink or p.disabled, bgcolor = p.paper, line_height = 0.2,
            height = 2 * math.floor(u(15) * 1.45), height_adjust = true, height_overflow_show_ellipsis = true,
        }
        local lh = label:getSize().h
        local row_h = math.max(u(42), lh + u(16))
        if glyph then add(glyph, x, y + math.floor((row_h - u(18)) / 2)) end
        add(label, text_x, y + math.floor((row_h - lh) / 2))
        if value_widget then
            add(value_widget, right + u(8), y + math.floor((row_h - value_widget:getSize().h) / 2))
        end
        if arrow then
            add(icon("arrow", u(17), "muted"), body_x + body_w - u(2) - u(17), y + math.floor((row_h - u(17)) / 2))
        end
        local run = spec.callback
        if has_page then
            run = function()
                local sub = spec.page
                if type(sub) == "function" then sub = sub() end
                if sub then self:push(sub) end
            end
        end
        targets[#targets + 1] = { rect = rect(body_x, y, body_w, row_h), enabled = enabled,
            run = run, hold = spec.hold_callback, hold_disabled = spec.allow_hold_when_disabled,
            id = spec.id or text, row = i }
        heights[#heights + 1] = row_h
        y = y + row_h
        if i < last then line(body_x, y - math.max(1, u(1)), body_w, math.max(1, u(1)), p.row_line) end
    end
    if range then
        -- Pager: the panel's and the picker's ← N / M →: the count centered,
        -- 18-unit arrows in 44-unit slots 40 units either side of the center,
        -- both always shown; paging wraps at either end, as on the panel.
        -- Each arrow's target runs from its row end to the count, so it is
        -- wider than the old thirds and a tap on the count does nothing.
        local lw = math.max(1, u(1))
        line(body_x, y, body_w, lw, p.head_line)
        y = y + lw
        local fh = u(44)
        local count = range.count
        local status = TextWidget:new{ text = ("%d / %d"):format(range.index, count),
            face = face(u(14)), fgcolor = p.muted }
        local ss = status:getSize()
        local cx = body_x + math.floor(body_w / 2)
        local sx = cx - math.floor(ss.w / 2)
        add(status, sx, y + math.floor((fh - ss.h) / 2))
        local glyph, area = u(18), u(44)
        local gy = y + math.floor((fh - glyph) / 2)
        local function go(step)
            return function() page._row_page = (range.index - 1 + step) % count + 1; self:relayout() end
        end
        for _, spec in ipairs({
                { "back", cx - area - u(40), "prev_rows", body_x, sx - body_x, -1 },
                { "skip", cx + u(40), "next_rows", sx + ss.w, body_x + body_w - sx - ss.w, 1 } }) do
            local ax = spec[2]
            add(icon(spec[1], glyph, "ink"), ax + math.floor((area - glyph) / 2), gy)
            targets[#targets + 1] = { rect = rect(spec[4], y, spec[5], fh), enabled = true, id = spec[3],
                run = go(spec[6]), round = u(4),
                -- The panel's 28 × 32 rounded button chip around the glyph.
                chip = rect(ax + math.floor((area - u(28)) / 2), y + math.floor((fh - u(32)) / 2), u(28), u(32)) }
        end
        y = y + fh
    end
    local rows_end = y
    y = y + u(7) + border

    -- Press tint stays inside the rounded frame (the header targets touch it).
    local inset = border + math.ceil(u(11) * (1 - 1 / math.sqrt(2))) + 1
    for _, target in ipairs(targets) do
        local r = target.chip or target.rect
        local x0, y0t = math.max(r.x, inset), math.max(r.y, inset)
        local x1, y1t = math.min(r.x + r.w, width - inset), math.min(r.y + r.h, y - inset)
        target.tint = rect(x0, y0t, math.max(0, x1 - x0), math.max(0, y1t - y0t))
    end

    self.parts, self.targets = parts, targets
    self.frame_w, self.frame_h, self.border = width, y, border
    return { h = y, fixed = fixed, heights = heights, tail = y - rows_end, quote = has_quote }
end

function Sheet:getContentSize()
    return rect(self.frame_x or 0, self.frame_y or 0, self.frame_w, self.frame_h)
end

-- ── Placement ───────────────────────────────────────────────────────────
function Sheet:limits(margin)
    margin = margin or u(8)
    local top, bottom = margin, Screen:getHeight() - margin
    if self.limits_func then top, bottom = self.limits_func(top, bottom) end
    return top, bottom
end

-- The anchor as it is now: the band of text to keep clear and the limits.
-- The tight limits are what a page that misses fitting beside the text by a
-- few pixels may use: the frame and its shadow stay on the screen.
function Sheet:anchorState()
    local top, bottom = self:limits()
    local tight_top, tight_bottom = self:limits(u(2))
    local band, pop_down = self.anchor, nil
    if type(band) == "function" then band, pop_down = band(self) end
    if band and not band.y then band = nil end
    return { band = band and { x = band.x, y = band.y, h = band.h or 0, pad = band.pad or 0 },
        pop_down = pop_down and true or false, top = top, bottom = bottom,
        tight_top = math.min(top, tight_top), tight_bottom = math.max(bottom, tight_bottom) }
end

local function sameAnchor(a, b)
    if not (a and b) or a.top ~= b.top or a.bottom ~= b.bottom then return false end
    local p, q = a.band, b.band
    if not (p and q) then return p == q end
    return p.x == q.x and p.y == q.y and p.h == q.h and p.pad == q.pad and a.pop_down == b.pop_down
end

-- Height free on each side of the band: inside the limits, and `tight`, with
-- the few pixels a page may take from the screen margin and then from the
-- band's own spacing (above the text, less the shadow under the frame).
local function rooms(state)
    local band = state.band
    local room = { below = state.bottom - (band.y + band.h), above = band.y - state.top }
    local tight = {
        below = room.below + (state.tight_bottom - state.bottom) + band.pad,
        above = room.above + (state.top - state.tight_top) + math.max(0, band.pad - u(2)),
    }
    return room, tight
end

-- Rows shown beside the text are never paged below this many per page; to
-- stay clear of text a screen-edge sheet would mostly hide, not below
-- MIN_ROWS_CLEAR.
local MIN_ROWS = 3
local MIN_ROWS_CLEAR = 2

-- The fewest rows on any page of `breaks` but the last.
local function fewestRows(breaks)
    local fewest = math.huge
    for i = 2, #breaks do fewest = math.min(fewest, breaks[i] - breaks[i - 1]) end
    return fewest
end

-- Greedy pages over the measured row heights for a frame `room` tall. Returns
-- the first row of each page (at least one row each) and whether every page
-- fits the room, or nil when the page has too few rows to split.
local function pageBreaks(info, room)
    if #info.heights < 2 then return end
    local footer = u(44) + math.max(1, u(1))
    local avail = room - info.fixed - info.tail - footer
    local breaks, used, tallest = { 1 }, 0, 0
    for i, rh in ipairs(info.heights) do
        if used > 0 and used + rh > avail then
            breaks[#breaks + 1] = i
            used = 0
        end
        used = used + rh
        tallest = math.max(tallest, rh)
    end
    if #breaks > 1 then return breaks, tallest <= avail end
end

-- Decide how the current page is shown: beside the text or at a screen edge,
-- with its whole quote or the shortest one, and which rows. `size(compact)`
-- returns the measurements of the page (Sheet:build); `kept` is the side the
-- sheet already uses. Changes nothing.
function Sheet:plan(size, state, kept)
    local page = self:page()
    local function ranged(plan, breaks)
        if breaks then
            local index = math.max(1, math.min(page._row_page or 1, #breaks))
            plan.range = { first = breaks[index], last = (breaks[index + 1] or (#size(plan.compact).heights + 1)) - 1,
                index = index, count = #breaks }
        end
        return plan
    end
    local full = size(false)
    local band = state.band
    local screen = state.bottom - state.top
    if not band then
        -- Nothing to stay beside: stay put, or start at the bottom of the screen.
        local plan = { mode = self.placed and "keep" or "screen", edge = "bottom", compact = false }
        return ranged(plan, full.h > screen and pageBreaks(full, screen) or nil)
    end
    local room, tight = rooms(state)
    local roomier = room.below >= room.above and "below" or "above"
    local order = { kept }
    if not kept then
        order = state.pop_down and { "below", "above" } or { "above", "below" }
    end
    local can_compact = full.quote and page.quote_min_lines ~= nil
    -- 1. The whole page beside the text, then the same with a shorter quote.
    for _, compact in ipairs(can_compact and { false, true } or { false }) do
        local info = size(compact)
        for _, side in ipairs(order) do
            if info.h <= room[side] then return { mode = "beside", side = side, compact = compact } end
        end
    end
    -- 2. The page at its shortest misses by a few pixels: it takes them from
    --    the screen margin and the band's spacing rather than be paged.
    local info = size(can_compact)
    for _, side in ipairs(order) do
        if info.h <= tight[side] then return { mode = "beside", side = side, compact = can_compact, tight = true } end
    end
    -- 3. Pages of rows beside the text, while each still shows enough rows.
    local side = kept or roomier
    local breaks, fits = pageBreaks(info, room[side])
    if breaks and fits and breaks[2] - 1 >= MIN_ROWS then
        return ranged({ mode = "beside", side = side, compact = can_compact }, breaks)
    end
    -- 4. The whole page: beside the text on the other side when that keeps
    --    it clear, else at a screen edge, which covers part of the text
    --    rather than leave a page of one or two rows.
    local other = side == "below" and "above" or "below"
    if info.h <= tight[other] then
        return { mode = "beside", side = other, keep = side, compact = can_compact, tight = info.h > room[other] }
    end
    local h = math.min(info.h, screen)
    local band_end = band.y + band.h
    -- The roomier side's edge covers the far end of the text. After a
    -- boundary move (reanchor) the end that moved stays in view instead,
    -- when the opposite edge leaves it uncovered.
    local edge = roomier == "below" and "bottom" or "top"
    if page._moved == "end" and band_end - (state.top + h) > band.pad then
        edge = "top"
    elseif page._moved == "start" and (state.bottom - h) - band.y > band.pad then
        edge = "bottom"
    end
    local top = edge == "bottom" and state.bottom - h or state.top
    local hidden = math.min(top + h, band_end) - math.max(top, band.y)
    if breaks and fits and 2 * hidden > band.h and fewestRows(breaks) >= MIN_ROWS_CLEAR then
        -- That would hide most of the text: two rows a page beside it are
        -- the lesser evil. One row a page is not.
        return ranged({ mode = "beside", side = side, compact = can_compact }, breaks)
    end
    local plan = { mode = "screen", side = side, edge = edge, compact = can_compact }
    return ranged(plan, info.h > screen and pageBreaks(info, screen) or nil)
end

-- Two plans that show the same quote and the same rows.
local function sameParts(a, b)
    local p, q = a.range, b.range
    if (p == nil) ~= (q == nil) or a.compact ~= b.compact then return false end
    return not p or (p.first == q.first and p.last == q.last and p.count == q.count)
end

-- Top-left corner of a frame h tall under `plan`.
function Sheet:place(plan, state, h)
    local sw = Screen:getWidth()
    local w = self.frame_w
    local band = state.band
    local left = math.floor((sw - w) / 2)
    if band and band.x then left = math.max(0, math.min(band.x, sw - w)) end
    local top
    local lo, hi = state.top, state.bottom
    if plan.mode == "beside" then
        top = plan.side == "below" and band.y + band.h or band.y - h
        if plan.tight then lo, hi = state.tight_top, state.tight_bottom end
    elseif plan.mode == "keep" then
        -- The anchor is gone: the edge that was next to the text stays where
        -- it is, so a page that changed size (its whole quote is back) grows
        -- away from that place, not over it.
        local was = self.placed
        left = was.x
        top = (was.side or self.side) == "above" and was.y + was.h - h or was.y
    elseif plan.edge == "top" then
        top = state.top
    else
        top = state.bottom - h
    end
    return left, math.max(lo, math.min(top, hi - h))
end

-- The anchored text may have moved (Adjust selection); `moved` names the end
-- of it that was adjusted ("start" or "end"). Nothing happens while the text
-- has not moved, or while the sheet would stay exactly where it is; otherwise
-- the sheet keeps its side while the page as shown still fits there, and
-- chooses again when it does not. A sheet at a screen edge goes to the edge
-- that leaves the adjusted end in view.
function Sheet:reanchor(moved)
    if self.closing or not self.visible then return end
    local state = self:anchorState()
    local page = self:page()
    local turned = moved ~= nil and moved ~= page._moved
    if moved then page._moved = moved end
    if sameAnchor(state, self._anchor) and not (turned and self._plan.mode == "screen") then return end
    local kept, band = self.side, state.band
    if kept and band then
        local room, tight = rooms(state)
        if self.frame_h > (self._plan.tight and tight or room)[kept] then kept = nil end
    end
    local measured = true
    local plan = self:plan(function(compact)
        if not self._sizes[compact] then measured = false end
        return self._sizes[compact] or self._sizes[false]
    end, state, kept)
    if measured and sameParts(plan, self._plan) then
        local left, top = self:place(plan, state, self.frame_h)
        if left == self.frame_x and top == self.frame_y then
            self._anchor, self._plan = state, plan
            self.side = kept or plan.keep or plan.side
            return
        end
    end
    self.side = kept
    self:relayout()
end

function Sheet:bounds()
    -- The offset shadow is part of the painted area.
    return rect(self.frame_x, self.frame_y, self.frame_w, self.frame_h + u(2))
end

-- ── Painting ────────────────────────────────────────────────────────────
-- The rounded press (KoboPressFeedback.paintRounded).
local tintRounded = Press.paintRounded
-- Shared with the Playback speed sheet and the Choose headphones dialog (the plugin's sheets).
Sheet.tintRounded = tintRounded

-- The sheet's frame (shadow, paper, edge) for a Fern frame built around stock
-- widgets; returns the palette.
function Sheet.paintFrame(bb, x, y, w, h)
    local p = Sheet.palette()
    local radius = u(11)
    fillRound(bb, x, y + u(2), w, h, p.shadow, radius)
    fillRound(bb, x, y, w, h, p.paper, radius)
    outline(bb, x, y, w, h, math.max(1, u(1.5)), p.edge, radius)
    return p
end

function Sheet:paintTo(bb, x, y)
    local p = self.p
    local fx, fy, w, h = self.frame_x + x, self.frame_y + y, self.frame_w, self.frame_h
    local radius = u(11)
    fillRound(bb, fx, fy + u(2), w, h, p.shadow, radius)
    fillRound(bb, fx, fy, w, h, p.paper, radius)
    outline(bb, fx, fy, w, h, self.border, p.edge, radius)
    for _, part in ipairs(self.parts) do
        if part.swatch then
            fillRound(bb, fx + part.x, fy + part.y, part.w, part.h, part.swatch, part.r)
            outline(bb, fx + part.x, fy + part.y, part.w, part.h, math.max(1, u(1)), part.edge, part.r)
        elseif part.line then
            fill(bb, fx + part.x, fy + part.y, part.w, part.h, part.color)
        elseif part.box then
            fillRound(bb, fx + part.x, fy + part.y, part.w, part.h, p.pair, u(5))
            outline(bb, fx + part.x, fy + part.y, part.w, part.h, math.max(1, u(1)), p.pair_line, u(5))
        else
            part.widget:paintTo(bb, fx + part.x, fy + part.y)
        end
    end
    for _, target in ipairs(self.targets) do
        if Press.isDown(self, target) then
            local r = target.tint_screen
            if target.round then
                tintRounded(bb, r.x + x, r.y + y, r.w, r.h, target.round)
            else
                Press.paint(bb, r.x + x, r.y + y, r.w, r.h)
            end
        end
    end
    self._painted = true
    self.painted = self:bounds()
end

-- ── Input ───────────────────────────────────────────────────────────────
function Sheet:targetAt(pos)
    for _, target in ipairs(self.targets or {}) do
        if target.screen and target.screen:contains(pos) then return target end
    end
end

-- Stock Button: a hold runs when enabled, or when allow_hold_when_disabled.
function Sheet.canHold(target)
    return target.hold ~= nil and (target.enabled or target.hold_disabled) or false
end

-- ButtonDialog:onTapClose: any tap is consumed; outside the frame it closes.
function Sheet:onTapSheet(_, ges)
    if not self.visible then return true end
    if not self:bounds():contains(ges.pos) then
        return self:onClose()
    end
    local target = self:targetAt(ges.pos)
    if target and target.enabled and target.run then target.run() end
    return true
end

function Sheet:onHoldSheet(_, ges)
    if not self.visible then return true end
    -- Like ButtonDialog, a hold outside the frame is not consumed.
    if not self:bounds():contains(ges.pos) then return false end
    local target = self:targetAt(ges.pos)
    if target and Sheet.canHold(target) then target.hold() end
    return true
end

-- ── Navigation and refresh ──────────────────────────────────────────────
function Sheet:relayout()
    if self.closing then return end
    local old = self.visible and self.painted
    self:layout()
    if not self.visible then return end
    local new = self:bounds()
    if old and not new:contains(old) then
        UIManager:setDirty("all", "ui", old:combine(new))
    else
        UIManager:setDirty(self, "ui", new)
    end
end

function Sheet:push(page)
    self.stack[#self.stack + 1] = page
    self:relayout()
end

function Sheet:back()
    if #self.stack > 1 then
        local page = table.remove(self.stack)
        page._moved = nil
        if page.on_leave then page.on_leave("back") end
        self:relayout()
    end
    return true
end

-- Re-evaluate labels and enabled states (text_func/enabled_func).
function Sheet:refresh()
    self:relayout()
end

function Sheet:onShow()
    self.visible = true
    UIManager:setDirty(self, "ui", self:bounds())
end

-- Page buttons: the row pages first (paged containers page), then close.
function Sheet:pageKey(step)
    if not self.visible then return true end
    local range = self._plan and self._plan.range
    if range and range.count and range.count > 1 then
        local page = self:page()
        page._row_page = (range.index - 1 + step) % range.count + 1
        self:relayout()
        return true
    end
    return self:onClose()
end
function Sheet:onPageNext() return self:pageKey(1) end
function Sheet:onPagePrev() return self:pageKey(-1) end

-- Outside tap, ×, Back key: like ButtonDialog:onClose.
function Sheet:onClose()
    if self.closing then return true end
    for i = #self.stack, 1, -1 do
        local page = self.stack[i]
        if page.on_leave then page.on_leave("dismiss") end
    end
    if self.tap_close_callback then self.tap_close_callback() end
    if self.visible then UIManager:close(self) end
    return true
end

function Sheet:onCloseWidget()
    self.closing = true
    Press.cancel(self)
    local region = self.painted or self:bounds()
    self.visible = false
    UIManager:setDirty(nil, self.close_refresh, region)
    self.painted = nil
    if self.close_callback then self.close_callback() end
    self:free_parts()
end

function Sheet:onSetDimensions()
    return self:onClose()
end

package.loaded.kobo_action_sheet = Sheet
return Sheet
