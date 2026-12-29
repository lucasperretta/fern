--[[
Fern theme: the single source of color tokens for the Kobo redesign (see
docs/menu-redesign/theme-notes.md).

Every consumer reads this module: the panel, the floating sheets, the bars, the shelves, the highlight default and the battery mark.
One instance is shared through package.loaded.kobo_theme, so a changed setting
is seen by the next paint of each of them without a restart.

Settings (G_reader_settings; an unset key means its default):
  kobo_theme_palette        palette id                            "sage"
  kobo_theme_intensity      medium | strong | vivid                "strong"
  kobo_theme_accent         { icons, rail, checks, labels }        all true
  kobo_theme_surfaces       tint the selected tab, cards, steppers true
  kobo_theme_background     soft wash behind menus and sheets      false
  kobo_theme_bars           palette color on the top/bottom bars   true
  kobo_theme_shelves        Home shelves follow the palette        true
  kobo_theme_highlight      new highlights use the palette pastel  true unless a global color is saved
  kobo_theme_contrast       darker tinted text and icons           false
  kobo_theme_night_color    Night palette id, false for shared     unset (same)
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
-- id, name, accent, tint (the selected surface at Medium). `wood` palettes keep the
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

-- Keep the full registry above for older choices and marks.
local grid = { "sage", "pistachio", "lavender", "rose", "ochre", "sky",
    "berry", "teal", "walnut", "pumpkin", "indigo", "oak" }
local standard = {}
for _, id in ipairs(grid) do standard[id] = true end

-- f scales the tint away from white, sat the accent's saturation.
Theme.levels = {
    { id = "medium", name = _("Medium"), f = 1, sat = 1,
        desc = _("The original sage strength. Gentle but visible.") },
    { id = "strong", name = _("Strong"), f = 1.5, sat = 1.12,
        desc = _("Recommended for pastels on color e-ink.") },
    { id = "vivid", name = _("Vivid"), f = 2, sat = 1.25,
        desc = _("Clearly colored cards and selected tab.") },
}
local level_by_id = {}
for i, level in ipairs(Theme.levels) do
    level.index = i
    level_by_id[level.id] = level
end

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

local night_shelf_oak = { 0x574535, 0x3d3027, 0x624d3b, 0x251e19, 0x2c231b }
local night_shelf_gray = { 0x494949, 0x333333, 0x555555, 0x222222, 0x262626 }

function Theme.shelfWood(id, row, night)
    local colors, drift = {}, (row - 1) % 3
    for i, value in ipairs(shelf_woods[id] or shelf_woods.oak) do
        local color = triple(value)
        if night then
            local oak, target = triple(shelf_woods.oak[i]), triple(night_shelf_oak[i])
            for channel = 1, 3 do
                color[channel] = target[channel] + (color[channel] - oak[channel]) * 0.35
            end
            color = rounded(color)
        end
        if drift == 1 then
            color = rounded(mix(color, shelf_warmth, night and 0.014 or 0.056))
        elseif drift == 2 then
            color = rounded(mix(color, { 0, 0, 0 }, 0.0384))
        end
        colors[i] = color
    end
    return colors
end

function Theme.shelfNightGrayscale()
    local colors = {}
    for i, color in ipairs(night_shelf_gray) do colors[i] = triple(color) end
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

-- A color as it shows at night after one hue rotation, then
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
    local accent = palette.custom and palette.accent or saturate(palette.accent, level.sat)
    local tint = mix(WHITE, palette.tint, level.f)
    if palette.custom then
        local strength = ({ medium = 0.16, strong = 0.24, vivid = 0.34 })[level.id]
        tint = mix(WHITE, palette.square, strength)
    end
    tokens = {
        palette = palette.id, level = level.id,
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
    -- The same 5:1 floor as painted in Night mode: the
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
Theme.HIGHLIGHT_PREFIX = "fern-"
local ACCENT_ALL = { icons = true, rail = true, checks = true, labels = true }

Theme.defaults = {
    palette = "sage", intensity = "strong", accent = ACCENT_ALL, surfaces = true,
    background = false, bars = true, shelves = true, highlight = true,
    contrast = false, night_palette = false, night_intensity = false, night_kept = false,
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

-- Names are independent of the RGB key. Editing a color never changes
-- the pastel registered for a highlight made with its earlier RGB value.
local function isHex(id)
    return type(id) == "string" and id:match("^#%x%x%x%x%x%x$")
end

local function register(id, name, wood)
    local square = triple(tonumber(id:sub(2), 16))
    local accent = square
    while Theme.contrast(accent, WHITE) < 4.5 do
        accent = rounded(mix(accent, { 0, 0, 0 }, 0.08))
    end
    Theme.palettes[id] = { id = id, name = name, custom = true, square = square, accent = accent,
        tint = rounded(mix(WHITE, square, 0.16)), wood = wood == true }
end

local function customList()
    local saved = read(PREFIX .. "colors")
    local list = {}
    if type(saved) == "table" then
        for _, entry in ipairs(saved) do
            if type(entry) == "table" and isHex(entry.id) and type(entry.name) == "string" then
                list[#list + 1] = entry
            end
        end
    end
    return list
end

-- The former Night keys stay untouched for rollback. A stored false in
-- the new key means the user shared or reset the palette after upgrading.
local function writeChoice(name, value)
    if name == "night_palette" then
        name = "night_color"
        if value == nil and read(PREFIX .. "night_palette") ~= nil then value = false end
    end
    write(PREFIX .. name, value)
end

local function firstCharacters(text, limit)
    for pos in text:gmatch("()[^\128-\191]") do
        if limit == 0 then return text:sub(1, pos - 1) end
        limit = limit - 1
    end
    return text
end

local function uniqueName(base, numbered)
    local used = {}
    local lower = require("util").stringLower or string.lower
    for _, palette in pairs(Theme.palettes) do used[lower(palette.name)] = true end
    base = firstCharacters(base, 24)
    if not numbered and not used[lower(base)] then return base end
    local i = numbered and 1 or 2
    while true do
        local suffix = " " .. i
        local name = firstCharacters(base, 24 - #suffix) .. suffix
        if not used[lower(name)] then return name end
        i = i + 1
    end
end

local function loadColors()
    local extra = read(PREFIX .. "night_extra")
    for _, entry in ipairs(customList()) do
        register(entry.id, entry.name, entry.wood)
        -- An earlier edit could move the selection into a square but leave
        -- its former name reserved by the obsolete overflow entry.
        if type(extra) == "table" and (extra.id == entry.id or
                (extra.name == entry.name and extra.id ~= read(PREFIX .. "night_color")
                    and extra.id ~= read(PREFIX .. "night_kept"))) then
            write(PREFIX .. "night_extra", nil)
            extra = nil
        end
    end
    -- A converted Night color can be used even when all twelve slots are taken.
    if type(extra) == "table" and isHex(extra.id) and type(extra.name) == "string"
            and not Theme.palettes[extra.id] then
        register(extra.id, extra.name, extra.wood)
        Theme.palettes[extra.id].unlisted = true
    end
    for i, key in ipairs{ "palette", "night_color", "night_kept", "day_other", "night_other" } do
        local id = read(PREFIX .. key)
        if isHex(id) and not Theme.palettes[id] then
            register(id, uniqueName(_("Custom"), true))
        end
    end
end
loadColors()

-- Earlier versions inverted an independently chosen Night palette by
-- default. Rotate its original accent once to preserve the hue the reader
-- actually saw. Write the selection last so an interrupted update can retry.
local function upgradeNight()
    if read(PREFIX .. "night_color") ~= nil then return end
    local old = read(PREFIX .. "night_palette")
    if not old then return end
    if isHex(old) and not Theme.palettes[old] then register(old, _("My color")) end
    local palette = Theme.palettes[old]
    if not palette then return end
    local level = read(PREFIX .. "intensity")
    if not level_by_id[level] then level = Theme.defaults.intensity end
    local id = old
    if read(PREFIX .. "night_hues") ~= true then
        local seen = Theme.rotate(Theme.tokens(old, level).accent)
        id = string.format("#%02x%02x%02x", unpack(seen))
        for _, key in ipairs(grid) do
            local c = Theme.tokens(key, level).accent
            if c[1] == seen[1] and c[2] == seen[2] and c[3] == seen[3] then
                id = key
                break
            end
        end
        local colors = customList()
        for _, entry in ipairs(colors) do
            if entry.id:lower() == id then id = entry.id; break end
        end
        if not Theme.palettes[id] then
            local label = require("ffi/util").template(_("%1 at night"), firstCharacters(palette.name, 15))
            label = uniqueName(label)
            local entry = { id = id, name = label, wood = palette.wood or nil }
            register(id, label, palette.wood)
            if #colors < 12 then
                colors[#colors + 1] = entry
                write(PREFIX .. "colors", colors)
            else
                write(PREFIX .. "night_extra", entry)
                Theme.palettes[id].unlisted = true
            end
        elseif palette.wood and not Theme.palettes[id].wood then
            -- Two choices can have the same RGB but different shelf material.
            -- Keep the user's existing color unchanged in Light mode.
            write(PREFIX .. "night_wood", id)
        end
    end
    write(PREFIX .. "night_intensity", level)
    writeChoice("night_palette", id)
end
upgradeNight()

local validate = {
    night_intensity = function(v) return level_by_id[v] and v or false end,
    night_kept = function(v) return Theme.palettes[v] and v or false end,
    palette = function(v) return Theme.palettes[v] and v end,
    intensity = function(v) return level_by_id[v] and v end,
    night_palette = function(v) return Theme.palettes[v] and v or false end,
    accent = function(v)
        if type(v) ~= "table" then return nil end
        local out = {}
        for name in pairs(ACCENT_ALL) do out[name] = v[name] ~= false end
        return out
    end,
}

-- An existing global highlight color counts as a choice until the reader
-- explicitly switches palette highlights on. Keep both switch answers.
local function defaultFor(name)
    if name == "highlight" then
        local color = read("highlight_color")
        if type(color) == "string" and color ~= "" and color:sub(1, #Theme.HIGHLIGHT_PREFIX) ~= Theme.HIGHLIGHT_PREFIX then
            return false
        end
    end
    return Theme.defaults[name]
end

-- The value of a setting, or its default when unset or invalid.
function Theme.get(name)
    local default = defaultFor(name)
    local value = read(PREFIX .. (name == "night_palette" and "night_color" or name))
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

-- A default value clears its key except for an explicit highlight choice.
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
    -- Before separate intensities existed the saved Night choice used the
    -- same strength as Light. Keep that strength when Light first changes.
    if name == "intensity" and Theme.separate() and not Theme.get("night_intensity") then
        write(PREFIX .. "night_intensity", Theme.get("intensity"))
    end
    if name ~= "highlight" and same(value, Theme.defaults[name]) then value = nil end
    writeChoice(name, value)
    changed(name)
    return true
end

-- The stock Night mode action already saved the change and requested its refresh.
function Theme.modeChanged()
    changed("night_palette")
end

function Theme.separate()
    return Theme.get("night_palette") ~= false
end

function Theme.activeLevel(night)
    if night == nil then night = Theme.night() end
    return night and Theme.separate() and Theme.get("night_intensity") or Theme.get("intensity")
end

function Theme.setSeparate(on)
    if on == Theme.separate() then return false end
    if on then
        if not Theme.get("night_intensity") then write(PREFIX .. "night_intensity", Theme.get("intensity")) end
        return Theme.set("night_palette", Theme.get("night_kept") or Theme.get("palette"))
    end
    write(PREFIX .. "night_kept", Theme.activePalette(true))
    write(PREFIX .. "night_intensity", Theme.activeLevel(true))
    return Theme.set("night_palette", false)
end

function Theme.grid()
    local list, seen = {}, {}
    local function add(id)
        if Theme.palettes[id] and not Theme.palettes[id].unlisted and not seen[id] then
            list[#list + 1], seen[id] = id, true
        end
    end
    for _, id in ipairs(grid) do add(id) end
    for _, entry in ipairs(customList()) do add(entry.id) end
    for i, key in ipairs{ "palette", "night_color", "night_kept", "day_other", "night_other" } do
        add(read(PREFIX .. key))
    end
    return list
end

local function remember(key, id)
    if standard[id] or Theme.palettes[id].unlisted then return end
    for _, entry in ipairs(customList()) do if entry.id == id then return end end
    write(PREFIX .. key .. "_other", id)
end

function Theme.choose(id)
    local night = Theme.night() and Theme.separate()
    local old = Theme.activePalette()
    if not Theme.palettes[id] or old == id then return false end
    local side = night and "night" or "day"
    remember(side, old)
    write(PREFIX .. side .. "_before", old)
    return Theme.set(night and "night_palette" or "palette", id)
end

function Theme.customColors()
    return customList()
end

local function replaceColor(was, id, colors, extra)
    local old = Theme.snapshot()
    if was and not Theme.palettes[was] then return false end
    if was and was ~= id then
        -- A deleted or edited color can still occur in a closed book.
        local pastels = read(PREFIX .. "pastels")
        local kept = {}
        if type(pastels) == "table" then
            for key, value in pairs(pastels) do if isHex(key) and isHex(value) then kept[key] = value end end
        end
        kept[was] = Theme.highlightHex(was)
        write(PREFIX .. "pastels", kept)
        for _, side in ipairs{ "day", "night" } do
            local key = side == "day" and "palette" or "night_palette"
            local before = read(PREFIX .. side .. "_before")
            local fallback = before ~= was and Theme.palettes[before] and before or Theme.defaults.palette
            if old[key] == was then old[key] = id or fallback end
            for _, suffix in ipairs{ "_before", "_other" } do
                local field = PREFIX .. side .. suffix
                if read(field) == was then write(field, id) end
            end
        end
        if old.night_kept == was then old.night_kept = id or false end
    end
    if extra then
        -- All twelve squares are occupied. Edit the selected Night color in place.
        write(PREFIX .. "night_extra", extra)
        register(id, extra.name, extra.wood)
        Theme.palettes[id].unlisted = true
    else
        write(PREFIX .. "colors", colors)
        if was and Theme.palettes[was].unlisted then write(PREFIX .. "night_extra", nil) end
        if id then register(id, colors[#colors].name, colors[#colors].wood) end
    end
    if not was then return Theme.choose(id) end
    if not Theme.restore(old) then changed(nil) end
    if was ~= id then Theme.palettes[was] = nil end
    return true
end

function Theme.saveColor(was, id, name)
    if not isHex(id) or type(name) ~= "string" then return false end
    if was and not (Theme.palettes[was] and Theme.palettes[was].custom) then return false end
    name = name:match("^%s*(.-)%s*$")
    if name == "" then return false, _("Write a name first.") end
    if was and was == id and Theme.palettes[was].name == name then return true end
    if select(2, name:gsub("[^\128-\191]", "")) > 24 then return false, _("Up to 24 characters") end
    local lower = require("util").stringLower or string.lower
    local choices = Theme.grid()
    local extra = read(PREFIX .. "night_extra")
    if type(extra) == "table" and Theme.palettes[extra.id] then choices[#choices + 1] = extra.id end
    for i, other in ipairs(choices) do
        local p = Theme.palettes[other]
        if other ~= was then
            if lower(name) == lower(p.name) then return false, _("Another color has this name.") end
            if other:lower() == id:lower() then
                return false, require("ffi/util").template(_("%1 is already this color."), p.name)
            end
        end
    end
    local colors = {}
    for _, entry in ipairs(customList()) do
        if entry.id ~= was then colors[#colors + 1] = entry end
    end
    id = id:lower()
    local entry = { id = id, name = name, wood = was == id and Theme.palettes[was].wood or nil }
    if #colors >= 12 then
        if was and Theme.palettes[was].unlisted then return replaceColor(was, id, colors, entry) end
        return false, _("You have room for 12 colors of your own.")
    end
    colors[#colors + 1] = entry
    return replaceColor(was, id, colors)
end

function Theme.deleteColor(id)
    local colors, removed = {}, false
    for _, entry in ipairs(customList()) do
        if entry.id == id then removed = true else colors[#colors + 1] = entry end
    end
    if not removed then return false end
    local saved, previous = Theme.snapshot(), customList()
    replaceColor(id, nil, colors)
    local generation = Theme.generation
    return function()
        if Theme.generation ~= generation then return false end
        write(PREFIX .. "colors", previous)
        loadColors()
        if not Theme.restore(saved) then changed(nil) end
        return true
    end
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
    for name in pairs(Theme.defaults) do
        if name ~= "night_kept" and name ~= "night_intensity"
                and not same(Theme.get(name), defaultFor(name)) then return false end
    end
    return true
end

function Theme.reset()
    if Theme.isDefault() then return false end
    remember("day", Theme.activePalette(false))
    local earlier = Theme.get("night_palette") or Theme.get("night_kept")
    if earlier then remember("night", earlier) end
    for name in pairs(Theme.defaults) do writeChoice(name, nil) end
    changed(nil)
    return true
end

-- An unset highlight switch follows the global color. Undo must distinguish
-- it from an explicit switch with the same value.
local function snapshotValue(name)
    if name == "highlight" then return read(PREFIX .. name) end
    return Theme.get(name)
end

-- The stored look for Undo, with the accents copied.
function Theme.snapshot()
    local saved = {}
    for name in pairs(Theme.defaults) do
        local value = snapshotValue(name)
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
        if name == "highlight" then default = nil end
        local value = saved[name]
        if value == nil then value = default end
        if not same(snapshotValue(name), value) then
            any = true
            if same(value, default) then value = nil end
            writeChoice(name, value)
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

-- Compare the colors the screen will show. The transform is its own
-- inverse, so the returned tokens still go through the normal painter.
local function readableColors(r, custom, surfaces)
    local function visible(c) return r.night and painted(c) or c end
    local paper, card, rail = visible(r.paper), visible(r.card), visible(r.rail)
    local far = r.night and WHITE or { 0, 0, 0 }
    local function adjust(color, toward, minimum, backgrounds)
        local from = visible(color)
        for i = 0, 20 do
            local c = rounded(mix(from, toward, i / 20))
            local ok = true
            for _, bg in ipairs(backgrounds) do
                if Theme.contrast(c, bg) < minimum then ok = false; break end
            end
            if ok then return i == 0 and color or visible(c) end
        end
        return visible(toward)
    end
    if custom then r.accent = adjust(r.accent, far, 4.5, { paper, card, rail }) end
    if surfaces then
        r.rail_active = adjust(r.rail_active, visible(r.accent), 1.2, { paper, card })
        if custom then r.tint = r.rail_active end
    end
    if not custom then return end
    local all = { paper, card, rail, visible(r.rail_active) }
    for _, key in ipairs{ "accent", "icon", "check", "rail_mark", "rail_icon", "rail_glyph" } do
        r[key] = adjust(r[key], far, 3, all)
    end
    for _, key in ipairs{ "rail_line", "step_line", "card_line" } do
        r[key] = adjust(r[key], far, 3, { paper, card })
    end
end

-- Everything the consumers paint with, for the current settings and mode:
--   accent, icon, check, label, rail_mark, rail_icon, rail_glyph
--   tint, rail, rail_active, rail_line, card, card_line, step, step_line
--   paper (menu and sheet background), bar, bar_line (nil: plain white bars)
--   shelf, highlight, wood
--   exact: the stock Sage look, for which the generated icon sets are used
function Theme.resolved()
    local night = Theme.night()
    local cache = Theme._resolved
    if cache and cache.night == night then return cache end
    local palette_id, level_id = Theme.activePalette(night), Theme.activeLevel(night)
    local t = Theme.tokens(palette_id, level_id)
    local accent, surfaces, boost = Theme.get("accent"), Theme.get("surfaces"), Theme.get("contrast")
    local function strong(c)
        return boost and rounded(mix(c, INK, 0.35)) or c
    end
    local r = {
        night = night, palette = palette_id, level = level_id,
        hues = night, -- Existing panel and sheet painters consume this flag.
        wood = Theme.palettes[palette_id].wood
            or (night and Theme.separate() and read(PREFIX .. "night_wood") == palette_id),
        accent = strong(t.accent), tint = t.tint,
        icon = accent.icons and strong(t.accent) or INK,
        rail_icon = accent.icons and strong(t.rail_icon) or INK,
        rail_glyph = accent.icons and strong(t.glyph) or INK,
        check = accent.checks and strong(t.accent) or INK,
        label = accent.labels and strong(night and t.night_text or t.text) or MUTED,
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
    local custom = Theme.palettes[palette_id].custom
    if custom or (night and surfaces) then readableColors(r, custom, surfaces) end
    if Theme.get("bars") then r.bar, r.bar_line = t.tint, t.rail_line end
    -- The generated green, rail and rail-active glyph sets are this exact look.
    r.exact = palette_id == "sage" and level_id == "medium" and not boost and not night
    Theme._resolved = r
    return r
end

-- The primary fill (a filled button with white text: the Playback speed sheet, the
-- Speed page and the Choose headphones dialog) for an accent triple: the accent mixed
-- toward ink in 5 % steps until white text on it reaches 5:1. In Night mode
-- the fill as it shows after the inversion must reach
-- 5:1 against the inverted white text too. Returns a day-space triple of
-- whole numbers; the caller paints it through Theme.display like any token.
function Theme.primaryFill(accent)
    if type(accent) ~= "table" then accent = Theme.resolved().accent end
    local ok, r = pcall(Theme.resolved)
    local night = ok and type(r) == "table" and r.night
    local function passes(c)
        if Theme.contrast(WHITE, c) < 5 then return false end
        return not night or Theme.contrast(painted(c), painted(WHITE)) >= 5
    end
    local c, step = rounded(accent), 0
    while step < 20 and not passes(c) do
        step = step + 1
        c = rounded(mix(accent, INK, step * 0.05))
    end
    return c
end

-- A token as painted: in Night mode the hue is
-- turned so that the buffer's inversion restores it.
function Theme.display(c)
    local r = Theme.resolved()
    return r.night and Theme.rotate(c) or c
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
    local rgb = screen and screen.isColorEnabled and screen:isColorEnabled() and bb:getType() == BB.TYPE_BBRGB32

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

function Theme.highlightName(palette_id)
    return Theme.HIGHLIGHT_PREFIX .. (palette_id or Theme.activePalette())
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
        if ours or current == nil then return fallback end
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
    -- The battery's Soft fill follows the intensity of its own mode.
    local night_level = Theme.activeLevel(true)
    if night_id ~= "sage" or night_level ~= "medium" then
        local t = Theme.tokens(night_id, night_level)
        night = rounded(mix(t.accent, t.tint, 0.12))
    end
    return { day[1], day[2], day[3] }, { night[1], night[2], night[3] }
end

Theme.mix, Theme.rounded, Theme.level, Theme.triple = mix, rounded, level_by_id, triple

package.loaded.kobo_theme = Theme
-- Hills cover artwork stays positive in both modes, like a book's own picture.
Theme.hills = {
    { 0xE3C993, 0x39291C, 0xAE7547, 0x75452F },
    { 0xBFD4CB, 0x162F2A, 0x779A8A, 0x33574F },
    { 0xD7CEDF, 0x2C2438, 0x9788A6, 0x574965 },
    { 0xE5BBA9, 0x381F1D, 0xBE7862, 0x7E423B },
    { 0xBED2DF, 0x182B42, 0x7193AA, 0x354F6A },
    { 0xD1D4A9, 0x242E18, 0x87925C, 0x4C5A34 },
}

return Theme
