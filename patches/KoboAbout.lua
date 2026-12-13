--[[
About Fern: the panel page with Fern's version, its KOReader base and the
credits (approved 2026-12-12; design docs/menu-redesign/about.md).

The page is a panel subpage like any other: Back returns to where it was
opened. It opens from the Fern pill in the panel header (KoboMenuPanel.lua),
from the last row of Settings at Home and of More › Settings in a book
(kobo-menu-screens.lua), and from More › Help & about › About.

Version: the release package carries the version it was built as in
patches/fern-version.txt (written by release/build-release.py from its
--version). A tree without that file, a development copy, says so instead of
showing a number. The KOReader base is Version:getCurrentRevision(), as the
stock About dialog shows it.

Shared by KoboMenuPanel.lua: `dofile(...)(Kobo)` returns the module. Without
this file the panel has no pill and no About Fern row, and About keeps the
stock dialog.
]]
local BD = require("ui/bidi")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local _ = require("gettext")

-- Lines that name KOReader itself (its credit, the base release, the license and
-- affiliation notes) keep that name: 1-fern-brand-text.lua renames KOReader to
-- Fern in every other translated string and skips msgids in this shared table.
local keep_name = package.loaded.fern_brand_keep or {}
package.loaded.fern_brand_keep = keep_name
local function upstream(msgid)
    keep_name[msgid] = true
    return _(msgid)
end

local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

return function(Kobo)
local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")
local kit = Kobo.kit
local u, ut, rect, face, icon = kit.u, kit.ut, kit.rect, kit.face, kit.icon
local fill, fillRound, outline, token = kit.fill, kit.fillRound, kit.outline, kit.token
local TextWidget = kit.TextWidget
local floor, max = math.floor, math.max

local M = {}

M.TITLE = _("About Fern")
-- The project's address, as the maintainer gave it.
M.REPOSITORY = "github.com/lucasperretta/fern"
-- The maintainer, by GitHub username only (approved for this page 2026-12-12).
M.MAINTAINER = "lucasperretta"
-- Written by release/build-release.py; absent in a development tree.
M.version_file = directory .. "fern-version.txt"

-- The release version this package was built as, or nil. Shown as the release
-- is named: "0.2.0" reads "0.2"; a patch release ("0.2.1") keeps all three parts.
function M.version()
    local file = io.open(M.version_file, "r")
    if not file then return nil end
    local line = file:read("*l")
    file:close()
    line = line and line:match("^%s*(.-)%s*$")
    if line and #line > 0 and #line <= 32 and line:match("^%w[%w.+-]*$") then
        return (line:gsub("^(%d+%.%d+)%.0$", "%1"))
    end
end

-- The KOReader release Fern runs on ("v2026.07.1"), or nil.
function M.base()
    local ok, revision = pcall(function() return require("version"):getCurrentRevision() end)
    if ok and type(revision) == "string" and revision ~= "" then return revision end
end

-- Contributors: upstream projects as they credit themselves in their license
-- or README files (release/public/NOTICE).
M.CREDITS = {
    { "KOReader", upstream("The KOReader contributors"), "AGPL-3.0" },
    { "CREngine", _("Vadim Lopatin and contributors"), "GPL-2.0" },
    { "Audiobook Read-Along", "stradichenko", "AGPL-3.0" },
    { "Storyteller Sync", "Sergey Chernyaev", "MIT" },
    { "NickelMenu", _("Patrick Gaskin; Qt6: Nico Verbruggen"), "MIT" },
    { "Storyteller", _("Read-along platform Fern works with"), _("no code") },
}
M.FINE_PRINT = _("Icons and fonts: Lucide (ISC), Material Icons (Apache-2.0), Noto (OFL-1.1).") .. "\n"
    .. upstream("Fern is free software under the GNU AGPL v3, like KOReader. Each part keeps its own license.")
-- The AI tools that helped build Fern, with every model used.
M.MODELS = {
    { "CLAUDE", "Anthropic", "Opus 5.5 · Fable 5.2 · Sonnet 5.5 · Haiku 5.5" },
    { "CODEX", "OpenAI", "GPT-6.2 Sol · GPT-6.2 and 6.3 Astra · GPT-6.1 Terra" },
}
M.FOOTER = upstream("Not affiliated with KOReader, Kobo or Rakuten.")

-- ── Drawing ─────────────────────────────────────────────────────────────
-- Measurements are the approved mockup's, in design px (outputs: about-mockup.html).
local function baseline(widget)
    local ok, value = pcall(widget.getBaseline, widget)
    if ok and type(value) == "number" then return value end
    return floor(widget:getSize().h * 0.78)
end

-- One section of the page: text widgets at fixed places over cards, tiles and rules.
local Block = InputContainer:extend{}

function Block:init()
    self.enabled = false
    self.parts, self.shapes = {}, {}
    self.palette = kit.palette()
    self.height = self.build(self, self.width)
    self.dimen = rect(0, 0, self.width, self.height)
end

function Block:place(widget, x, y)
    self.parts[#self.parts + 1] = { widget = widget, x = x, y = y }
    return widget:getSize()
end

function Block:text(str, px, color, opts)
    opts = opts or {}
    return TextWidget:new{ text = str, face = face(u(px), opts.serif), bold = opts.bold, fgcolor = color,
        max_width = opts.max_width }
end

function Block:para(str, px, color, width, background, bold)
    return TextBoxWidget:new{ text = str, face = face(u(px)), fgcolor = color, bgcolor = background,
        width = width, bold = bold, line_height = 0.15 }
end

-- A line of text in a band `pitch` design px tall (the mockup's line
-- height, scaled with the text): the text box is centered in the band, which
-- may be shorter than the box. With `second`, a second text follows after
-- `gap` on the same baseline. Returns the band's height.
function Block:line(first, x, y, pitch, second, gap)
    local band = ut(pitch)
    local top = y + floor((band - first:getSize().h) / 2)
    local w = self:place(first, x, top).w
    if second then
        self:place(second, x + w + gap, top + baseline(first) - baseline(second))
    end
    return band
end

function Block:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local p = self.palette
    for _, s in ipairs(self.shapes) do
        if s.kind == "rule" then
            fill(bb, x + s.x, y + s.y, s.w, s.h, p.row_line)
        else
            local background = s.kind == "tile" and p.rail_active or p.card
            fillRound(bb, x + s.x, y + s.y, s.w, s.h, background, s.r)
            outline(bb, x + s.x, y + s.y, s.w, s.h, s.border, p.card_line, s.r)
        end
    end
    for _, part in ipairs(self.parts) do part.widget:paintTo(bb, x + part.x, y + part.y) end
end

function Block:free()
    for _, part in ipairs(self.parts) do part.widget:free() end
    self.parts = {}
end

-- The Fern card: the solid frond on a tint tile, name and version, base, address.
local function hero(self, width)
    local p = self.palette
    local glyph = token(Theme.resolved().rail_glyph)
    local top, pad, tile = u(10), u(14), u(66)
    local version = M.version()
    local text_x = pad + tile + u(14)
    local text_w = width - text_x - pad
    local base = M.base()
    local column = ut(34) + ut(21) + ut(21)
    local h = max(u(90), column + 2 * u(7))
    self.shapes[#self.shapes + 1] = { kind = "card", x = 0, y = top, w = width, h = h, r = u(6), border = max(1, u(1)) }
    local ty = top + floor((h - tile) / 2)
    self.shapes[#self.shapes + 1] = { kind = "tile", x = pad, y = ty, w = tile, h = tile, r = u(15),
        border = max(1, u(1.5)) }
    local logo = u(46)
    self:place(icon("fern-solid", logo, "green"), pad + floor((tile - logo) / 2), ty + floor((tile - logo) / 2))
    local y = top + floor((h - column) / 2)
    y = y + self:line(self:text("Fern", 30, glyph, { serif = true }), text_x, y, 34,
        self:text(version and (_("Version") .. " " .. version) or _("Development build"), 14, p.muted), u(8))
    local based_on = upstream("Based on KOReader")
    y = y + self:line(self:text(base and (based_on .. " " .. BD.ltr(base)) or based_on,
        13, p.muted, { max_width = text_w }), text_x, y, 21)
    local link = u(14)
    self:place(icon("link", link, "green"), text_x, y + floor((ut(21) - link) / 2))
    self:line(self:text(M.REPOSITORY, 13, p.ink, { max_width = text_w - u(19) }), text_x + u(19), y, 21)
    return top + h
end

local function contributors(self, width)
    local p = self.palette
    local y = u(10)
    y = y + self:line(self:text(_("CONTRIBUTORS"), 11.5, p.green, { bold = true }), 0, y, 16) + u(3)
    self.shapes[#self.shapes + 1] = { kind = "rule", x = 0, y = y, w = width, h = max(1, u(1)) }
    y = y + max(1, u(1)) + u(5)
    y = y + self:line(self:text(M.MAINTAINER, 14.5, p.ink, { bold = true }), 0, y, 20,
        self:text(_("Creator and maintainer"), 13, p.muted), u(8)) + u(4)
    y = y + self:line(self:text(_("Built on open source:"), 12, p.muted), 0, y, 16) + u(2)
    local who_x = u(158)
    for _, credit in ipairs(M.CREDITS) do
        local license = self:text(credit[3], 12, p.ink)
        local lw = license:getSize().w
        local name = self:text(credit[1], 12.5, p.ink, { bold = true, max_width = who_x - u(8) })
        local who = self:text(credit[2], 12.5, p.muted, { max_width = width - lw - u(8) - who_x })
        local top = y + floor((ut(19) - name:getSize().h) / 2)
        local line = top + baseline(name)
        self:place(name, 0, top)
        self:place(who, who_x, line - baseline(who))
        self:place(license, width - lw, line - baseline(license))
        y = y + ut(19)
    end
    y = y + u(4)
    return y + self:place(self:para(M.FINE_PRINT, 12, p.muted, width, p.paper), 0, y).h
end

local function models(self, width)
    local p = self.palette
    local gap, pad = u(10), u(10)
    local card_w = floor((width - gap) / 2)
    local inner = card_w - 2 * pad
    local top = u(9)
    local heights = {}
    for i, model in ipairs(M.MODELS) do
        local x = (i - 1) * (card_w + gap) + pad
        local y = top + u(6)
        y = y + self:line(self:text(model[1], 11.5, p.green, { bold = true }), x, y, 16,
            self:text(model[2], 11.5, p.muted), u(5)) + u(2)
        y = y + self:place(self:para(model[3], 12.5, p.ink, inner, p.card, true), x, y).h + u(8)
        heights[i] = y - top
    end
    local card_h = max(heights[1] or 0, heights[2] or 0)
    for i = 1, #M.MODELS do
        table.insert(self.shapes, 1, { kind = "card", x = (i - 1) * (card_w + gap), y = top, w = card_w, h = card_h,
            r = u(6), border = max(1, u(1)) })
    end
    local y = top + card_h + u(6)
    local foot = self:text(M.FOOTER, 12, p.muted, { max_width = width })
    self:line(foot, floor((width - foot:getSize().w) / 2), y, 16)
    return y + ut(16)
end

-- The page's three sections are separate items: at the default text size
-- they share one page; with larger text the panel pages them like rows.
local function section(build)
    return {
        ignored_by_menu_search = true,
        kobo_widget = function(_, width) return Block:new{ width = width, build = build } end,
    }
end

-- The About Fern page, as a panel sub-item table. It has no header pill.
function M.page()
    return { kobo_title = M.TITLE, kobo_about = true, section(hero), section(contributors), section(models) }
end

-- The About Fern row: the frond, the version, a chevron.
function M.row()
    return {
        text = M.TITLE,
        kobo_icon = "fern",
        menu_item_id = "kobo_about",
        mandatory_func = function() return M.version() end,
        sub_item_table_func = M.page,
    }
end

M.Block = Block
return M
end
