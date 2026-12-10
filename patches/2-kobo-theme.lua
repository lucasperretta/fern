--[[
Theme consumers that live in stock modules (Settings › Theme & colors).

The theme itself is KoboTheme.lua; the panel, sheets, popups, status bar and
shelves read it where they paint. This patch covers the two stock pieces:

- Reader footer: with "Colored bars" on, the footer paints on the palette
  color instead of white, and the progress bar's white track shows that
  color too. Off (the default) the stock paint path runs.
- Battery mark: its Soft fill takes the palette tint (KoboBatteryIcon.lua's
  `softTint` hook).
- Highlights: every palette has a fixed pastel registered as a highlight color
  name ("fern-<palette>"). With "Highlights follow the palette" on, a book
  whose color for new highlights is still the default takes the palette's
  pastel, and the color picker lists it first. A highlight stores its color
  name when it is made, so existing highlights never change, and a color the
  reader picked for a book is kept, even when it is the stock default (a pick
  is marked in the book's settings as kobo_theme_highlight_picked). The
  followed color is not written to the book's settings, nor saved as the
  global default: switching the option off, or removing the patches, returns
  to the stock default.
]]
local BB = require("ffi/blitbuffer")
local _ = require("gettext")
local T = require("ffi/util").template

local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
-- Through the fail-safe loader: with a missing or broken theme file this patch
-- stays off quietly (the UI paints the default look) instead of raising.
local Theme = package.loaded.kobo_theme or dofile(patch_dir .. "KoboThemeLoad.lua")
if Theme.fallback then
    require("logger").warn("Fern theme: theme unavailable, footer and highlight hooks off:", Theme.error)
    return
end

local M = { Theme = Theme }

-- ── Reader footer ───────────────────────────────────────────────────────
local ReaderFooter = require("apps/reader/modules/readerfooter")

-- The bar color while a colored footer paints, as given to the buffer.
local under

-- The progress bar's white track (the thick style) shows the bar color, as the
-- Status Bar's battery mark lets its bar color through. The fill, border and
-- ticks keep their colors, and the thin style's gray track stays. Stock paints
-- with gray-only fills, so inside the border its white pixels take the color
-- afterwards.
function M.colorTrack(track)
    if not track or track._kobo_theme_track then return end
    track._kobo_theme_track = true
    local paint = track.paintTo
    function track:paintTo(bb, x, y)
        local c = under
        if not c or self.bgcolor ~= BB.COLOR_WHITE then return paint(self, bb, x, y) end
        if c[1] == c[2] and c[2] == c[3] or bb:getType() ~= BB.TYPE_BBRGB32 then
            -- A gray bar: the track is painted in that gray.
            self.bgcolor = BB.Color8(Theme.luma(c))
            local ok, err = pcall(paint, self, bb, x, y)
            self.bgcolor = BB.COLOR_WHITE
            if not ok then error(err, 0) end
            return
        end
        paint(self, bb, x, y)
        local size = self:getSize()
        local inset = self.bordersize or 0
        local x0, y0 = math.floor(x + inset), math.floor(y + inset)
        local x1 = math.min(bb:getWidth(), math.ceil(x + size.w - inset)) - 1
        local y1 = math.min(bb:getHeight(), math.ceil(y + size.h - inset)) - 1
        local color = BB.ColorRGB32(c[1], c[2], c[3], 0xFF)
        for py = math.max(0, y0), y1 do
            for px = math.max(0, x0), x1 do
                local p = bb:getPixel(px, py)
                if p.r == 0xFF and p.g == 0xFF and p.b == 0xFF then bb:setPixel(px, py, color) end
            end
        end
    end
end

-- The footer frame paints its own white background: on a colored bar the
-- palette color goes down first and the frame paints without one. `track` is
-- the footer's progress bar (M.colorTrack).
function M.colorFooter(frame, track)
    M.colorTrack(track)
    if not frame or frame._kobo_theme_bar then return end
    frame._kobo_theme_bar = true
    local paint = frame.paintTo
    function frame:paintTo(bb, x, y)
        local size = self:getSize()
        local c = Theme.paintBar(bb, x, y, size.w, size.h)
        if not c then return paint(self, bb, x, y) end
        local background = self.background
        self.background, under = nil, c
        local ok, err = pcall(paint, self, bb, x, y)
        self.background, under = background, nil
        if not ok then error(err, 0) end
    end
end

local updateFooterContainer = ReaderFooter.updateFooterContainer
function ReaderFooter:updateFooterContainer(...)
    local result = updateFooterContainer(self, ...)
    M.colorFooter(self.footer_content, self.progress_bar)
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

-- The global default for new books never holds a palette pastel: stock
-- KOReader without these patches would draw it gray. Clear one saved before.
if isOurs(G_reader_settings:readSetting("highlight_color")) then G_reader_settings:delSetting("highlight_color") end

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
    local color = Theme.highlightDefault(state.saved_color, stockDefault(highlight), highlight._kobo_picked)
    highlight._kobo_known_color = color
    if color == state.saved_color then return end
    state.saved_color = color
    if highlight.setSelectionColor and highlight.ui and highlight.document then
        pcall(highlight.setSelectionColor, highlight)
    end
    return true
end

-- Stock writes the color for new highlights into every book's settings, so a
-- stored stock default cannot tell a pick from a default. A pick is seen
-- here instead: the book's color changes only when the reader picks one (the
-- highlight menu's color row), and every pick reapplies the selection color.
local PICKED = "kobo_theme_highlight_picked"
local setSelectionColor = ReaderHighlight.setSelectionColor
function ReaderHighlight:setSelectionColor(...)
    local color = self.view and self.view.highlight and self.view.highlight.saved_color
    if self._kobo_known_color ~= nil and color ~= self._kobo_known_color then
        -- Picking the palette's own entry means following it again.
        self._kobo_picked = not isOurs(color)
        self._kobo_known_color = color
    end
    return setSelectionColor(self, ...)
end

local onReadSettings = ReaderHighlight.onReadSettings
function ReaderHighlight:onReadSettings(config, ...)
    self._kobo_known_color = nil
    self._kobo_picked = config and config.readSetting and config:readSetting(PICKED) == true or false
    local result = onReadSettings(self, config, ...)
    M.applyDefault(self)
    return result
end

local onSaveSettings = ReaderHighlight.onSaveSettings
function ReaderHighlight:onSaveSettings(...)
    local result = onSaveSettings(self, ...)
    local doc = self.ui and self.ui.doc_settings
    if doc then
        -- A followed color stays a default: the book keeps no copy of it.
        if isOurs(self.view.highlight.saved_color) then doc:delSetting("highlight_color") end
        if self._kobo_picked and not isOurs(self.view.highlight.saved_color) then
            doc:saveSetting(PICKED, true)
        else
            doc:delSetting(PICKED)
        end
    end
    return result
end

-- Stock "set as default for new books" (a long press on the highlight color
-- row) saves the book's color globally. A followed pastel is not saved: while
-- the option is on it is every new book's default already. The previous
-- default stays.
local addToMainMenu = ReaderHighlight.addToMainMenu
function ReaderHighlight:addToMainMenu(menu_items, ...)
    local result = addToMainMenu(self, menu_items, ...)
    local options = type(menu_items) == "table" and menu_items.highlight_options
    for _, item in ipairs(type(options) == "table" and options.sub_item_table or {}) do
        local hold = type(item) == "table" and item.hold_callback
        if type(hold) == "function" then
            item.hold_callback = function(menu, ...)
                local before = G_reader_settings:readSetting("highlight_color")
                if isOurs(before) then before = nil end
                local value = hold(menu, ...)
                if isOurs(G_reader_settings:readSetting("highlight_color")) then
                    if before == nil then
                        G_reader_settings:delSetting("highlight_color")
                    else
                        G_reader_settings:saveSetting("highlight_color", before)
                    end
                    if type(menu) == "table" and menu.updateItems then menu:updateItems() end
                end
                return value
            end
        end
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
