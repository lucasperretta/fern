--[[
The book-opening card (R86, option B "Book card"): while a book opens, the
stock "Opening file" notice becomes a card in Fern's popup frame with the
book's cover, "Opening" in the theme's label color, the title (serif bold,
two lines at most, then an ellipsis) and the author (muted). The reader
keeps stock's load, error handling and lifecycle: the card takes the stock
notice's place, gets the same one paint before the UI loop blocks, and the
reader's full refresh covers it.

- Sizes are device px on the 1264 x 1680 Kobo, scaled with the shorter side:
  960 wide, centred; 40 padding (44 on the right); cover slot 132 x 181 (the
  popup's book header slot, 44 x 60 units at base 420); label 30 px bold,
  title 54 px on 62 px lines, author 38 px; a 14 px slot at the foot of the
  text column shows saved reading progress. 286 px tall with a one-line title, 348 with two.
- A still clock (Lucide "clock", kobo-popup-icons/opening-clock.svg, drawn in
  the muted token) sits in the top-right corner: 36 px, its right edge at the
  content's right edge, centred on the "Opening" row. The label row reserves
  its width; the title starts 11 px below it. A missing or failing icon
  leaves the card as it was without it.
- Fallbacks: no book info or no cover: Hills cover. No title: the file
  name without its extension. No author: that line drops. A failing book
  info call counts as no info.
- Refresh: one "ui" refresh of the card box, dithered when a cover shows
  (the Continue-reading card's trade-off). A seamless reload keeps stock's
  invisible notice. If the card can't be built, the notice is the earlier
  hourglass box ("Opening book…").
- Cover decode: the cover comes from the panel's two-book cover cache
  (kobo-menu-screens.lua, package.loaded.kobo_book_info). A cached cover
  costs nothing; an uncached one is decoded before the first paint. Each open
  logs "Fern opening card: ..." with the book-info time; when an uncached
  decode took longer than M.SLOW_COVER_MS, later opens in that session skip
  uncached covers (title and author only; a book the cover browser has no
  record of takes both from its Storyteller book when it is linked).
- The card draws the saved reading position once, before the reader blocks.
  Engine progress never overwrites the book's position or draws a second bar.

Delete this file to get stock's "Opening file" notice back.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local IconWidget = require("ui/widget/iconwidget")
local ImageWidget = require("ui/widget/imagewidget")
local InfoMessage = require("ui/widget/infomessage")
local ReaderUI = require("apps/reader/readerui")
local RenderText = require("ui/rendertext")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local logger = require("logger")
local time = require("ui/time")
local _ = require("gettext")
local Screen = Device.screen

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local has_hardcover, hardcoverCover = pcall(dofile, directory .. "FernHardcoverCover.lua")

local M = {}
M.SLOW_COVER_MS = 100     -- an uncached decode slower than this: skip uncached covers from then on
M.DESIGN_SHORT_SIDE = 1264
-- Device px on the 1264 x 1680 Kobo (the approved option B mockup).
M.SIZES = {
    width = 960, pad = 40, pad_right = 44, gap = 36,
    label = 30, label_row = 30, label_gap = 14,
    title = 54, title_line = 62, title_lines = 2,
    author_gap = 8, author = 38, author_row = 44,
    slot_gap = 26, slot = 14, screen_margin = 32, clock = 36,
}
M.CLOCK_ICON = directory .. "kobo-popup-icons/opening-clock.svg"

local function round(n) return math.floor(n + 0.5) end
local function shortSide() return math.min(Screen:getWidth(), Screen:getHeight()) end
function M.px(n) return round(n * shortSide() / M.DESIGN_SHORT_SIDE) end
-- The popup's units (base 420): the book header slot is 44 x 60 of them.
local function unit(n) return round(n * shortSide() / 420) end

-- ── Shared modules, looked up when a book opens ──────────────────────────
local function popup()
    local shared = package.loaded.kobo_popup
    if type(shared) == "table" then return shared end
    local ok, loaded = pcall(dofile, directory .. "KoboPopup.lua")
    if ok and type(loaded) == "table" then return package.loaded.kobo_popup or loaded end
    return nil, loaded
end

local function theme()
    return package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
end

local function luma(c)
    return round(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3])
end

-- Opening uses the theme label color in both modes. Use its gray when
-- color rendering is off or the Night mode color transform is missing.
function M.labelColor()
    local Theme = theme()
    local ok, t = pcall(function() return Theme and Theme.resolved() end)
    local c = ok and type(t) == "table" and t.label
    if type(c) ~= "table" then return Blitbuffer.Color8(0x52) end
    if Screen.isColorEnabled and Screen:isColorEnabled() and not (t.night and not t.hues)
            and type(Theme.color) == "function" then
        local got, color = pcall(Theme.color, c, true)
        if got and color then return color end
    end
    return Blitbuffer.Color8(luma(c))
end

-- ── Book info ────────────────────────────────────────────────────────────
local skip_uncached = false

local function infoWithoutCover(file)
    local info
    local ok, manager = pcall(require, "bookinfomanager")
    if ok and type(manager) == "table" and manager.getBookInfo then
        local got, result = pcall(manager.getBookInfo, manager, file, false)
        if got and type(result) == "table" then info = result end
    end
    -- The Storyteller title and author where the record has none
    -- (2-fern-storyteller-covers.lua). Nothing is decoded.
    local Cover = package.loaded.fern_storyteller_cover
    if type(Cover) == "table" and type(Cover.bookText) == "function" then
        local got, filled = pcall(Cover.bookText, file, info)
        if got and type(filled) == "table" then info = filled end
    end
    return info
end

--- The book's info for the card, how the cover was found, and the time it
--- took in ms. Never raises.
function M.bookInfo(file)
    local start = time.now()
    local api = package.loaded.kobo_book_info
    local info, how
    local ok, err = pcall(function()
        if type(api) == "table" and type(api.cached) == "function" then info = api.cached(file) end
        if info then
            how = "cover cached"
        elseif type(api) == "table" and type(api.get) == "function" and not skip_uncached then
            info = api.get(file)
            how = (type(info) == "table" and info.has_cover and info.cover_bb) and "cover decoded" or "no cover"
        else
            info = infoWithoutCover(file)
            how = skip_uncached and "cover skipped (slow decode earlier)" or "no cover cache"
        end
    end)
    if not ok then
        logger.warn("Fern opening card: book info failed:", err)
        info, how = nil, "book info failed"
    end
    local ms = time.to_ms(time.since(start))
    -- A Storyteller cover is fitted and saved once on its first show
    -- (2-fern-storyteller-covers.lua); that one-time cost says nothing about
    -- later covers, so it does not trip the bound.
    local first_storyteller = type(info) == "table" and info._fern_storyteller_cover
    if how == "cover decoded" and ms > M.SLOW_COVER_MS and not first_storyteller then
        skip_uncached = true
        logger.info("Fern opening card: cover decode over", M.SLOW_COVER_MS, "ms; uncached covers skipped from now on")
    end
    if type(info) ~= "table" then info = nil end
    return info, how, ms
end

function M._resetSlowCovers() skip_uncached = false end

local function fileTitle(file)
    local name = tostring(file or ""):match("([^/]+)$") or tostring(file or "")
    return name:match("^(.+)%.[^.]+$") or name
end

local function nonEmpty(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return s ~= "" and s or nil
end

--- Read progress separately from the cover cache, which survives position changes.
function M.content(file, info)
    local title = info and not info.ignore_meta and nonEmpty(info.title) or fileTitle(file)
    local author = info and not info.ignore_meta and nonEmpty(info.authors) or nil
    if author then author = author:gsub("%s*\n%s*", ", ") end
    local cover = info and info.has_cover and info.cover_bb or nil
    local home = package.loaded.fern_home_progress
    local progress = home and home.progressOf and home.progressOf(file)
    return { title = title, author = author, cover = cover, part = progress and progress.part or 0,
        file = file, language = info and info.language }
end

-- The still clock for the label row, or nil when it can't be drawn.
local function clockIcon(size)
    local lfs_ok, lfs = pcall(require, "libs/libkoreader-lfs")
    if not (lfs_ok and lfs.attributes(M.CLOCK_ICON, "mode") == "file") then return nil end
    local ok, icon = pcall(function()
        local widget = IconWidget:new{ file = M.CLOCK_ICON, width = size, height = size, alpha = true }
        widget:getSize() -- renders now, so a failure falls back before the paint
        return widget
    end)
    if ok and icon then return icon end
    logger.warn("Fern Opening: no clock icon:", icon)
end

-- ── The card ─────────────────────────────────────────────────────────────
local Card = WidgetContainer:extend{
    name = "fern_opening_card",
    modal = true,        -- like InfoMessage, above a still-open Restore/Discard confirmation
    timeout = nil,       -- the stock notice's (0.0): closed on the next pass, as stock
}
M.Card = Card

local function face(name, px)
    local font_scale = Screen:scaleBySize(100) / 100
    return Font:getFace(name, math.max(8, round(px / font_scale)))
end

-- The bundled serif lives in fonts/noto/ (as stock's fontmap names it).
local serif_file
local function serifFile()
    if serif_file then return serif_file end
    serif_file = "NotoSerif-Regular.ttf"
    local ok, FontList = pcall(require, "fontlist")
    local dir = ok and type(FontList) == "table" and rawget(FontList, "fontdir")
    if type(dir) == "string" then
        local lfs_ok, lfs = pcall(require, "libs/libkoreader-lfs")
        if lfs_ok and lfs.attributes(dir .. "/noto/NotoSerif-Regular.ttf", "mode") == "file" then
            serif_file = "noto/NotoSerif-Regular.ttf"
        end
    end
    return serif_file
end

function Card:init()
    local Popup = assert(popup(), "KoboPopup.lua is missing")
    local S, px = M.SIZES, M.px
    local content = self.content or {}
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.style = Popup.frameStyle()
    local border = self.style.border
    local w = math.min(px(S.width), Screen:getWidth() - 2 * px(S.screen_margin))
    local pad, pad_right = px(S.pad), px(S.pad_right)
    self.parts = {}
    local x = border + pad
    local top = border + pad
    local cover_w, cover_h = unit(44), unit(60)
    do
        local cover = content.cover or dofile(directory .. "FernHills.lua").slot(content.title, content.author,
            cover_w, cover_h, content.language, content.file)
        local image = has_hardcover and hardcoverCover(cover, cover_w, cover_h)
            or ImageWidget:new{ image = cover, image_disposable = not content.cover,
                width = cover_w, height = cover_h, scale_factor = 0 }
        local size = image:getSize()
        self.parts[#self.parts + 1] = { widget = image, x = x + math.floor((cover_w - size.w) / 2),
            y = top + math.floor((cover_h - size.h) / 2) }
        x = x + cover_w + px(S.gap)
    end
    local text_w = math.max(1, w - border - pad_right - x)
    -- Each one-line text is centred on its row of the design.
    local function place(widget, row_top, row_h)
        local h = widget:getSize().h
        self.parts[#self.parts + 1] = { widget = widget, x = x, y = row_top + math.floor((row_h - h) / 2) }
    end
    -- The clock's corner: right edge at the content's, centred on the label row.
    local clock_size = px(S.clock)
    local icon = clockIcon(clock_size)
    local label_w = text_w
    if icon then
        self.clock = { widget = icon, x = w - border - pad_right - clock_size,
            y = top + math.floor((px(S.label_row) - clock_size) / 2) }
        label_w = math.max(1, text_w - clock_size - px(S.label_gap))
    end
    -- TextBoxWidget keeps an RGB color (stock TextWidget blits its gray).
    local label = TextBoxWidget:new{ text = _("Opening"), face = face("cfont", px(S.label)), bold = true,
        fgcolor = M.labelColor(), width = label_w, alignment = "left" }
    place(label, top, px(S.label_row))
    local y = top + px(S.label_row) + px(S.label_gap)
    local title_face = face(serifFile(), px(S.title))
    local line = px(S.title_line)
    local title = TextBoxWidget:new{ text = content.title or "", face = title_face, bold = true,
        fgcolor = Blitbuffer.COLOR_BLACK, width = text_w, alignment = "left",
        line_height = line / title_face.size - 1,
        height = S.title_lines * line, height_adjust = true, height_overflow_show_ellipsis = true }
    local lines = math.max(1, math.min(S.title_lines, round(title:getSize().h / math.max(1, title.line_height_px or line))))
    self.title_lines = lines
    self.parts[#self.parts + 1] = { widget = title, x = x, y = y }
    y = y + lines * line
    if content.author then
        y = y + px(S.author_gap)
        local muted = Popup.tokenGray and Popup.tokenGray("muted", Blitbuffer.Color8(0x55)) or Blitbuffer.Color8(0x55)
        local author = TextWidget:new{ text = content.author, face = face("cfont", px(S.author)),
            fgcolor = muted, max_width = text_w }
        place(author, y, px(S.author_row))
        y = y + px(S.author_row)
    end
    y = y + px(S.slot_gap)
    self.slot = { x = x, y = y, w = text_w, h = px(S.slot) }
    local inner_bottom = math.max(y + px(S.slot), top + cover_h)
    local h = inner_bottom + pad + border
    self.width, self.height = w, h
    self.box = Geom:new{ x = math.floor((Screen:getWidth() - w) / 2), y = math.floor((Screen:getHeight() - h) / 2),
        w = w, h = h }
    self.dithered = true
end

--- The card and its shadow, in screen coordinates.
function Card:bounds()
    return Geom:new{ x = self.box.x, y = self.box.y, w = self.box.w, h = self.box.h + self.style.offset }
end

--- The reading progress bar in screen coordinates.
function Card:slotRect()
    return self.painted_slot
end

function Card:paintTo(bb, x, y)
    local Popup = popup()
    local s, b = self.style, self.box
    local cx, cy = x + b.x, y + b.y
    if Popup and Popup.paintShadow then Popup.paintShadow(bb, cx, cy, b.w, b.h, s) end
    bb:paintRoundedRect(cx, cy, b.w, b.h, s.fill, s.radius)
    bb:paintBorder(cx, cy, b.w, b.h, s.border, s.edge, s.radius)
    for _, part in ipairs(self.parts) do
        part.widget:paintTo(bb, cx + part.x, cy + part.y)
    end
    local clock = self.clock
    if clock then clock.widget:paintTo(bb, cx + clock.x, cy + clock.y) end
    self.painted_slot = { x = cx + self.slot.x, y = cy + self.slot.y, w = self.slot.w, h = self.slot.h,
        fixed = true }
    local bar = package.loaded.fern_loading_bar
    local slot = self.painted_slot
    if bar and bar.paint then bar.paint(bb, slot.x, slot.y, slot.w, slot.h, self.content.part) end
end

function Card:onShow()
    local bounds = self:bounds()
    UIManager:setDirty(self, function() return "ui", bounds, self.dithered end)
    if self.timeout then
        self._timeout_func = function()
            self._timeout_func = nil
            UIManager:close(self)
        end
        UIManager:scheduleIn(self.timeout, self._timeout_func)
    end
    return true
end

function Card:onCloseWidget()
    if self._timeout_func then
        UIManager:unschedule(self._timeout_func)
        self._timeout_func = nil
    end
    local bounds = self:bounds()
    -- As stock's notice: the windows below repaint the card's area.
    UIManager:setDirty(nil, function() return "ui", bounds end)
    for _, part in ipairs(self.parts or {}) do
        if part.widget.free then part.widget:free() end
    end
    self.parts = {}
    if self.clock and self.clock.widget.free then self.clock.widget:free() end
    self.clock = nil
end

--- A card for `file`, or nil and the reason when it can't be built.
function M.build(file, timeout)
    local start = time.now()
    local info, how, info_ms = M.bookInfo(file)
    local ok, card = pcall(function()
        return Card:new{ content = M.content(file, info), timeout = timeout }
    end)
    if not ok then return nil, card end
    card.info_how, card.info_ms, card.started = how, info_ms, start
    return card
end

-- ── The previous notice, kept as the fallback ────────────────────────────
local function hourglass(notice)
    notice.icon = "lucide-fine/hourglass"
    notice.text = _("Opening book…")
    notice.face = Font:getFace("infofont")
    local text_width = RenderText:sizeUtf8Text(0, false, notice.face, notice.text, true).x
    -- InfoMessage subtracts the icon width from its text budget.
    notice.width = math.min(math.floor(Screen:getWidth() * .8),
        text_width + IconWidget.width + Screen:scaleBySize(8))
    notice.force_one_line = true
end

-- ── The progress target (step 2) ─────────────────────────────────────────
local function loadingBar()
    local Bar = package.loaded.fern_loading_bar
    if type(Bar) == "table" and type(Bar.setDirectTarget) == "function" then return Bar end
end

-- ── Opening ──────────────────────────────────────────────────────────────
local showReaderCoroutine = ReaderUI.showReaderCoroutine
function ReaderUI:showReaderCoroutine(file, provider, seamless)
    if seamless then return showReaderCoroutine(self, file, provider, seamless) end

    local shown
    local original = rawget(InfoMessage, "new")
    local new = InfoMessage.new
    InfoMessage.new = function(class, notice)
        -- The pinned reader constructs the opening notice before yielding to the loader.
        InfoMessage.new = original
        if type(notice) == "table" and notice.timeout == 0.0 and not notice.invisible then
            local card, why = M.build(file, notice.timeout)
            if card then
                shown = card
                return card
            end
            logger.warn("Fern opening card: falling back to the hourglass notice:", why)
            hourglass(notice)
        end
        return new(class, notice)
    end
    local ok, failure = pcall(showReaderCoroutine, self, file, provider, seamless)
    InfoMessage.new = original
    if not ok then error(failure, 0) end
    if shown then
        logger.info(string.format("Fern opening card: shown in %d ms (book info %d ms, %s)",
            time.to_ms(time.since(shown.started)), shown.info_ms or 0, shown.info_how or "?"))
        -- The card is on screen (stock forced the repaint): reserve its fixed bar until loading ends.
        local Bar = loadingBar()
        local slot = shown:slotRect()
        if Bar and slot then Bar.setDirectTarget(slot) end
    end
end

-- When this open is over (shown, failed or abandoned), the slot is gone.
local doShowReader = ReaderUI.doShowReader
if type(doShowReader) == "function" then
    function ReaderUI:doShowReader(...)
        local ok, a, b, c = pcall(doShowReader, self, ...)
        local Bar = loadingBar()
        if Bar then Bar.setDirectTarget(nil) end
        if not ok then error(a, 0) end
        return a, b, c
    end
end

package.loaded.fern_opening_card = M
return M
