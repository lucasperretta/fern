--[[
Fern theme: the single source of color tokens for the Kobo redesign (see
docs/menu-redesign/theme-notes.md and theme.html, approved December 9).

Every consumer reads this module: the panel, the floating sheets, the press
feedback, the bars, the shelves, the highlight default and the battery mark.
One instance is shared through package.loaded.kobo_theme, so a changed setting
is seen by the next paint of each of them without a restart.

Settings (G_reader_settings; an unset key means its default, and the defaults
reproduce the look from before this module exactly):
  kobo_theme_palette        palette id                            "sage"
  kobo_theme_intensity      medium | strong | vivid                "strong"
  kobo_theme_press          everywhere | menus | panel | off       "everywhere"
  kobo_theme_accent         { icons, rail, checks, labels }        all true
  kobo_theme_surfaces       tint the selected tab, cards, steppers true
  kobo_theme_night_hues     pre-shift colors for night inversion   false
  kobo_theme_background     soft wash behind menus and sheets      false
  kobo_theme_bars           palette color on the top/bottom bars   false
  kobo_theme_shelves        Home shelves follow the palette        false
  kobo_theme_highlight      new highlights use the palette pastel  false
  kobo_theme_contrast       darker tinted text and icons           false
  kobo_theme_night_palette  palette id used in night mode          unset (same)
The battery rows of the Theme & colors menu store kobo_battery_style and
kobo_battery_contrast, which KoboBatteryIcon.lua owns and validates.

Colors are { r, g, b } triples in sRGB. Theme.color() turns one into the
Blitbuffer color for the current rendering mode.
]]
local Theme = package.loaded.kobo_theme
if Theme then return Theme end
Theme = {}

local _ = require("gettext")

local floor, max, min = math.floor, math.max, math.min

-- ── Palettes ────────────────────────────────────────────────────────────
-- id, name, accent, tint (the Medium press color). `wood` palettes keep the
-- photographed wood shelves.
Theme.families = {
    { id = "greens", name = _("Greens & sage"), palettes = {
        { "sage", _("Sage"), 0x3c6252, 0xe1eadc },
        { "moss", _("Moss"), 0x566a2c, 0xe4eacc },
        { "eucalyptus", _("Eucalyptus"), 0x3b6563, 0xd9e9e4 },
        { "mint", _("Mint"), 0x2e6a54, 0xd3eee0 },
        { "olive", _("Olive"), 0x5f612e, 0xe9e8cb },
        { "pistachio", _("Pistachio"), 0x4f7330, 0xe2efcc },
    } },
    { id = "rainbow", name = _("Rainbow pastels"), palettes = {
        { "rose", _("Rose"), 0x994a5c, 0xf6dbe1 },
        { "coral", _("Coral"), 0xa24f3b, 0xf8ddd3 },
        { "apricot", _("Apricot"), 0x985a1f, 0xfae4cc },
        { "butter", _("Butter"), 0x7a6513, 0xf6ecc0 },
        { "sky", _("Sky"), 0x37658a, 0xd9e7f3 },
        { "periwinkle", _("Periwinkle"), 0x4b5795, 0xdfe2f6 },
        { "lavender", _("Lavender"), 0x6a5292, 0xe7def3 },
        { "orchid", _("Orchid"), 0x85507b, 0xf1dbec },
    } },
    { id = "earth", name = _("Woods & earth"), palettes = {
        { "oak", _("Oak"), 0x7a5532, 0xefe2cf, wood = true },
        { "walnut", _("Walnut"), 0x5f4330, 0xe6d9cd, wood = true },
        { "cherry", _("Cherry wood"), 0x8a4431, 0xf0d9cf, wood = true },
        { "birch", _("Birch"), 0x75664a, 0xeee8d8, wood = true },
        { "terracotta", _("Terracotta"), 0xa04b30, 0xf5d9cb },
        { "ochre", _("Ochre"), 0x8a661a, 0xf3e4c0 },
        { "clay", _("Clay"), 0x87584a, 0xeedbd3 },
        { "stone", _("Stone"), 0x4d5a61, 0xe0e6e8 },
    } },
    { id = "bold", name = _("Bold & deep"), palettes = {
        { "forest", _("Forest"), 0x1f5a3c, 0xcfe6d6 },
        { "teal", _("Teal"), 0x0d6b70, 0xc9ebea },
        { "indigo", _("Indigo"), 0x2e4a8f, 0xd3ddf6 },
        { "berry", _("Berry"), 0x8c2c58, 0xf4cfe0 },
        { "pumpkin", _("Pumpkin"), 0xab4f17, 0xfbd9c0 },
        { "plum", _("Plum"), 0x5e2f6e, 0xe6d3ee },
    } },
}

local function triple(hex)
    return { floor(hex / 0x10000) % 0x100, floor(hex / 0x100) % 0x100, hex % 0x100 }
end

Theme.palettes, Theme.order = {}, {}
for _, family in ipairs(Theme.families) do
    for i, entry in ipairs(family.palettes) do
        local palette = { id = entry[1], name = entry[2], accent = triple(entry[3]), tint = triple(entry[4]),
            family = family.name, family_id = family.id, wood = entry.wood or false }
        family.palettes[i] = palette
        Theme.palettes[palette.id] = palette
        Theme.order[#Theme.order + 1] = palette.id
    end
end

Theme.quick = { "sage", "rose", "sky", "lavender", "butter", "oak", "terracotta", "teal" }

-- f scales the tint away from white, sat the accent's saturation, gray is the
-- press darkening in percent when the press is not tinted.
Theme.levels = {
    { id = "medium", name = _("Medium"), f = 1, sat = 1, gray = 10,
        desc = _("The original sage strength. Gentle but visible.") },
    { id = "strong", name = _("Strong"), f = 1.5, sat = 1.12, gray = 15,
        desc = _("Recommended for pastels on color e-ink.") },
    { id = "vivid", name = _("Vivid"), f = 2, sat = 1.25, gray = 20,
        desc = _("Clearly colored presses and cards.") },
}
local level_by_id = {}
for i, level in ipairs(Theme.levels) do
    level.index = i
    level_by_id[level.id] = level
end

Theme.scopes = {
    { id = "everywhere", name = _("Everywhere"), desc = _("Panel, sheets, popups, status bar and library") },
    { id = "menus", name = _("Menus and sheets"), desc = _("Top panel, floating sheets and popups") },
    { id = "panel", name = _("Top panel only"), desc = _("Everything else uses the gray press") },
    { id = "off", name = _("Nowhere (classic gray)"), desc = _("The gray press from before the trial") },
}
local scope_by_id = {}
for _, scope in ipairs(Theme.scopes) do scope_by_id[scope.id] = scope end

Theme.accents = {
    { "icons", _("Row and rail icons") },
    { "rail", _("Selected tab mark") },
    { "checks", _("Check marks and radios") },
    { "labels", _("Card labels") },
}

-- ── Color math ──────────────────────────────────────────────────────────
local WHITE, PAPER, INK, MUTED = { 255, 255, 255 }, triple(0xfffdf6), triple(0x252a24), triple(0x525849)
Theme.WHITE, Theme.PAPER, Theme.INK, Theme.MUTED = WHITE, PAPER, INK, MUTED

local function clamp(v)
    return max(0, min(255, floor(v + 0.5)))
end

local function mix(a, b, t)
    return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end

local function rounded(c)
    return { clamp(c[1]), clamp(c[2]), clamp(c[3]) }
end

local hardcover_paper = triple(0xfaf7ed)
local shelf_warmth = triple(0xfaebd3)
local shelf_woods = {
    honey = { 0xd2af82, 0x97673e, 0xf5d5a1, 0x634227, 0x40220e },
    ash = { 0xd8c8ad, 0xae9675, 0xeadcc2, 0x7d684e, 0x5c4b34 },
    oak = { 0xc5a67e, 0x957350, 0xe5c69a, 0x634b33, 0x4b3421 },
    walnut = { 0xae8f73, 0x785c4a, 0xc9ad8f, 0x513e32, 0x37291f },
}

function Theme.hardcoverPaper(paper)
    if not paper then return hardcover_paper end
    return {
        clamp(paper[1] + hardcover_paper[1] - PAPER[1]),
        clamp(paper[2] + hardcover_paper[2] - PAPER[2]),
        clamp(paper[3] + hardcover_paper[3] - PAPER[3]),
    }
end

function Theme.shelfWood(id, row)
    local colors, drift = {}, (row - 1) % 3
    for i, value in ipairs(shelf_woods[id] or shelf_woods.oak) do
        local color = triple(value)
        if drift == 1 then
            color = rounded(mix(color, shelf_warmth, 0.056))
        elseif drift == 2 then
            color = rounded(mix(color, { 0, 0, 0 }, 0.0384))
        end
        colors[i] = color
    end
    return colors
end

local function saturate(c, k)
    local m = (c[1] + c[2] + c[3]) / 3
    return { m + (c[1] - m) * k, m + (c[2] - m) * k, m + (c[3] - m) * k }
end

function Theme.luma(c)
    return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)
end

-- WCAG contrast ratio of two colors.
function Theme.contrast(a, b)
    local function channel(v)
        v = v / 255
        return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
    end
    local function relative(c)
        return 0.2126 * channel(c[1]) + 0.7152 * channel(c[2]) + 0.0722 * channel(c[3])
    end
    local la, lb = relative(a), relative(b)
    if la < lb then la, lb = lb, la end
    return (la + 0.05) / (lb + 0.05)
end

-- The hue turned by 180° with the lightness kept: painted in night mode, the
-- inversion brings the original hue back on the inverted lightness.
function Theme.rotate(c)
    local sum = max(c[1], c[2], c[3]) + min(c[1], c[2], c[3])
    return { sum - c[1], sum - c[2], sum - c[3] }
end

-- The preview's approximation of the Kaleido 3 panel:
-- saturate(.42) contrast(.9) brightness(.965).
function Theme.kaleido(c)
    local s = 0.42
    local r, g, b = c[1], c[2], c[3]
    local out = {
        (0.213 + 0.787 * s) * r + (0.715 - 0.715 * s) * g + (0.072 - 0.072 * s) * b,
        (0.213 - 0.213 * s) * r + (0.715 + 0.285 * s) * g + (0.072 - 0.072 * s) * b,
        (0.213 - 0.213 * s) * r + (0.715 - 0.715 * s) * g + (0.072 + 0.928 * s) * b,
    }
    for i = 1, 3 do out[i] = clamp(((out[i] - 127.5) * 0.9 + 127.5) * 0.965) end
    return out
end

-- Sage at Medium is the look from before the theme: its exact constants.
local SAGE_MEDIUM = {
    tint = triple(0xe1eadc), card = triple(0xf2f3e9), card_line = triple(0xa8b19f), rail = triple(0xf0f1e8),
    rail_line = triple(0xafb8a7), glyph = triple(0x243f32), step = triple(0xf3f4eb), step_line = triple(0x9ca793),
    rail_icon = triple(0x435845),
}

-- A color as it shows at night with "Keep palette hues": turned, then
-- inverted by the screen.
local function painted(c)
    local turned = Theme.rotate(c)
    return { 255 - turned[1], 255 - turned[2], 255 - turned[3] }
end

-- Derived tokens of one palette at one intensity (theme-notes.md § Tokens).
local token_cache = {}
function Theme.tokens(palette_id, level_id)
    local palette = Theme.palettes[palette_id] or Theme.palettes.sage
    local level = level_by_id[level_id] or level_by_id.medium
    local key = palette.id .. ":" .. level.id
    local tokens = token_cache[key]
    if tokens then return tokens end
    local accent = saturate(palette.accent, level.sat)
    local tint = mix(WHITE, palette.tint, level.f)
    tokens = {
        palette = palette.id, level = level.id, gray = level.gray,
        accent = rounded(accent), tint = rounded(tint),
        card = rounded(mix(PAPER, tint, 0.45)), card_line = rounded(mix(tint, accent, 0.35)),
        rail = rounded(mix(PAPER, tint, 0.5)), rail_line = rounded(mix(tint, accent, 0.22)),
        glyph = rounded(mix(accent, INK, 0.6)),
        step = rounded(mix(PAPER, tint, 0.35)), step_line = rounded(mix(tint, accent, 0.4)),
        -- Additions approved on December 9.
        wash = rounded(mix(PAPER, tint, 0.3)),
        shelf = rounded(mix(WHITE, palette.tint, level.f + 1)),
        highlight = rounded(mix(WHITE, palette.tint, 2)),
    }
    tokens.rail_icon = tokens.accent
    if palette.id == "sage" and level.id == "medium" then
        for name, value in pairs(SAGE_MEDIUM) do tokens[name] = value end
    end
    -- Accent text (card and section labels): the accent, mixed toward ink
    -- just enough for 5:1 on paper and on a card. Fills, glyphs and
    -- every palette that already passes (Sage at Strong among them) keep the
    -- accent itself.
    local text, step = tokens.accent, 0
    while step < 20 and (Theme.contrast(text, PAPER) < 5 or Theme.contrast(text, tokens.card) < 5) do
        step = step + 1
        text = rounded(mix(tokens.accent, INK, step * 0.05))
    end
    tokens.text = text
    -- The same 5:1 floor as painted at night with "Keep palette hues": the
    -- turned hue after the inversion, on paper, a card and the wash. Only a
    -- few light-blue and pink accents step further toward ink.
    local function nightPasses(c)
        local p = painted(c)
        return Theme.contrast(p, painted(PAPER)) >= 5 and Theme.contrast(p, painted(tokens.card)) >= 5
            and Theme.contrast(p, painted(tokens.wash)) >= 5
    end
    while step < 20 and not nightPasses(text) do
        step = step + 1
        text = rounded(mix(tokens.accent, INK, step * 0.05))
    end
    tokens.night_text = text
    token_cache[key] = tokens
    return tokens
end

-- The sheet frame and rules every floating sheet paints (the reader sheets,
-- Home sheets, the Playback speed sheet and the Choose headphones dialog): one outline, one
-- header rule and one row rule. Without color they turn into their grays.
local EDGE, HEAD_LINE, ROW_LINE = triple(0x31382f), triple(0x8e9486), triple(0xc7cabd)
-- The other fixed neutrals every Fern family paints with, in one place: the
-- disabled gray, the sheets' soft offset shadow and the secondary button
-- (gray fill, small corners, its outline). Panel, sheets, popups and the Undo
-- read them from Theme.resolved() instead of their own literals.
local DISABLED, SHADOW, PAIR, PAIR_LINE = triple(0x999999), triple(0xc9cbc2), triple(0xf6f6ee), triple(0x94938b)
Theme.EDGE, Theme.HEAD_LINE, Theme.ROW_LINE = EDGE, HEAD_LINE, ROW_LINE
Theme.DISABLED, Theme.SHADOW, Theme.PAIR, Theme.PAIR_LINE = DISABLED, SHADOW, PAIR, PAIR_LINE
-- The reader sheets' quoted passage: a warm dark gray, a step lighter than ink.
local QUOTE = triple(0x4c4b47)
Theme.QUOTE = QUOTE

-- Neutral paper grays used when soft surfaces are off.
local NEUTRAL = {
    rail = triple(0xf1f1ed), rail_active = triple(0xe6e6e2), rail_line = triple(0xb4b5ad),
    card = triple(0xf3f3ef), card_line = triple(0xb4b5ad), step = triple(0xf4f4f0), step_line = triple(0xa2a39b),
}

-- ── Settings ────────────────────────────────────────────────────────────
local PREFIX = "kobo_theme_"
local ACCENT_ALL = { icons = true, rail = true, checks = true, labels = true }

Theme.defaults = {
    palette = "sage", intensity = "strong", press = "everywhere", accent = ACCENT_ALL, surfaces = true,
    night_hues = false, background = false, bars = false, shelves = false, highlight = false,
    contrast = false, night_palette = false,
}
-- Battery rows: stored for KoboBatteryIcon.lua under its own keys.
Theme.battery = {
    style = { key = "kobo_battery_style", default = "inside",
        values = { { "inside", _("Percentage inside") }, { "icon", _("Icon only") } } },
    contrast = { key = "kobo_battery_contrast", default = "split",
        values = { { "split", _("Split color") }, { "soft", _("Soft fill") }, { "outline", _("Outlined number") } } },
}

local function settings()
    return rawget(_G, "G_reader_settings")
end

local function read(key)
    local store = settings()
    if not store or not store.readSetting then return nil end
    return store:readSetting(key)
end

local function write(key, value)
    local store = settings()
    if not store then return end
    if value == nil and store.delSetting then store:delSetting(key) else store:saveSetting(key, value) end
end

local validate = {
    palette = function(v) return Theme.palettes[v] and v end,
    intensity = function(v) return level_by_id[v] and v end,
    press = function(v) return scope_by_id[v] and v end,
    night_palette = function(v) return Theme.palettes[v] and v or false end,
    accent = function(v)
        if type(v) ~= "table" then return nil end
        local out = {}
        for name in pairs(ACCENT_ALL) do out[name] = v[name] ~= false end
        return out
    end,
}

-- The value of a setting, or its default when unset or invalid.
function Theme.get(name)
    local default = Theme.defaults[name]
    local value = read(PREFIX .. name)
    if validate[name] then
        value = value ~= nil and validate[name](value)
        if value == nil or (value == false and name ~= "night_palette") then return default end
        return value
    end
    -- A switch reads only a stored true or false; anything else is the default.
    if type(default) == "boolean" and type(value) == "boolean" then return value end
    return default
end

local function same(a, b)
    if type(a) == "table" and type(b) == "table" then
        for name in pairs(ACCENT_ALL) do
            if (a[name] ~= false) ~= (b[name] ~= false) then return false end
        end
        return true
    end
    return a == b
end

Theme.generation = 0
local listeners = {}

-- Drop the resolved tokens (the settings were replaced behind this module).
function Theme.invalidate()
    Theme._resolved = nil
end

-- Called after every change, with the setting's name (nil for a reset).
function Theme.onChange(listener)
    listeners[#listeners + 1] = listener
end

local function changed(name)
    Theme.generation = Theme.generation + 1
    Theme._resolved = nil
    for _, listener in ipairs(listeners) do
        local ok, err = pcall(listener, name)
        if not ok then
            local got, logger = pcall(require, "logger")
            if got and logger.warn then logger.warn("Kobo theme: listener failed:", err) end
        end
    end
end

-- Store a setting; a default value clears its key. True when it changed.
function Theme.set(name, value)
    if Theme.defaults[name] == nil then return false end
    if validate[name] then
        local valid = validate[name](value)
        if valid == nil then return false end
        value = valid
    elseif type(Theme.defaults[name]) == "boolean" then
        value = value == true
    end
    if same(Theme.get(name), value) then return false end
    if same(value, Theme.defaults[name]) then value = nil end
    write(PREFIX .. name, value)
    changed(name)
    return true
end

function Theme.setAccent(part, on)
    local accent = {}
    for name, value in pairs(Theme.get("accent")) do accent[name] = value end
    if accent[part] == nil then return false end
    accent[part] = on and true or false
    return Theme.set("accent", accent)
end

function Theme.batteryGet(which)
    local entry = Theme.battery[which]
    local value = read(entry.key)
    for _, choice in ipairs(entry.values) do
        if choice[1] == value then return value end
    end
    return entry.default
end

function Theme.batterySet(which, value)
    local entry = Theme.battery[which]
    local valid = false
    for _, choice in ipairs(entry.values) do
        if choice[1] == value then valid = true end
    end
    if not valid or Theme.batteryGet(which) == value then return false end
    write(entry.key, value ~= entry.default and value or nil)
    changed("battery_" .. which)
    return true
end

-- True while every theme setting is at its default (the battery rows are not
-- part of the look that "Restore the default look" names).
function Theme.isDefault()
    for name, default in pairs(Theme.defaults) do
        if not same(Theme.get(name), default) then return false end
    end
    return true
end

function Theme.reset()
    if Theme.isDefault() then return false end
    for name in pairs(Theme.defaults) do write(PREFIX .. name, nil) end
    changed(nil)
    return true
end

-- The stored look, for the Undo after "Restore the default look": every
-- theme setting as stored (nil for an unset key), accents copied.
function Theme.snapshot()
    local saved = {}
    for name in pairs(Theme.defaults) do
        local value = Theme.get(name)
        if type(value) == "table" then
            local copy = {}
            for k, v in pairs(value) do copy[k] = v end
            value = copy
        end
        saved[name] = value
    end
    return saved
end

-- Put a snapshot back exactly. True when anything changed (one change
-- notice, like a reset).
function Theme.restore(saved)
    if type(saved) ~= "table" then return false end
    local any = false
    for name, default in pairs(Theme.defaults) do
        local value = saved[name]
        if value == nil then value = default end
        if not same(Theme.get(name), value) then
            any = true
            if same(value, default) then value = nil end
            write(PREFIX .. name, value)
        end
    end
    if any then changed(nil) end
    return any
end

-- ── Resolved tokens ─────────────────────────────────────────────────────
function Theme.night()
    local ok, Device = pcall(require, "device")
    local screen = ok and type(Device) == "table" and Device.screen
    return screen and screen.night_mode == true or false
end

-- The palette in use: the night palette in night mode, when one is chosen.
function Theme.activePalette(night)
    if night == nil then night = Theme.night() end
    local night_palette = Theme.get("night_palette")
    if night and night_palette then return night_palette end
    return Theme.get("palette")
end

-- Everything the consumers paint with, for the current settings and mode:
--   accent, icon, check, label, rail_mark, rail_icon, rail_glyph
--   tint, rail, rail_active, rail_line, card, card_line, step, step_line
--   paper (menu and sheet background), bar, bar_line (nil: plain white bars)
--   gray (press darkening, percent), shelf, highlight, wood
--   exact: the stock Sage look, for which the generated icon sets are used
function Theme.resolved()
    local night = Theme.night()
    local cache = Theme._resolved
    if cache and cache.night == night then return cache end
    local palette_id, level_id = Theme.activePalette(night), Theme.get("intensity")
    local t = Theme.tokens(palette_id, level_id)
    local accent, surfaces, boost = Theme.get("accent"), Theme.get("surfaces"), Theme.get("contrast")
    local function strong(c)
        return boost and rounded(mix(c, INK, 0.35)) or c
    end
    local r = {
        night = night, palette = palette_id, level = level_id, gray = t.gray,
        hues = night and Theme.get("night_hues"),
        wood = Theme.palettes[palette_id].wood,
        accent = strong(t.accent), tint = t.tint,
        icon = accent.icons and strong(t.accent) or INK,
        rail_icon = accent.icons and strong(t.rail_icon) or INK,
        rail_glyph = accent.icons and strong(t.glyph) or INK,
        check = accent.checks and strong(t.accent) or INK,
        label = accent.labels and strong((night and Theme.get("night_hues")) and t.night_text or t.text) or MUTED,
        rail_mark = accent.rail and strong(t.accent) or INK,
        rail = surfaces and t.rail or NEUTRAL.rail,
        rail_active = surfaces and t.tint or NEUTRAL.rail_active,
        rail_line = surfaces and t.rail_line or NEUTRAL.rail_line,
        card = surfaces and t.card or NEUTRAL.card,
        card_line = surfaces and t.card_line or NEUTRAL.card_line,
        step = surfaces and t.step or NEUTRAL.step,
        step_line = surfaces and t.step_line or NEUTRAL.step_line,
        paper = Theme.get("background") and t.wash or PAPER,
        shelf = t.shelf, highlight = t.highlight,
        edge = EDGE, head_line = HEAD_LINE, row_line = ROW_LINE,
        ink = INK, muted = MUTED, disabled = DISABLED, shadow = SHADOW, pair = PAIR, pair_line = PAIR_LINE,
        quote = QUOTE,
    }
    if Theme.get("bars") then r.bar, r.bar_line = t.tint, t.rail_line end
    -- The generated green, rail and rail-active glyph sets are this exact look.
    r.exact = palette_id == "sage" and level_id == "medium" and not boost and not r.hues
    Theme._resolved = r
    return r
end

-- The primary fill (a filled button with white text: the Playback speed sheet, the
-- Speed page and the Choose headphones dialog) for an accent triple: the accent mixed
-- toward ink in 5 % steps until white text on it reaches 5:1. At night with
-- "Keep palette hues" the fill as it shows after the inversion must reach
-- 5:1 against the inverted white text too. Returns a day-space triple of
-- whole numbers; the caller paints it through Theme.display like any token.
function Theme.primaryFill(accent)
    if type(accent) ~= "table" then accent = Theme.resolved().accent end
    local ok, r = pcall(Theme.resolved)
    local hues = ok and type(r) == "table" and r.hues
    local function passes(c)
        if Theme.contrast(WHITE, c) < 5 then return false end
        return not hues or Theme.contrast(painted(c), painted(WHITE)) >= 5
    end
    local c, step = rounded(accent), 0
    while step < 20 and not passes(c) do
        step = step + 1
        c = rounded(mix(accent, INK, step * 0.05))
    end
    return c
end

-- A token as painted: with "Keep palette hues" on, night mode gets the hue
-- turned so that the buffer's inversion restores it.
function Theme.display(c)
    local r = Theme.resolved()
    return r.hues and Theme.rotate(c) or c
end

-- The Blitbuffer color of a triple: RGB32 in color, its luma gray otherwise.
function Theme.color(c, rgb)
    local BB = require("ffi/blitbuffer")
    if rgb then
        c = Theme.display(c)
        return BB.ColorRGB32(c[1], c[2], c[3], 0xFF)
    end
    return BB.Color8(Theme.luma(c))
end

-- ── Press feedback ──────────────────────────────────────────────────────
-- zone: panel, sheet, popup, status or library (KoboPressFeedback's `zone`).
-- Returns whether the press is the color tint in that zone, the tint, and the
-- gray press opacity (0..1) used otherwise and without color.
-- The Playback speed sheet ("dial") and the Choose headphones dialog ("picker") are outside the
-- press-tint trial: they press in the gray under every scope, "Everywhere"
-- (the default) included, until the trial is decided.
local OUTSIDE_TRIAL = { dial = true, picker = true }
function Theme.pressScope(scope, zone)
    if OUTSIDE_TRIAL[zone] then return false end
    if scope == "everywhere" then return true end
    if scope == "menus" then return zone == "panel" or zone == "sheet" or zone == "popup" end
    if scope == "panel" then return zone == "panel" end
    return false
end

function Theme.press(zone)
    local r = Theme.resolved()
    return Theme.pressScope(Theme.get("press"), zone), Theme.display(r.tint), r.gray / 100
end

-- ── Icons ───────────────────────────────────────────────────────────────
-- The glyph set for a tone, or the color to paint the ink glyph with.
-- Tones: green (row icons), check, rail, rail-active.
local tone_token = { green = "icon", check = "check", rail = "rail_icon", ["rail-active"] = "rail_glyph" }
local tone_set = { green = "green", check = "green", rail = "rail", ["rail-active"] = "rail-active" }

function Theme.iconTone(tone)
    local token = tone_token[tone]
    if not token then return tone, nil end
    local r = Theme.resolved()
    local c = r[token]
    -- An accent switched off draws in ink: the ink set.
    if c == INK then return "ink", nil end
    if r.exact then return tone_set[tone], nil end
    return "ink", c
end

-- An ink glyph painted in a color: its alpha is the mask of a color blit.
-- Masks are kept per file and size; the color is applied at paint time.
local masks = {}
local Tinted

local function glyphMask(file, size)
    local key = file .. "@" .. size
    local mask = masks[key]
    if mask then return mask end
    local BB = require("ffi/blitbuffer")
    local IconWidget = require("ui/widget/iconwidget")
    local source = IconWidget:new{ file = file, width = size, height = size, alpha = true }
    source:_render()
    local image = source._bb
    local w, h = image:getWidth(), image:getHeight()
    mask = BB.new(w, h, BB.TYPE_BB8)
    mask:fill(BB.Color8(0))
    local has_alpha = image:getType() == BB.TYPE_BBRGB32 or image:getType() == BB.TYPE_BB8A
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            local pixel = image:getPixel(x, y)
            -- Without an alpha channel the glyph was flattened on white.
            local alpha = has_alpha and pixel.alpha or (0xFF - pixel:getColor8().a)
            if alpha > 0 then mask:setPixel(x, y, BB.Color8(alpha)) end
        end
    end
    source:free()
    masks[key] = mask
    return mask
end

-- A widget like the IconWidget it stands in for (size, paint, free, events).
function Theme.tintedIcon(file, size, tint)
    if not Tinted then
        Tinted = require("ui/widget/widget"):extend{}
        function Tinted:getSize()
            return { w = self.width, h = self.height }
        end
        function Tinted:paintTo(bb, x, y)
            local BB = require("ffi/blitbuffer")
            if bb:getType() ~= BB.TYPE_BBRGB32 then
                -- A grayscale target takes the color's gray.
                return bb:colorblitFrom(self.mask, x, y, 0, 0, self.width, self.height,
                    BB.Color8(Theme.luma(self.tint)))
            end
            local c = Theme.display(self.tint)
            bb:colorblitFromRGB32(self.mask, x, y, 0, 0, self.width, self.height,
                BB.ColorRGB32(c[1], c[2], c[3], 0xFF))
        end
        function Tinted:free() end -- the mask is shared
    end
    local mask = glyphMask(file, size)
    return Tinted:new{ mask = mask, tint = tint, width = mask:getWidth(), height = mask:getHeight() }
end

-- ── Bars ────────────────────────────────────────────────────────────────
local function paintBarPart(token, bb, x, y, w, h)
    local r = Theme.resolved()
    local c = r[token]
    if not c then return false end
    local BB = require("ffi/blitbuffer")
    local ok, Device = pcall(require, "device")
    local screen = ok and type(Device) == "table" and Device.screen
    -- At night the inverted tint would change hue: without "Keep palette hues"
    -- the bar takes the tint's gray.
    local rgb = screen and screen.isColorEnabled and screen:isColorEnabled() and bb:getType() == BB.TYPE_BBRGB32
        and (not r.night or r.hues)
    if rgb then
        c = Theme.display(c)
        bb:paintRectRGB32(x, y, w, h, BB.ColorRGB32(c[1], c[2], c[3], 0xFF))
    else
        local gray = Theme.luma(c)
        c = { gray, gray, gray }
        bb:paintRect(x, y, w, h, BB.Color8(gray))
    end
    return c
end

-- Paints the bar background in the palette color and returns that color as it
-- was given to the buffer (a triple). False when the bars are plain (the
-- setting is off): the caller keeps its own white.
function Theme.paintBar(bb, x, y, w, h)
    return paintBarPart("bar", bb, x, y, w, h)
end

-- The bar's divider in the palette's line color. False when the bars are plain.
function Theme.paintBarLine(bb, x, y, w, h)
    return paintBarPart("bar_line", bb, x, y, w, h)
end

-- ── Highlights ──────────────────────────────────────────────────────────
-- Each palette has a fixed pastel registered as a highlight color name, so a
-- stored highlight keeps its color when the palette changes later.
Theme.HIGHLIGHT_PREFIX = "fern-"

function Theme.highlightName(palette_id)
    return Theme.HIGHLIGHT_PREFIX .. (palette_id or Theme.get("palette"))
end

function Theme.highlightHex(palette_id)
    local c = Theme.tokens(palette_id, "medium").highlight
    return string.format("#%02X%02X%02X", c[1], c[2], c[3])
end

-- The color a new highlight takes: `current` is the book's color and
-- `fallback` the stock default (the global setting, else yellow or gray).
-- A color the reader picked for the book is kept; `picked` marks a pick that
-- is the stock default itself.
function Theme.highlightDefault(current, fallback, picked)
    local ours = type(current) == "string" and current:sub(1, #Theme.HIGHLIGHT_PREFIX) == Theme.HIGHLIGHT_PREFIX
    if not Theme.get("highlight") then
        if ours then return fallback end
        return current
    end
    if ours or current == nil or (current == fallback and not picked) then return Theme.highlightName() end
    return current
end

-- ── Battery ─────────────────────────────────────────────────────────────
-- The "Soft fill" tint of the battery mark (KoboBatteryIcon.lua's `softTint`
-- hook): the day tint and the night tone. The approved mark's sage (#c9d8c2)
-- is about 1.8 times the Sage tint, so every palette's fill is its tint at the
-- level's strength plus 0.8 (2 at most, to keep ink digits readable), and a
-- dark tone of the accent at night. Sage at Medium is the approved pair itself.
-- Always returns two triples of whole numbers from 0 to 255.
local SOFT_SAGE, SOFT_SAGE_NIGHT = triple(0xc9d8c2), triple(0x4d5e49)

function Theme.batterySoft()
    local level = level_by_id[Theme.get("intensity")]
    local f = min(level.f + 0.8, 2)
    local function approved(id)
        return id == "sage" and level.id == "medium"
    end
    local day_id, night_id = Theme.get("palette"), Theme.activePalette(true)
    local day, night = SOFT_SAGE, SOFT_SAGE_NIGHT
    if not approved(day_id) then day = rounded(mix(WHITE, Theme.palettes[day_id].tint, f)) end
    if not approved(night_id) then
        local t = Theme.tokens(night_id, level.id)
        night = rounded(mix(t.accent, t.tint, 0.12))
    end
    return { day[1], day[2], day[3] }, { night[1], night[2], night[3] }
end

Theme.mix, Theme.rounded, Theme.level, Theme.triple = mix, rounded, level_by_id, triple

package.loaded.kobo_theme = Theme
return Theme
