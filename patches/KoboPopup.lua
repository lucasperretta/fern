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
local has_hardcover, hardcoverCover = pcall(dofile, directory .. "FernHardcoverCover.lua")
local Press = dofile(directory .. "KoboPressFeedback.lua")
Press.zone = "popup" -- the theme's "Where colors apply" (the Home sheets extend this popup)
local Popup = Focus:extend{ modal = true, covers_header = true }
local Control = Input:extend{}

-- The shared scroll bar (FernScrollBar.lua): the theme's colors, and the
-- bar on the frame's side edge. Without it, stock's bar and place.
local function scrollBars()
    local module = package.loaded.fern_scroll_bar
    if not module then
        local ok, loaded = pcall(dofile, directory .. "FernScrollBar.lua")
        module = ok and loaded or nil
    end
    return type(module) == "table" and type(module.edge) == "function" and module or nil
end
Popup.scrollBars = scrollBars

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
    elseif self.callback then
        -- A control shown as current (a filled status button) may have no
        -- action: the tap does nothing instead of failing.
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
    if Press.isDown(self.owner, self) then
        local chip = self.chip
        if chip then
            -- × and Back press as the reader sheets' chip around the glyph;
            -- the hit area stays the whole control.
            local w, h = math.min(chip.w, self.width), math.min(chip.h, self.height)
            Press.paintRounded(bb, x + math.floor((self.width - w) / 2), y + math.floor((self.height - h) / 2),
                w, h, chip.r)
        else
            Press.paintFrame(bb, self[1], x, y)
        end
    end
end

function Popup:u(units)
    return round(units * self.scale)
end

function Popup:text(text, size, width, bold, color)
    local face = Font:getFace("cfont", math.max(8, round(self:u(size) / self.font_scale)))
    return Text:new{ text = text, face = face, max_width = width, bold = bold, fgcolor = color }
end

function Popup:box(text, size, width, bold, color, lines, face)
    face = face or Font:getFace("cfont", math.max(8, round(self:u(size) / self.font_scale)))
    return Box:new{ text = text, face = face, width = width, bold = bold, fgcolor = color, line_height = 0.12,
        height = lines and lines * round(1.12 * face.size), height_adjust = lines ~= nil,
        height_overflow_show_ellipsis = lines ~= nil }
end

function Popup:icon(name, size)
    return Icon:new{ file = directory .. "kobo-popup-icons/" .. name .. ".svg", width = self:u(size),
        height = self:u(size), alpha = true }
end

-- Row rules stay COLOR_GRAY; the header rule takes the sheets' head_line
-- token in its gray (popups paint gray: white fill, stock painters), which
-- is a step darker than COLOR_GRAY, never lighter.
local function tokenGray(name, fallback)
    local Theme = package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
    local ok, t = pcall(function() return Theme and Theme.resolved() end)
    local c = ok and type(t) == "table" and t[name]
    if type(c) ~= "table" then return fallback end
    return BB.Color8(math.floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5))
end
Popup.tokenGray = tokenGray

-- A control outline never gets lighter than the COLOR_DARK_GRAY it had (CR3):
-- the token's gray or that, whichever is darker.
local function darker(c)
    return (c.a or 0xFF) < BB.COLOR_DARK_GRAY.a and c or BB.COLOR_DARK_GRAY
end

-- The popup family's frame (CS1), in one place for the status popups, the
-- Undo and the shared stock dialogs: the sheets' edge and soft offset
-- shadow, the popup's radius (8 at base 420), and a white fill. Popups
-- paint gray, so these painters use the gray forms of the theme tokens.
-- `owner` has u() at base 420.
--
-- Default to the sheets' outline (the edge token, 1.5 units at base 500).
-- The render harness can still compare it with the previous outline.
Popup.OUTLINE = "sheet"
local function outline()
    local shared = package.loaded.kobo_popup
    return (type(shared) == "table" and shared.OUTLINE) or Popup.OUTLINE
end
function Popup.frameStyle(owner)
    local m = math.min(Screen:getWidth(), Screen:getHeight())
    local radius = owner and owner:u(8) or round(8 * m / 420)
    local border, edge = math.max(1, round(2 * m / 420)), BB.COLOR_BLACK
    if outline() == "sheet" then
        border, edge = math.max(1, round(1.5 * m / 500)), tokenGray("edge", BB.COLOR_BLACK)
    end
    return {
        border = border, radius = radius,
        offset = math.max(1, round(2 * m / 500)),
        edge = edge, color = tokenGray("shadow", BB.COLOR_LIGHT_GRAY),
        fill = BB.COLOR_WHITE,
    }
end

-- The family's shadow under a frame at (x, y, w, h), for frames painted by
-- someone else (the shared stock dialogs): the frame's radius, offset down
-- by the style's offset. Paint it before the frame.
function Popup.paintShadow(bb, x, y, w, h, style)
    style = style or Popup.frameStyle()
    bb:paintRoundedRect(x, y + style.offset, w, h, style.color, style.radius)
end

-- ── One chrome for every Fern window (CS2) ───────────────────────────────
-- The close glyph, the popup family's header and the list pager, defined
-- once here and used by the status popups, the reader sheets' metrics, the
-- stock title bars and the stock Menu pager (2-fern-consistency-chrome.lua),
-- and by any other area through package.loaded.kobo_popup:
--
--   Popup.closeMetrics()        -> { name, file, glyph, inset, hit_w, hit_h, chip }
--       glyph: the × size (19 units at base 500, the reader sheets' ×);
--       inset: the glyph's center from the window's inner right edge;
--       hit_w × hit_h: the target, never under 9 mm (the target is the
--       whole header height when that is taller); chip: the press shape.
--   Popup.closeButton{ callback, show_parent, height, hold_callback }
--       -> a stock IconButton drawing the Fern × at those metrics, flush
--          right: put it as the last item of a title row that ends at the
--          window's inner right edge. No press flash (allow_flash = false).
--   Popup.headerMetrics()       -> { face, title_face, size, pad, min_h, rule, rule_h, close }
--       the family's header: title left in the UI sans bold (size px), pad
--       from the inner left edge, at least min_h tall, × right, then a rule
--       of `rule` (the head_line gray) rule_h tall. title_face is the same
--       size in the sans's bold face, for widgets that take no bold flag.
--   Popup.styleTitleBar(titlebar, "before" | "after")
--       a stock TitleBar with a × (close_callback or right_icon "close"),
--       or any that isn't full screen (a dialog's title), takes the header;
--       a left button mirrors the ×: call "before" its init and "after" it.
--   Popup.pagerMetrics()        -> { glyph, gap, prev, next, size }
--       the one pager, "← n / m →": the count in muted UI sans (size px),
--       the back and skip arrows (glyph px) `gap` px either side of it;
--       a single page shows no pager.
--   Popup.styleMenuPager(menu)  restyles a stock Menu's (or KeyValuePage's)
--       page footer as the pager (first/last page move to a hold on ← and →;
--       tap the count to go to a page, as stock); its Back (⮌) becomes ‹.
--   Popup.quietPager(menu, fn, ...) runs stock's page-info update without
--       building its "Page n of m" label (the pager draws the count).
--   Popup.pagerText(page, pages) -> "n / m", or "" for a single page.
--   Popup.rowRule()             -> { color, h }: the one rule between rows
--       of popups, stock lists and the file browser (COLOR_GRAY, half a
--       unit at base 420, never under 1 px; CR3: never lighter or thinner).
--       Popup.rowRuleColor() is its color alone.
--   Popup.pairBox(bb, x, y, w, h) paints the secondary button's box (pair
--       line and fill, the sheets' corner) for widgets with their own buttons.
--
-- Glyph names: "fern.close", "fern.prev" and "fern.next" work wherever a
-- stock widget takes an icon name (IconWidget, IconButton, Button).
local function shortSide() return math.min(Screen:getWidth(), Screen:getHeight()) end
local function s500(n) return round(n * shortSide() / 500) end
local function millimeters(n)
    local ok, dpi = pcall(function() return Screen:getDPI() end)
    if not ok or type(dpi) ~= "number" or dpi <= 0 then dpi = 300 end
    return round(n * dpi / 25.4)
end

Popup.GLYPHS = {
    ["fern.close"] = directory .. "kobo-menu-icons/ink/x.svg", -- the reader sheets' ×
    ["fern.prev"] = directory .. "kobo-menu-icons/ink/back.svg",
    ["fern.next"] = directory .. "kobo-menu-icons/ink/skip.svg",
    ["fern.menu"] = directory .. "kobo-menu-icons/ink/menu.svg", -- a title bar's ☰
    ["fern.back"] = directory .. "kobo-menu-icons/ink/chevron-left.svg", -- back one level (the sheets' ‹)
}
if not Icon._fern_glyph_names then
    Icon._fern_glyph_names = true
    local init = Icon.init
    Icon.init = function(self, ...)
        if not self.file and not self.image and type(self.icon) == "string" and self.icon:sub(1, 5) == "fern." then
            local shared = package.loaded.kobo_popup
            local names = type(shared) == "table" and shared.GLYPHS or Popup.GLYPHS
            self.file = names[self.icon]
            if self.file then self.alpha = true end
        end
        if init then return init(self, ...) end
    end
end

function Popup.closeMetrics()
    local hit = math.max(s500(48), millimeters(9))
    return {
        name = "fern.close", file = Popup.GLYPHS["fern.close"],
        glyph = s500(19), inset = math.floor(hit / 2), hit_w = hit, hit_h = hit,
        chip = { w = s500(19 + 10), h = s500(32), r = s500(5) },
    }
end

function Popup.closeButton(spec)
    local IconButton = require("ui/widget/iconbutton")
    local m = Popup.closeMetrics()
    local h = math.max(spec.height or m.hit_h, m.hit_h)
    local right = m.inset - math.floor(m.glyph / 2)
    local top = math.floor((h - m.glyph) / 2)
    return IconButton:new{
        icon = spec.icon or m.name, width = m.glyph, height = m.glyph, padding = 0,
        padding_left = m.hit_w - right - m.glyph, padding_right = right,
        padding_top = top, padding_bottom = h - m.glyph - top,
        callback = spec.callback, hold_callback = spec.hold_callback, allow_flash = false,
        show_parent = spec.show_parent,
    }
end

function Popup.headerMetrics()
    local size = round(20 * shortSide() / 420)
    local font_scale = Screen:scaleBySize(100) / 100
    local face = Font:getFace("tfont", math.max(8, round(size / font_scale)))
    return {
        face = face, title_face = face, size = size,
        pad = round(15 * shortSide() / 420), min_h = round(54 * shortSide() / 420),
        rule = tokenGray("head_line", BB.COLOR_GRAY), rule_h = math.max(1, round(shortSide() / 420)),
        close = Popup.closeMetrics(),
    }
end

-- A popup-family title bar takes the header: every stock title bar with a ×,
-- and every bar that isn't full screen (the dialogs' titles: SpinWidget,
-- InputDialog, the date and time pickers). One face and size (the header
-- size in the UI sans bold; the caller's own face wins), left-aligned at the
-- header padding, the header rule's gray.
-- With a ×: the × at the shared size and place (after init: the Fern glyph).
-- A left button (☰ and the like) mirrors the ×: the same glyph size and
-- inset, so both sit on the title's line; stock's ☰ art becomes the Fern
-- menu glyph. A subtitle then starts after the left button, never under it.
-- Full-screen bars without a × (the file manager's) are left alone.
function Popup.styleTitleBar(bar, phase)
    if type(bar) ~= "table" or bar._fern_header == false then return end
    if phase == "after" then
        if bar._fern_header then
            if bar.right_button and bar.right_icon == "close" and bar.right_button.setIcon then
                bar.right_button:setIcon("fern.close")
            end
            if bar.left_button and bar.left_icon == "appbar.menu" and bar.left_button.setIcon then
                bar.left_button:setIcon("fern.menu")
            end
        end
        if bar._fern_list_return then
            Popup.styleListBack(bar._fern_list_return, bar._fern_list_return.page_return_arrow)
        end
        return
    end
    bar._fern_list_back = nil
    local closes = rawget(bar, "close_callback") or rawget(bar, "right_icon") == "close"
    if not closes and bar.fullscreen then return end
    bar._fern_header = true
    local h = Popup.headerMetrics()
    if closes then
        local m = h.close
        local base = Screen:scaleBySize(DGENERIC_ICON_SIZE or 40)
        bar.right_icon_size_ratio = m.glyph / base
        bar.button_padding = m.inset - math.floor(m.glyph / 2)
        if bar.left_icon then bar.left_icon_size_ratio = m.glyph / base end
    end
    if bar.left_icon and bar.subtitle then bar.subtitle_fullwidth = false end
    bar.align = "left"
    bar.title_h_padding = h.pad
    if rawget(bar, "title_face") == nil then bar.title_face = h.title_face end
    if bar.with_bottom_line and rawget(bar, "bottom_line_color") == nil then bar.bottom_line_color = h.rule end
end

function Popup.rowRule()
    return { color = BB.COLOR_GRAY, h = math.max(1, round(0.5 * shortSide() / 420)) }
end

function Popup.rowRuleColor() return Popup.rowRule().color end

-- The secondary button's box (CS3), for widgets that paint their own
-- buttons (the shared dialogs' Q16 style, the frontlight's Min/Toggle/Max):
-- the pair line, the pair fill inside it, the sheets' 5-unit corner (never
-- more than half the box). Paints inside x, y, w, h; the label is the
-- caller's. Popup:control draws the same box for the popups' own buttons.
function Popup.pairBox(bb, x, y, w, h)
    local line = darker(tokenGray("pair_line", BB.COLOR_DARK_GRAY))
    local fill = tokenGray("pair", BB.COLOR_WHITE)
    local border = math.max(1, s500(1))
    local r = math.max(0, math.min(s500(5), math.floor(math.min(w, h) / 2) - 1))
    bb:paintRoundedRect(x, y, w, h, line, r)
    bb:paintRoundedRect(x + border, y + border, w - 2 * border, h - 2 * border, fill, math.max(0, r - border))
end

function Popup.pagerMetrics()
    return { glyph = s500(18), gap = s500(24), prev = "fern.prev", next = "fern.next",
        size = s500(14), color = tokenGray("muted", BB.Color8(0x55)) }
end

function Popup.pagerText(page, pages)
    if type(pages) ~= "number" or pages <= 1 then return "" end
    return ("%d / %d"):format(page, pages)
end

-- The stock Menu footer (« ‹ Page 1 of 2 › ») as the one pager (← 1 / 2 →).
-- Same buttons, callbacks, refreshes and go-to-page input; first and last
-- page move from their own buttons to a hold on ← and →.
-- Stock rebuilds the footer group on every Menu:init (a rotation or resize
-- runs init again) and reuses the buttons, so the group is rebuilt whenever
-- it isn't Fern's yet, and the buttons are set up once. The count is drawn
-- once per page change: stock's own "Page n of m" label is skipped while
-- there are items (stock's "No items" stays), and the count uses the
-- pager's size.
-- The same for KeyValuePage (stock's book information, statistics and the
-- like): its page is show_page of pages, its rows kv_pairs, and its first
-- and last page are goToPage(1) and goToPage(pages).
local function pagerState(menu)
    local items = menu.item_table or menu.kv_pairs
    local page = menu.show_page or menu.page or 1
    local pages = menu.pages or menu.page_num or 1
    return type(items) == "table" and #items > 0, page, pages
end

local function pageEnd(menu, last)
    if last then
        if menu.onLastPage then return menu:onLastPage() end
        if menu.goToPage and menu.pages then return menu:goToPage(menu.pages) end
    else
        if menu.onFirstPage then return menu:onFirstPage() end
        if menu.goToPage then return menu:goToPage(1) end
    end
end

-- Button:setIcon builds a new label, which forgets a hidden button's state:
-- hide it again so a hidden ⮌ or arrow stays hidden.
local function setIconKeepHidden(button, icon)
    local hidden = button.hidden
    button:setIcon(icon, button.width)
    if hidden and button.hide then
        button.hidden = false
        button:hide()
    end
end

-- The native return button tracks whether a list has a parent. Move that
-- action to the header, with an existing left action beside Close.
function Popup.styleListBack(menu, back)
    local bar = menu.title_bar
    if not (bar and bar._fern_header and bar.right_button and bar.dimen and back and back.callback) then return end
    local has_return = (menu.onReturn and not menu.kv_pairs) or menu.callback_return
    if not has_return then return end
    if not bar._fern_list_back then
        bar._fern_list_return = menu
        local left, close = bar.left_button, bar.right_button
        local button = Popup.closeButton{
            icon = require("ui/bidi").mirroredUILayout() and "fern.next" or "fern.prev",
            callback = function() if back.enabled then back.callback() end end,
            hold_callback = back.hold_callback,
            show_parent = bar.show_parent,
        }
        local paint = button.paintTo
        function button:paintTo(...)
            if self.enabled then return paint(self, ...) end
        end
        local width = button:getSize().w
        local right_inset = close:getSize().w
        if left then
            -- Both controls use the shared target. The native outer-edge
            -- padding would otherwise leave an extra gap between their marks.
            for _, control in ipairs{ left, close } do
                if control.update then
                    control.padding_left = button.padding_left
                    control.padding_right = button.padding_right
                    control:update()
                end
            end
            local group = Horizontal:new{ left, close }
            group.overlap_align = "right"
            for i = #bar, 1, -1 do
                if bar[i] == left or bar[i] == close then table.remove(bar, i) end
            end
            table.insert(bar, group)
            right_inset = group:getSize().w
        end
        local left_inset = width + bar.title_h_padding
        for _, widgets in ipairs{
            { bar.inner_title_group, bar.title_widget },
            { bar.inner_subtitle_group, bar.subtitle_widget },
        } do
            local group, text = widgets[1], widgets[2]
            if group and group[1] then
                group[1].width = left_inset
                if text.setMaxWidth then
                    text:setMaxWidth(math.max(1, bar.dimen.w - left_inset - right_inset - bar.title_h_padding))
                end
                group:resetLayout()
            end
        end
        bar.title_group:resetLayout()
        bar._fern_list_back = button
        table.insert(bar, button)
        local vertical = bar.generateVerticalLayout
        if vertical and not bar._fern_list_focus then
            bar._fern_list_focus = true
            function bar:generateVerticalLayout()
                local layout = vertical(self)
                local current = self._fern_list_back
                if current and current.enabled then table.insert(layout, 1, { current }) end
                return layout
            end
        end
    end
    bar._fern_list_back.enabled = back.enabled
    back:hide()
    return true
end

function Popup.styleMenuPager(menu)
    if type(menu) ~= "table" or menu._fern_pager == false then return end
    local left, right, text, info = menu.page_info_left_chev, menu.page_info_right_chev,
        menu.page_info_text, menu.page_info
    if not (left and right and text and info and left.setIcon and text.setText) then
        menu._fern_pager = false
        return
    end
    local p = Popup.pagerMetrics()
    menu._fern_pager = true
    if not left._fern_pager then
        for _, spec in ipairs({ { left, p.prev, false }, { right, p.next, true } }) do
            local button = spec[1]
            button._fern_pager = true
            button.icon_width, button.icon_height = p.glyph, p.glyph
            if not button.hold_callback then
                local last = spec[3]
                button.hold_callback = function() pageEnd(menu, last) end
            end
            setIconKeepHidden(button, spec[2])
        end
    end
    -- A titleless list still needs its native footer return. Give that
    -- button the shared chevron without changing its callback or location.
    local back = menu.page_return_arrow
    if back and not Popup.styleListBack(menu, back)
            and back.setIcon and not back._fern_pager and back.icon == "back.top" then
        back._fern_pager = true
        back.icon_width, back.icon_height = p.glyph, p.glyph
        setIconKeepHidden(back, "fern.back")
    end
    if not text._fern_pager then
        text._fern_pager = true
        local font_scale = Screen:scaleBySize(100) / 100
        text.text_font_size = math.max(8, round(p.size / font_scale))
        local setText = text.setText
        text.setText = function(button, label, ...)
            if menu._fern_pager_quiet then return end
            return setText(button, label, ...)
        end
    end
    if not info._fern_pager then
        info._fern_pager = true
        for i = #info, 1, -1 do info[i] = nil end
        local HSpan = require("ui/widget/horizontalspan")
        info[1], info[2], info[3], info[4], info[5] = left, HSpan:new{ width = p.gap }, text,
            HSpan:new{ width = p.gap }, right
    end
    local has_items, page, pages = pagerState(menu)
    if has_items then
        local label = Popup.pagerText(page, pages)
        local enabled = text.enabled
        text:setText(label)
        if enabled then text:enable() else text:disableWithoutDimming() end
        if text.label_widget then text.label_widget.fgcolor = p.color end
        if label == "" then left:hide(); right:hide() end
    end
    if info.resetLayout then info:resetLayout() end
end

-- Around stock's Menu:updatePageInfo on a Fern pager: its "Page n of m"
-- label isn't built (styleMenuPager draws the count right after).
function Popup.quietPager(menu, run, ...)
    local quiet = menu._fern_pager and pagerState(menu)
    if quiet then menu._fern_pager_quiet = true end
    local results = { pcall(run, menu, ...) }
    menu._fern_pager_quiet = nil
    if not results[1] then error(results[2], 0) end
    return unpack(results, 2)
end

-- A size the reader sheets set at base 500 (KoboActionSheet), in this
-- widget's own units (base 420 here, base 500 on the Home sheets), so a
-- shared part has the same physical size on every surface.
local function sheetUnits(owner, n)
    return n * math.min(Screen:getWidth(), Screen:getHeight()) / 500 / owner.scale
end

function Popup:control(spec, width, style)
    local height = spec.height or self:u(42)
    local border_size = math.max(1, self:u(1))
    -- One control style per role, the panel's and the sheets' (CS3): a button
    -- is the secondary button (pair fill, pair line, small corners), a −/+ box
    -- the panel stepper (step fill, step line). The chosen half of a two-way
    -- switch stays filled ink: a switch shows its state by which half is
    -- filled (CS4's recorded switch exception), never by the press tint.
    local fill, border
    if spec.pressed then
        fill, border = tokenGray("ink", BB.COLOR_BLACK), tokenGray("ink", BB.COLOR_BLACK)
    elseif style == "plain" then
        fill, border = BB.COLOR_WHITE, BB.COLOR_WHITE
    elseif spec.icon == "minus" or spec.icon == "plus" then
        fill, border = tokenGray("step", BB.COLOR_WHITE), darker(tokenGray("step_line", BB.COLOR_DARK_GRAY))
    else
        fill, border = tokenGray("pair", BB.COLOR_WHITE), darker(tokenGray("pair_line", BB.COLOR_DARK_GRAY))
    end
    local close = spec.icon and (spec.id == "close" or spec.id == "back" or spec.icon == "x")
    local child
    if spec.icon then
        -- × draws at the sheets' 19-unit size; other glyphs keep 18.
        child = self:icon(spec.icon, close and sheetUnits(self, 19) or 18)
    elseif spec.text then
        local label = spec.id == "cancel-headphone-scan" and "×  " .. spec.text or spec.text
        child = self:text(label, 16, width - 2 * self:u(5), false,
            spec.pressed and BB.COLOR_WHITE or tokenGray("ink", BB.COLOR_BLACK))
    else
        child = HSpace:new{ width = 0 }
    end
    -- × and Back share one press shape everywhere: the sheets' header chip,
    -- glyph + 10 units wide, 32 tall, radius 5 at base 500, so it has the
    -- same physical size here. Every × presses this way, the inline dismiss ×
    -- on error rows included.
    local chip = close and { w = self:u(sheetUnits(self, 19 + 10)), h = self:u(sheetUnits(self, 32)),
        r = self:u(sheetUnits(self, 5)) } or nil
    return Control:new{
        owner = self, width = width, height = height, chip = chip,
        id = spec.id or spec.text or spec.icon, callback = spec.run, slider = spec.slider, value = spec.value,
        border = border, focus_border = border_size,
        Frame:new{
            bordersize = border_size, radius = style == "plain" and 0 or self:u(sheetUnits(self, 5)),
            padding = 0, background = fill, color = border,
            Center:new{ dimen = rect(0, 0, width - 2 * border_size, height - 2 * border_size), child },
        },
    }
end


function Popup:rule(width, color)
    return Line:new{ background = color or BB.COLOR_GRAY, dimen = rect(0, 0, width, math.max(1, self:u(0.5))) }
end

-- The header rule is the sheets' (KoboActionSheet, Home sheets): one design
-- unit of head_line. In color it paints the token itself through the RGB
-- painter; without color, and at night unless "Keep palette hues" is on, it
-- paints the token's gray, as the Home sheets do. Never thinner or lighter
-- than the half-unit COLOR_GRAY rule it replaces.
local HeadLine = Line:extend{}
function HeadLine:paintTo(bb, x, y)
    if self.rgb and bb.paintRectRGB32 and bb:getType() == BB.TYPE_BBRGB32 then
        return bb:paintRectRGB32(x, y, self.dimen.w, self.dimen.h, self.rgb)
    end
    return Line.paintTo(self, bb, x, y)
end

function Popup:headerRule(width)
    local Theme = package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
    local ok, t = pcall(function() return Theme and Theme.resolved() end)
    local c = ok and type(t) == "table" and t.head_line
    local rgb
    if type(c) == "table" and Screen.isColorEnabled and Screen:isColorEnabled()
            and not (t.night and not t.hues) and Theme.color then
        rgb = Theme.color(c, true)
    end
    return HeadLine:new{ background = tokenGray("head_line", BB.COLOR_GRAY), rgb = rgb,
        dimen = rect(0, 0, width, math.max(1, self:u(1))) }
end

-- Detail text: the theme's muted token (#525849), as on the panel and sheets.
local function muted() return tokenGray("muted", BB.Color8(0x55)) end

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
    -- A label beside its controls (a device or network name) stops at two
    -- lines with an ellipsis, as the title does. A row with a dismiss × (an
    -- error) and a row with no controls (a sentence of help) keep every line.
    local dismiss = false
    for _, spec in ipairs(specs or {}) do
        if spec.icon == "x" then dismiss = true end
    end
    local lines = #targets > 0 and not dismiss and 2 or nil
    local labels = Vertical:new{ align = "left", self:box(label, 16, width, nil, nil, lines) }
    if detail then
        labels[#labels + 1] = VSpace:new{ width = self:u(3) }
        labels[#labels + 1] = self:box(detail, 13, width, false, muted())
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
            self:box(label, 16, text_width, nil, nil, 2) },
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
    if Device:hasKeys() then
        self.key_events.Close = {{ Device.input.group.Back }}
        local group = Device.input.group
        if group and group.PgFwd and group.PgBack then
            self.key_events.ClosePage = {{ group.PgFwd }, { group.PgBack }}
        end
    end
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
    local frame = Popup.frameStyle(self)
    local border, padding = frame.border, self:u(15)
    local width = math.min(self:u(372), self.dimen.w - self:u(32)) - 2 * border
    -- The shared × (closeMetrics): its target ends at the frame's inner
    -- edge, so the glyph sits `inset` from it, as on the reader sheets.
    local close_w = Popup.closeMetrics().hit_w
    local close = self:control({ id = "close", icon = "x", run = function() self:close() end }, close_w, "plain")
    local header = Horizontal:new{ align = "center", HSpace:new{ width = padding } }
    local title_width = width - padding - close_w
    local header_h = self:u(54)
    if self.header_cover or self.header_icon then
        local radio = self.header_icon == "bluetooth" or self.kind == "wifi" and self.header_icon == "wifi"
        local dialogs = radio and not self.header_cover and package.loaded.fern_dialogs_shared
        local badge = dialogs and dialogs.radioIcon and dialogs.radioIcon(self.header_icon)
        local slot_width = badge and badge:getSize().w or self:u(self.header_book and 44 or 21)
        local slot_height = badge and badge:getSize().h or self:u(self.header_book and 60 or 21)
        local leading = badge
        if self.header_cover then
            leading = has_hardcover and hardcoverCover(self.header_cover, slot_width, slot_height)
                or Image:new{ image = self.header_cover, image_disposable = false }
        end
        leading = leading or self:icon(self.header_icon, 21)
        header[#header + 1] = Center:new{ dimen = rect(0, 0, slot_width, slot_height), leading }
        header[#header + 1] = HSpace:new{ width = self:u(10) }
        title_width = title_width - slot_width - self:u(10)
        header_h = math.max(header_h, slot_height + self:u(8))
    end
    local title = Vertical:new{ align = "left",
        self:box(self.title, 20, title_width, nil, nil, 2, Popup.headerMetrics().title_face),
    }
    if self.header_detail then
        title[#title + 1] = VSpace:new{ width = self:u(3) }
        title[#title + 1] = self:box(self.header_detail, 13, title_width, false, muted(), 2)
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
    if body_widget:getSize().h > max_body then
        local track = self:u(3)
        local bars = scrollBars()
        if bars then
            -- The bar sits on the frame's side edge (R84): the scroll box runs
            -- from the body's left padding to the frame's inner edge, and the
            -- body keeps its full width and the right padding it has when it
            -- fits (stock reserves three tracks; the padding holds them).
            self.scroll = bars.edge(Scroll:new{
                dimen = rect(0, 0, width - padding, math.max(self:u(42), max_body)),
                scroll_bar_width = track, show_parent = self, body_widget,
            })
        else
            -- The stock scroll container reserves three track widths on the right.
            self.body_width = width - 2 * padding - 3 * track
            self.layout = { { close } }
            self.body = Vertical:new{ align = "left" }
            body_widget:free()
            self.build(self)
            body_widget = self.body
            self.scroll = Scroll:new{
                dimen = rect(0, 0, width - 2 * padding, math.max(self:u(42), max_body)),
                scroll_bar_width = track, show_parent = self, body_widget,
            }
        end
        if old_offset then
            old_offset.y = math.min(old_offset.y, math.max(0, body_widget:getSize().h - self.scroll.dimen.h))
            self.scroll:setScrolledOffset(old_offset)
        end
        body_widget = self.scroll
    end
    local inner = Vertical:new{ align = "left", header, self:headerRule(width),
        Horizontal:new{ HSpace:new{ width = padding }, body_widget },
    }
    self.frame = Frame:new{ bordersize = border, radius = frame.radius, padding = 0,
        background = BB.COLOR_WHITE, color = frame.edge, inner }
    self.shadow = frame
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

-- The painted area: the frame and the offset shadow below it.
-- (A subclass with its own frame, such as the Home sheets, paints its own
-- shadow and sets no `shadow` here.)
function Popup:bounds()
    local size = self.frame:getSize()
    return rect(math.floor((self.dimen.w - size.w) / 2), math.floor((self.dimen.h - size.h) / 2), size.w,
        size.h + (self.shadow and self.shadow.offset or 0))
end

function Popup:paintTo(bb, x, y)
    local s = self.shadow
    if s then
        local b = self:bounds()
        Popup.paintShadow(bb, x + b.x, y + b.y, b.w, b.h - s.offset, s)
    end
    Focus.paintTo(self, bb, x, y)
    local painted = self.frame.dimen:copy()
    if s then painted.h = painted.h + s.offset end
    self.painted_bounds = painted
end

-- One exit rule for popups and sheets (OW3): a tap outside closes, as on
-- the reader and Home sheets. The tap goes no further (the status bar
-- beneath does not act on it). A popup that must hold (`inert`) keeps it.
function Popup:onOutside(_, ges)
    if self.inert or not (ges and ges.pos) then return true end
    if not self:bounds():contains(ges.pos) then self:close() end
    return true
end

-- The same rule's page press: a page button closes the popup like ×. A
-- popup that pages (the floating Home folder) binds the same keys itself,
-- and its binding wins: paged containers page.
function Popup:onClosePage(_, key)
    for name, seq in pairs(self.key_events) do
        if name ~= "ClosePage" and not seq.is_inactive and key and key.match then
            for _, one in ipairs(seq) do
                if key:match(one) then
                    return self:handleEvent(require("ui/event"):new(seq.event or name, seq.args, key))
                end
            end
        end
    end
    if self.inert then return true end
    return self:close()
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

-- Close because another widget takes over (a replacing popup, a settings
-- page, a native dialog): its own paint covers the area, so no flash.
function Popup:handOff()
    self.hand_off = true
    return self:close()
end

-- A close the reader did not ask for (the Sync popup's 0.7 s close after
-- success) never flashes: it takes "ui", like a hand-off.
function Popup:closeTimed()
    self.timed_close = true
    return self:close()
end

Popup.onClose = Popup.close

-- A rotation or resize repaints the whole screen for the new layout, so the
-- popup leaves as a hand-off ("ui"): a "flashui" on its old bounds would
-- flash a stale rectangle of the new screen.
function Popup:onSetDimensions()
    return self:handOff()
end

-- A plain dismissal over reader text takes the reader sheets' regional
-- "flashui", so the page comes back without ghosting. Everything else stays
-- "ui": over Home (and Home sheets, which close over covers), over the top
-- panel (it repaints itself), and a hand-off, whose next widget would merge
-- the flash into its own first paint. A timed close (closeTimed) is "ui"
-- too, so no flash comes unasked during reading.
local function overReader()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = type(ReaderUI) == "table" and ReaderUI.instance
    return ui and not ui._kobo_panel and true or false
end
Popup.overReader = overReader
-- The Choose headphones dialog (audiobook plugin) asks this rule first, so its close
-- refresh follows the popups'; it keeps its own copy for use without Fern.
package.loaded.kobo_popup_rules = { overReader = overReader }

function Popup:onCloseWidget()
    Press.cancel(self)
    self.visible = false
    if self.queued_refresh then UIManager:unschedule(self.queued_refresh); self.queued_refresh = nil end
    if self.scroll then self.scroll:onCloseWidget() end
    UIManager:setDirty(nil, (not self.kobo_sheet and not self.hand_off and not self.timed_close and overReader()) and "flashui" or "ui",
        self.painted_bounds or self:bounds())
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

-- The first copy loaded is the shared one (frameStyle, paintShadow, OUTLINE).
package.loaded.kobo_popup = package.loaded.kobo_popup or Popup
return Popup
