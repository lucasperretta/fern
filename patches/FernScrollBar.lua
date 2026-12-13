--[[
Fern scroll bars (R84): one look and one place for every vertical scroll bar.

Look. Every VerticalScrollBar (stock's, so the Fern popups and sheets, the
text viewer, messages, input fields and the stock windows alike) paints as
a rounded track in the theme's tint with a rounded thumb in the theme's
accent, read from KoboTheme at each paint (Theme.resolved), so a palette
change shows on the next paint. Color follows the theme's bar rule
(KoboTheme paintBar): RGB on a color screen, by day or at night with "Keep
palette hues" (Theme.display turns the hue so the screen's inversion
restores it); otherwise, in grayscale and at night without it, each token's
gray. Stock's black outline and black thumb are gone.

Place. A Fern popup or sheet puts its bar on its side edge, touching the
frame's inner edge, not inset by the body's padding:
- M.edge(container) for a ScrollableContainer whose box reaches the frame's
  inner edge (KoboPopup, the Home sheets, stock's long button dialogs):
  stock leaves one track of space right of the bar, so the bar paints one
  track further out (in the mirrored layout, one track further left).
  The blit keeps the content's own width, so the paper between the text and
  the bar is the frame's.
- M.push(widget, extra) for a ScrollTextWidget or ScrollHtmlWidget whose
  parent kept `extra` px of padding on its bar side (the footnote sheet,
  the text viewer, a scrolling message): the widget grows by `extra`, its
  gap before the bar grows by the same, so the text keeps its width and
  place and the bar moves onto the edge. The caller takes `extra` off the
  parent's padding.
Edge bars take touches inward only. Lists keep their three-width target.
Text rows drop the part outside the frame, leaving two bar widths.

Loaded by patches/2-fern-scroll-bars.lua at start-up and by its consumers
(package.loaded.fern_scroll_bar); loading it installs the look. Delete both
files to get stock's bars back; the consumers then keep stock's placement.
]]
if package.loaded.fern_scroll_bar then return package.loaded.fern_scroll_bar end
local M = {}

local BB = require("ffi/blitbuffer")
local Device = require("device")
local Geom = require("ui/geometry")
local Screen = Device.screen
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local floor, max, min = math.floor, math.max, math.min

local function theme()
    local Theme = package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
    if Theme then return Theme end
    local ok, loaded = pcall(dofile, directory .. "KoboThemeLoad.lua")
    if ok and type(loaded) == "table" then return loaded end
end

local function mirrored()
    local ok, BD = pcall(require, "ui/bidi")
    return ok and BD.mirroredUILayout() or false
end

-- The thumb and track tokens, as day-space triples, and whether to paint
-- them in RGB on `bb` (false: their grays).
local SAGE_ACCENT, SAGE_TINT = { 0x3c, 0x62, 0x52 }, { 0xe1, 0xea, 0xdc }
function M.colors(bb)
    local Theme = theme()
    local ok, t = pcall(function() return Theme and Theme.resolved() end)
    if not ok or type(t) ~= "table" then t = { accent = SAGE_ACCENT, tint = SAGE_TINT } end
    local thumb = type(t.accent) == "table" and t.accent or SAGE_ACCENT
    local track = type(t.tint) == "table" and t.tint or SAGE_TINT
    local color = Screen and Screen.isColorEnabled and Screen:isColorEnabled() or false
    local rgb = color and (bb == nil or bb:getType() == BB.TYPE_BBRGB32) and (not t.night or t.hues) and true or false
    return thumb, track, rgb
end

local function luma(c)
    return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)
end

-- The value a triple is painted with: RGB32 through the theme's display turn,
-- or its gray.
function M.paintColor(c, rgb)
    if rgb then
        local Theme = theme()
        local ok, shown = pcall(function() return Theme and Theme.display(c) end)
        if not ok or type(shown) ~= "table" then shown = c end
        return BB.ColorRGB32(shown[1], shown[2], shown[3], 0xFF)
    end
    return BB.Color8(luma(c))
end

local function fill(bb, x, y, w, h, color, rgb)
    if w <= 0 or h <= 0 then return end
    local r = floor(min(w, h) / 2)
    if rgb then bb:paintRoundedRectRGB32(x, y, w, h, color, r)
    else bb:paintRoundedRect(x, y, w, h, color, r) end
end

-- The thumb's rows inside a track of height h: at least two bar widths long.
function M.thumb(h, w, low, high, min_size)
    low = max(0, min(1, low or 0))
    high = max(low, min(1, high or 1))
    local size = max(floor(h * (high - low) + 0.5), min_size or 0, 2 * w)
    size = min(size, h)
    -- Map the scrollable fraction onto the thumb's actual travel. Reserve
    -- the final pixel for the last page, even in a very long document.
    local travel = h - size
    if low == 0 or travel == 0 then return 0, size end
    if high >= 1 - 1e-12 then return travel, size end
    return min(travel - 1, floor(travel * low / (low + (1 - high)) + 0.5)), size
end

-- VerticalScrollBar:paintTo, Fern's look. `bar.fern_dx` moves it sideways
-- (M.edge); the last painted box is kept in `bar._fern_painted`.
function M.paintTo(bar, bb, x, y)
    if not bar.enable then return end
    local dx = bar.fern_dx or 0
    x = x + dx
    local w, h = bar.width, bar.height
    local extra = bar.extra_touch_on_side or w
    if dx ~= 0 or bar.fern_edge then
        -- A pushed row already includes the displacement in its layout.
        local left_edge = dx < 0 or (dx == 0 and mirrored())
        local inward = dx == 0 and extra or 2 * extra
        bar.touch_dimen = Geom:new{ x = left_edge and x or x - inward, y = y, w = w + inward, h = h }
    else
        bar.touch_dimen = Geom:new{ x = x - extra, y = y, w = w + 2 * extra, h = h }
    end
    bar._fern_painted = Geom:new{ x = x, y = y, w = w, h = h }
    local thumb, track, rgb = M.colors(bb)
    fill(bb, x, y, w, h, M.paintColor(track, rgb), rgb)
    local top, size = M.thumb(h, w, bar.low, bar.high, bar.min_thumb_size)
    fill(bb, x, y + top, w, size, M.paintColor(thumb, rgb), rgb)
end

function M.install()
    local ok, VerticalScrollBar = pcall(require, "ui/widget/verticalscrollbar")
    if not ok or type(VerticalScrollBar) ~= "table" then return false end
    if VerticalScrollBar.paintTo ~= M.paintTo then
        M.stock_paintTo = M.stock_paintTo or VerticalScrollBar.paintTo
        VerticalScrollBar.paintTo = M.paintTo
    end
    return true
end

function M.uninstall()
    local ok, VerticalScrollBar = pcall(require, "ui/widget/verticalscrollbar")
    if ok and M.stock_paintTo and VerticalScrollBar.paintTo == M.paintTo then
        VerticalScrollBar.paintTo = M.stock_paintTo
    end
end

-- A ScrollableContainer whose box ends at the frame's inner edge: its bar
-- paints on that edge, and the blit keeps the content's width.
function M.edge(container)
    if type(container) ~= "table" or container._fern_edge then return container end
    container._fern_edge = true
    local function place(self)
        local bar = self._v_scroll_bar
        if bar then
            local track = self.scroll_bar_width or bar.width
            local mirror = mirrored()
            bar.fern_dx = mirror and -track or track
            local content = self[1] and self[1]:getSize()
            if content and not mirror and self._crop_w and content.w < self._crop_w then
                self._crop_w = content.w
            end
        end
    end
    -- Book map can initialize the bar while centering the current page.
    if container._v_scroll_bar then place(container) end
    local initState = container.initState
    function container:initState(...)
        local result = initState(self, ...)
        place(self)
        return result
    end
    return container
end

-- A ScrollTextWidget or ScrollHtmlWidget: `extra` px wider, the gap before
-- its bar `extra` px wider, the text unchanged. Returns true when moved.
function M.push(widget, extra)
    extra = floor(extra or 0)
    if extra <= 0 or type(widget) ~= "table" or widget._fern_pushed then return false end
    local group = widget[1]
    local bar = widget.v_scroll_bar
    if type(group) ~= "table" or not bar then return false end
    -- Stock's row: text, span, bar (the group mirrors itself when painting).
    local span = group[2]
    if #group ~= 3 or group[3] ~= bar or type(span) ~= "table" or type(span.width) ~= "number" then
        return false
    end
    span.width = span.width + extra
    if widget.text_scroll_span then widget.text_scroll_span = widget.text_scroll_span + extra end
    if widget.width then widget.width = widget.width + extra end
    group._size = nil
    local size = group:getSize()
    if widget.dimen then
        widget.dimen.w, widget.dimen.h = size.w, size.h
    else
        widget.dimen = Geom:new{ w = size.w, h = size.h }
    end
    bar.fern_edge = true
    widget._fern_pushed = extra
    return true
end

-- Registered only once loaded whole, so a failed load leaves nothing behind.
package.loaded.fern_scroll_bar = M
M.install()
return M
