-- run-host:
-- covers: patches/2-fern-reading-highlight-pickers.lua
-- tier: everyday
-- The Style and Color pickers of a saved highlight (2-fern-reading-highlight-pickers.lua): they open as
-- sheets, mark the current value with the sheet's ✓, apply a choice exactly as stock's ButtonSelector
-- callback, stay open after a choice, and fall back to stock when off or on an error.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()

local Sheet = {}
Sheet.__index = Sheet
function Sheet:new(o) o = setmetatable(o, Sheet); o.refreshed = 0; return o end
function Sheet:refresh() self.refreshed = self.refreshed + 1 end
T.module("kobo_action_sheet", Sheet)
T.module("kobo_reader_sheets", { anchor = function(_, index) return { y = 300 + index, h = 40 }, true end })

local stock_calls = {}
local ReaderHighlight = {}
ReaderHighlight.__index = ReaderHighlight
function ReaderHighlight:editHighlightStyle(i) stock_calls[#stock_calls + 1] = "style:" .. i end
function ReaderHighlight:editHighlightColor(i) stock_calls[#stock_calls + 1] = "color:" .. i end
T.module("apps/reader/modules/readerhighlight", ReaderHighlight)

local M = T.patch("2-fern-reading-highlight-pickers")
check(package.loaded.fern_reading_highlight_pickers == M, "module published")

local log = {}
local function newHighlight(paging)
    local hl = setmetatable({
        dialog = { name = "reader" },
        highlight_colors = { { "Red", "red" }, { "Orange", "orange" }, { "Yellow", "yellow" } },
        ui = {
            paging = paging,
            annotation = { annotations = { { drawer = "lighten", color = "yellow", note = "n" } } },
            handleEvent = function(_, ev) log[#log + 1] = "event:" .. ev.handler:sub(3) end,
        },
    }, ReaderHighlight)
    function hl:writePdfAnnotation(what) log[#log + 1] = "pdf:" .. what end
    return hl
end
local function text(spec)
    local t = spec.text
    if spec.checked_func and spec.checked_func() then t = t .. " ✓" end
    return t
end

-- Style: pairs (one control style with Color), current marked, a choice
-- applied like stock, sheet stays open, each choice names its sample.
local hl = newHighlight(false)
local sheet = hl:editHighlightStyle(1)
eq(sheet, k.ui.manager:getTopmostVisibleWidget(), "style opens a sheet")
eq(sheet.title, "Style", "style title names the row it came from")
check(sheet.rows == nil, "style uses pairs, not rows")
eq(#sheet.pairs, 2, "four stock styles in two pairs")
eq(text(sheet.pairs[1][1]), "Lighten ✓", "current style marked")
eq(sheet.pairs[2][1].sample, "strikeout", "style choice carries its sample")
eq(sheet.anchor().y, 301, "beside the highlight")
sheet.pairs[1][2].callback()
local item = hl.ui.annotation.annotations[1]
eq(item.drawer, "underscore", "style applied")
eq(table.concat(log, ","), "pdf:delete,event:AnnotationsModified", "reflowable: stock's delete then event")
local dirty = k.ui.refreshes[#k.ui.refreshes]
eq(dirty.widget, hl.dialog, "the page repaints, as stock")
eq(dirty.mode, "ui", "with stock's ui refresh")
eq(sheet.refreshed, 1, "the ✓ follows the choice")
eq(text(sheet.pairs[1][2]), "Underline ✓", "new style marked")
eq(#stock_calls, 0, "stock selector not shown")

-- The model alone (the Saved highlight sheet's subpage) refreshes through
-- the callback it is given.
local refreshed = 0
local page = M.model(hl, 1, "drawer", function() refreshed = refreshed + 1 end)
page.pairs[2][2].callback()
eq(item.drawer, "invert", "subpage choice applied")
eq(refreshed, 1, "subpage refreshes its sheet")

-- Color: pairs, PDF path writes like stock.
log = {}
hl = newHighlight(true)
sheet = hl:editHighlightColor(1)
eq(sheet.title, "Color", "color title")
eq(#sheet.pairs, 2, "three colors in two pairs")
eq(#sheet.pairs[2], 1, "odd color alone in the last pair")
eq(text(sheet.pairs[2][1]), "Yellow ✓", "current color marked")
local sw = sheet.pairs[1][2].swatch
check(type(sw) == "table" and sw[1] == 0xFF and sw[2] == 0x88 and sw[3] == 0x00, "orange swatch is stock's #FF8800")
sheet.pairs[1][1].callback()
eq(hl.ui.annotation.annotations[1].color, "red", "color applied")
eq(table.concat(log, ","), "pdf:delete,pdf:save,pdf:content,event:AnnotationsModified", "paging: stock's writes")

-- Off, or no colors: stock selector.
k.settings.kobo_reader_sheets_off = true
hl:editHighlightColor(1)
eq(table.concat(stock_calls, ","), "color:1", "off: stock color selector")
k.settings.kobo_reader_sheets_off = nil
hl.highlight_colors = {}
hl:editHighlightColor(1)
eq(table.concat(stock_calls, ","), "color:1,color:1", "no colors: stock's selector as well")

-- The rows' value: the current choice's own label.
hl = newHighlight(false)
item = hl.ui.annotation.annotations[1]
eq(M.valueLabel(hl, item, "drawer"), "Lighten", "Style row value")
eq(M.valueLabel(hl, item, "color"), "Yellow", "Color row value")
eq(table.concat(M.swatch("gray") or {}, ","), "128,128,128", "Gray, which stock paints without a color of its own, has a chip")
eq(M.swatch("unknown"), nil, "an unknown color has none")
eq(M.valueLabel(hl, { drawer = "custom" }, "drawer"), nil, "an unknown value shows none")
T.finish()
