--[[
Theme consumers that live in stock modules (Settings › Theme & colors).

The theme itself is KoboTheme.lua; the panel, sheets, popups, status bar and
shelves read it where they paint. This patch covers the two stock pieces:

- Reader footer: with "Colored bars" on, the footer paints on the palette
  color instead of white. Off (the default) the stock paint path runs.
- Battery mark: its Soft fill takes the palette tint (KoboBatteryIcon.lua's
  `softTint` hook).
- Highlights: every palette has a fixed pastel registered as a highlight color
  name ("fern-<palette>"). With "Highlights follow the palette" on, a book
  whose color for new highlights is still the default takes the palette's
  pastel, and the color picker lists it first. A highlight stores its color
  name when it is made, so existing highlights never change, and a color the
  reader picked for a book is kept. The followed color is not written to the
  book's settings: switching the option off returns to the stock default.
]]
local BB = require("ffi/blitbuffer")
local _ = require("gettext")
local T = require("ffi/util").template

local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local Theme = package.loaded.kobo_theme or dofile(patch_dir .. "KoboTheme.lua")

local M = { Theme = Theme }

-- ── Reader footer ───────────────────────────────────────────────────────
local ReaderFooter = require("apps/reader/modules/readerfooter")

-- The footer frame paints its own white background: on a colored bar the
-- palette color goes down first and the frame paints without one.
function M.colorFooter(frame)
    if not frame or frame._kobo_theme_bar then return end
    frame._kobo_theme_bar = true
    local paint = frame.paintTo
    function frame:paintTo(bb, x, y)
        local size = self:getSize()
        if not Theme.paintBar(bb, x, y, size.w, size.h) then return paint(self, bb, x, y) end
        local background = self.background
        self.background = nil
        local ok, err = pcall(paint, self, bb, x, y)
        self.background = background
        if not ok then error(err, 0) end
    end
end

local updateFooterContainer = ReaderFooter.updateFooterContainer
function ReaderFooter:updateFooterContainer(...)
    local result = updateFooterContainer(self, ...)
    M.colorFooter(self.footer_content)
    return result
end

-- ── Highlights ──────────────────────────────────────────────────────────
local ReaderHighlight = require("apps/reader/modules/readerhighlight")

for _, id in ipairs(Theme.order) do
    BB.HIGHLIGHT_COLORS[Theme.highlightName(id)] = Theme.highlightHex(id)
end

local function isOurs(name)
    return type(name) == "string" and name:sub(1, #Theme.HIGHLIGHT_PREFIX) == Theme.HIGHLIGHT_PREFIX
end

local function label(name)
    local palette = Theme.palettes[name:sub(#Theme.HIGHLIGHT_PREFIX + 1)]
    return T(_("Theme: %1"), palette and palette.name or name)
end

-- The picker lists the active palette's pastel first while the option is on.
local entry
function M.syncColors()
    local colors = ReaderHighlight.highlight_colors
    for i = #colors, 1, -1 do
        if colors[i] == entry then table.remove(colors, i) end
    end
    entry = nil
    if Theme.get("highlight") then
        local name = Theme.highlightName()
        entry = { label(name), name }
        table.insert(colors, 1, entry)
    end
end

local getHighlightColorString = ReaderHighlight.getHighlightColorString
function ReaderHighlight:getHighlightColorString(color_name)
    if isOurs(color_name) then return label(color_name) end
    return getHighlightColorString(self, color_name)
end

-- The stock default for new highlights: the global setting, else yellow or gray.
local function stockDefault(highlight)
    local global = G_reader_settings:readSetting("highlight_color")
    if isOurs(global) then global = nil end
    return global or highlight._fallback_color
end

function M.applyDefault(highlight)
    local state = highlight.view and highlight.view.highlight
    if not state then return end
    local color = Theme.highlightDefault(state.saved_color, stockDefault(highlight))
    if color == state.saved_color then return end
    state.saved_color = color
    if highlight.setSelectionColor and highlight.ui and highlight.document then
        pcall(highlight.setSelectionColor, highlight)
    end
    return true
end

local onReadSettings = ReaderHighlight.onReadSettings
function ReaderHighlight:onReadSettings(config, ...)
    local result = onReadSettings(self, config, ...)
    M.applyDefault(self)
    return result
end

local onSaveSettings = ReaderHighlight.onSaveSettings
function ReaderHighlight:onSaveSettings(...)
    local result = onSaveSettings(self, ...)
    -- A followed color stays a default: the book keeps no copy of it.
    if isOurs(self.view.highlight.saved_color) and self.ui.doc_settings then
        self.ui.doc_settings:delSetting("highlight_color")
    end
    return result
end

-- ── Battery mark ────────────────────────────────────────────────────────
-- KoboBatteryIcon.lua's theme hook: its Soft fill takes the palette tint. The
-- mark's module loads with the Status Bar, after this patch, so the hook is
-- set on the first UI tick and checked again whenever the theme changes.
function M.wireBattery()
    local Battery = package.loaded.kobo_battery_icon
    if Battery then Battery.softTint = Theme.batterySoft end
    return Battery ~= nil
end

if not M.wireBattery() then
    local ok, UIManager = pcall(require, "ui/uimanager")
    if ok and type(UIManager) == "table" and UIManager.nextTick then UIManager:nextTick(M.wireBattery) end
end

M.syncColors()
Theme.onChange(function(name)
    M.wireBattery()
    if name ~= nil and name ~= "highlight" and name ~= "palette" then return end
    M.syncColors()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = ReaderUI and ReaderUI.instance
    if ui and ui.highlight then M.applyDefault(ui.highlight) end
end)

package.loaded.kobo_theme_stock = M
return M
