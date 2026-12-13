--[[
Fern highlight Style and Color pickers (reading tools, S16 and S17).

Stock editHighlightStyle / editHighlightColor show a ButtonSelector: a square
stock frame with full-bleed saturated swatches, no title and no ×. Here the
same choices open in the reader sheet (KoboActionSheet): serif title, ×, the
sheet's pair buttons (one control style for both pickers) and the sheet's ✓ on
the current value. From the Saved highlight sheet they open as its subpages,
so ← Back returns there (2-kobo-reader-sheets.lua); from anywhere else they
open as their own sheet beside the highlight.

A Color choice carries `swatch`, stock's highlight color as {r, g, b}, which
the sheet paints as a chip before the name. A Style choice carries `sample`
(the drawer); the sheet ignores it until it draws style samples (request
R-S2 to the KoboActionSheet owner).

Presentation only. A choice is applied exactly as the stock selector's
callback applies it, and the sheet stays open after a choice, as the stock
selector does (an outside tap, × or Back closes it). Color names carry the
meaning, so it survives gray, color off and night mode.

Set the reader setting kobo_reader_sheets_off to true to get the stock selectors.
]]
local Device = require("device")
local Event = require("ui/event")
local UIManager = require("ui/uimanager")
local logger = require("logger")
local _ = require("gettext")
local C_ = _.pgettext or function(_context, text) return _(text) end

if not Device:isTouchDevice() then return end

local ok_rh, ReaderHighlight = pcall(require, "apps/reader/modules/readerhighlight")
if not ok_rh then return end

local M = {}

-- Stock's styles (readerhighlight.lua highlight_style is a local), same labels.
M.STYLES = {
    { _("Lighten"), "lighten" },
    { _("Underline"), "underscore" },
    { _("Strikethrough"), "strikeout" },
    { _("Invert"), "invert" },
}

local function disabled()
    return G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")
end

local function sheetClass()
    local Sheet = package.loaded.kobo_action_sheet
    if Sheet then return Sheet end
    local patch_dir = require("datastorage"):getDataDir() .. "/patches/"
    return dofile(patch_dir .. "KoboActionSheet.lua")
end

-- The stock selector callback, unchanged (readerhighlight.lua editHighlightStyle
-- and editHighlightColor).
function M.apply(hl, item, field, value)
    hl:writePdfAnnotation("delete", item)
    item[field] = value
    if hl.ui.paging then
        hl:writePdfAnnotation("save", item)
        if item.note then
            hl:writePdfAnnotation("content", item, item.note)
        end
    end
    UIManager:setDirty(hl.dialog, "ui")
    hl.ui:handleEvent(Event:new("AnnotationsModified", { item }))
end

-- Stock's highlight color as {r, g, b} (BlitBuffer.HIGHLIGHT_COLORS), or nil.
function M.swatch(name)
    local ok, BB = pcall(require, "ffi/blitbuffer")
    local hex = ok and BB.HIGHLIGHT_COLORS and BB.HIGHLIGHT_COLORS[tostring(name):lower()]
    if name == "gray" and not hex then hex = "#808080" end
    if type(hex) ~= "string" then return nil end
    local r, g, b = hex:match("#(%x%x)(%x%x)(%x%x)")
    if not r then return nil end
    return { tonumber(r, 16), tonumber(g, 16), tonumber(b, 16) }
end

-- The current choice's name, for the Style and Color rows' value (LT3):
-- the label the picker shows for it, or nil when it is not one of them.
function M.valueLabel(hl, item, field)
    local value = item and item[field]
    if value == nil then return nil end
    local list = field == "drawer" and M.STYLES or (hl and hl.highlight_colors) or {}
    for _i, entry in ipairs(list) do
        if entry[2] == value then return entry[1] end
    end
end

-- Two choices per pair, in order.
local function inPairs(specs)
    local list = {}
    for i, spec in ipairs(specs) do
        if i % 2 == 1 then list[#list + 1] = { spec } else table.insert(list[#list], spec) end
    end
    return list
end

-- The page model: { title, icon, pairs } for both pickers.
-- `refresh` re-lays out the sheet so ✓ follows the choice.
function M.model(hl, index, field, refresh)
    local item = hl.ui.annotation.annotations[index]
    local function choice(label, value)
        return { id = field .. ":" .. tostring(value), text = label,
            checked_func = function() return item[field] == value end,
            callback = function()
                M.apply(hl, item, field, value)
                if refresh then refresh() end
            end }
    end
    local specs = {}
    if field == "drawer" then
        for i, style in ipairs(M.STYLES) do
            specs[i] = choice(style[1], style[2])
            specs[i].sample = style[2]
        end
        return { title = C_("Highlight", "Style"), icon = "pen", pairs = inPairs(specs) }
    end
    -- Nine colors stay one short page beside the text.
    for i, color in ipairs(hl.highlight_colors or {}) do
        specs[i] = choice(color[1], color[2])
        specs[i].swatch = M.swatch(color[2])
    end
    return { title = C_("Highlight", "Color"), icon = "pen", pairs = inPairs(specs) }
end

function M.show(hl, index, field)
    local Sheet = sheetClass()
    local sheet
    local page = M.model(hl, index, field, function() if sheet then sheet:refresh() end end)
    if #page.pairs == 0 then error("no highlight colors") end
    local reader_sheets = package.loaded.kobo_reader_sheets
    sheet = Sheet:new{
        name = field == "drawer" and "fern_highlight_style" or "fern_highlight_color",
        title = page.title, icon = page.icon, pairs = page.pairs,
        anchor = reader_sheets and function() return reader_sheets.anchor(hl, index) end or nil,
    }
    UIManager:show(sheet)
    return sheet
end

local stock = {
    editHighlightStyle = ReaderHighlight.editHighlightStyle,
    editHighlightColor = ReaderHighlight.editHighlightColor,
}
M.stock = stock

for name, field in pairs({ editHighlightStyle = "drawer", editHighlightColor = "color" }) do
    if stock[name] then
        ReaderHighlight[name] = function(self, index, ...)
            if disabled() then return stock[name](self, index, ...) end
            local ok, result = pcall(M.show, self, index, field)
            if ok then return result end
            logger.warn("Fern highlight pickers: stock fallback for", name, result)
            return stock[name](self, index, ...)
        end
    end
end

package.loaded.fern_reading_highlight_pickers = M
return M
