-- run-host:
-- covers: patches/KoboTheme.lua
-- tier: everyday
-- The theme's colors and settings: the defaults and what a missing, unknown or damaged setting reads as,
-- storing and listeners, every palette at every intensity (contrast on paper, cards and at night), where
-- presses are tinted, the night palette, the primary fill, the contrast boost, the additions and the battery
-- rows' colors.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local check, eq, screen, store = T.check, T.eq, k.screen, k.settings
local color_screen = true
function screen.isColorEnabled() return color_screen end
local BB = require("ffi/blitbuffer")
-- How often the settings are written.
local writes = 0
for _, name in ipairs({ "saveSetting", "delSetting" }) do
    local write = G_reader_settings[name]
    G_reader_settings[name] = function(...) writes = writes + 1; return write(...) end
end
local function stored()
    local n = 0
    for _ in pairs(store) do n = n + 1 end
    return n
end
local function hex(c)
    if type(c) == "cdata" then
        c = c:getColorRGB32()
        return ("%02x%02x%02x"):format(c.r, c.g, c.b)
    end
    return ("%02x%02x%02x"):format(c[1], c[2], c[3])
end

local Theme = T.patch("KoboTheme")
eq(package.loaded.kobo_theme, Theme, "the theme is one shared instance")
eq(T.patch("KoboTheme"), Theme, "a second load returns the same instance")

-- ── Defaults and migration from no settings ─────────────────────────────
eq(Theme.get("palette"), "sage", "default palette")
eq(Theme.get("intensity"), "strong", "default intensity")
for _, name in ipairs({ "background", "contrast", "night_palette" }) do
    eq(Theme.get(name), false, "addition off by default: " .. name)
end
eq(Theme.get("surfaces"), true, "soft surfaces on by default")
for _, part in ipairs({ "icons", "rail", "checks", "labels" }) do
    eq(Theme.get("accent")[part], true, "accent on by default: " .. part)
end
eq(Theme.batteryGet("style"), "inside", "default battery style")
eq(Theme.batteryGet("contrast"), "split", "default number contrast")
check(Theme.isDefault(), "no settings is the default look")
eq(stored(), 0, "reading the defaults stores nothing")
eq(writes, 0, "reading the defaults writes nothing")

-- The default look is Sage at Strong: Medium barely shows the palette on the
-- Kaleido screen. Its tokens are the palette's Strong tokens.
local sage_strong = Theme.tokens("sage", "strong")
local default_tokens = {
    accent = sage_strong.accent, tint = sage_strong.tint, icon = sage_strong.accent, check = sage_strong.accent,
    label = sage_strong.accent, rail_mark = sage_strong.accent, rail_icon = sage_strong.rail_icon,
    rail_glyph = sage_strong.glyph, rail = sage_strong.rail, rail_active = sage_strong.tint,
    rail_line = sage_strong.rail_line, card = sage_strong.card, card_line = sage_strong.card_line,
    step = sage_strong.step, step_line = sage_strong.step_line, paper = Theme.PAPER,
}
local r = Theme.resolved()
for name, want in pairs(default_tokens) do eq(hex(r[name]), hex(want), "default token " .. name) end
check(not r.exact, "the default look is not the generated glyph look (that is Sage at Medium)")
eq(hex(r.bar), hex(sage_strong.tint), "bars follow the palette by default")
local set_name, tint = Theme.iconTone("green")
check(set_name == "ink" and hex(tint) == hex(r.icon), "default row glyphs are ink glyphs tinted at run time")
set_name, tint = Theme.iconTone("rail-active")
check(set_name == "ink" and tint ~= nil, "default rail glyphs are tinted at run time")
-- Sage at Medium is still the look from before the theme: its exact constants
-- and the generated glyph sets.
store.kobo_theme_intensity = "medium"
Theme.invalidate()
local today = {
    accent = "3c6252", tint = "e1eadc", icon = "3c6252", check = "3c6252", label = "3c6252", rail_mark = "3c6252",
    rail_icon = "435845", rail_glyph = "243f32", rail = "f0f1e8", rail_active = "e1eadc", rail_line = "afb8a7",
    card = "f2f3e9", card_line = "a8b19f", step = "f3f4eb", step_line = "9ca793", paper = "fffdf6",
}
r = Theme.resolved()
for name, want in pairs(today) do eq(hex(r[name]), want, "sage at medium token " .. name) end
check(r.exact, "sage at medium uses the generated glyph sets")
set_name, tint = Theme.iconTone("green")
check(set_name == "green" and tint == nil, "sage at medium row glyphs come from the green set")
set_name, tint = Theme.iconTone("rail-active")
check(set_name == "rail-active" and tint == nil, "sage at medium rail glyphs come from their set")
store.kobo_theme_intensity = nil
Theme.invalidate()
r = Theme.resolved()

-- Unknown or damaged values mean the default, and are not rewritten.
store.kobo_theme_palette, store.kobo_theme_intensity = "nope", 7
store.kobo_theme_accent, store.kobo_theme_night_color, store.kobo_theme_bars = "all", "nope", "yes"
store.kobo_battery_style, store.kobo_battery_contrast = "big", 3
Theme.invalidate()
eq(Theme.get("palette"), "sage", "unknown palette falls back")
eq(Theme.get("intensity"), "strong", "unknown intensity falls back")
eq(Theme.get("accent").icons, true, "damaged accent falls back")
eq(Theme.get("night_palette"), false, "unknown night palette falls back")
eq(Theme.get("bars"), true, "a non-boolean switch reads as its default")
check(Theme.isDefault(), "damaged settings are the default look")
eq(hex(Theme.resolved().accent), hex(sage_strong.accent), "damaged settings still resolve to the default look")
for key in pairs(store) do store[key] = nil end
-- Soft was removed: a stored Soft reads as the default and is not rewritten.
store.kobo_theme_intensity = "soft"
Theme.invalidate()
eq(Theme.get("intensity"), "strong", "a stored soft falls back to the default")
check(Theme.isDefault(), "a stored soft is the default look")
eq(store.kobo_theme_intensity, "soft", "a stored soft is not rewritten on read")
store.kobo_theme_intensity = nil
Theme.invalidate()
-- Every switch: a stored value that is not true or false reads as the default.
local damaged = { "yes", 1, 0, "true", "false", {} }
for name, default in pairs(Theme.defaults) do
    if type(default) == "boolean" and name ~= "night_palette" and name ~= "night_kept" and name ~= "night_intensity" then
        for _, value in ipairs(damaged) do
            store["kobo_theme_" .. name] = value
            eq(Theme.get(name), default, ("damaged %s = %s reads as the default"):format(name, tostring(value)))
            check(Theme.isDefault(), ("damaged %s = %s is the default look"):format(name, tostring(value)))
        end
        store["kobo_theme_" .. name] = not default
        eq(Theme.get(name), not default, "a stored " .. tostring(not default) .. " is read: " .. name)
        store["kobo_theme_" .. name] = nil
    end
end
store.kobo_theme_surfaces = "yes"
Theme.invalidate()
eq(hex(Theme.resolved().card), hex(sage_strong.card), "damaged surfaces keep the tinted cards")
store.kobo_theme_surfaces = nil
store.kobo_battery_style, store.kobo_battery_contrast = "big", 3
eq(Theme.batteryGet("style"), "inside", "unknown battery style falls back")
eq(Theme.batteryGet("contrast"), "split", "unknown number contrast falls back")
eq(writes, 0, "damaged settings are not rewritten on read")
for key in pairs(store) do store[key] = nil end
Theme.invalidate()

-- ── Storing ─────────────────────────────────────────────────────────────
local seen = {}
Theme.onChange(function(name) seen[#seen + 1] = name == nil and "reset" or name end)
local generation = Theme.generation
check(Theme.set("palette", "rose"), "a new palette is stored")
eq(store.kobo_theme_palette, "rose", "palette key")
eq(Theme.generation, generation + 1, "a change bumps the generation")
eq(seen[#seen], "palette", "listeners hear the changed setting")
check(not Theme.set("palette", "rose"), "the same value is not a change")
check(not Theme.set("palette", "nope"), "an unknown palette is refused")
eq(store.kobo_theme_palette, "rose", "a refused value leaves the setting alone")
check(not Theme.set("nonsense", true), "an unknown setting is refused")
check(Theme.set("palette", "sage"), "back to the default palette")
eq(store.kobo_theme_palette, nil, "a default value clears its key")
check(Theme.setAccent("rail", false), "one accent part switches off")
eq(Theme.get("accent").rail, false, "rail accent off")
eq(Theme.get("accent").icons, true, "the other accents stay on")
check(not Theme.isDefault(), "a changed accent is not the default look")
check(Theme.setAccent("rail", true), "accent part back on")
eq(store.kobo_theme_accent, nil, "all accents on clears the key")
Theme.set("intensity", "vivid"); Theme.set("bars", true); Theme.set("night_palette", "indigo")
check(Theme.reset(), "reset reports a change")
eq(seen[#seen], "reset", "listeners hear a reset")
check(Theme.isDefault() and stored() == 0, "reset clears every theme key")
check(not Theme.reset(), "resetting the default look changes nothing")

-- ── Every palette at every intensity ────────────────────────────────────
eq(#Theme.families, 4, "four families")
eq(#Theme.order, 28, "28 palettes")
eq(#Theme.levels, 3, "three intensities")
local level_ids = {}
for _, level in ipairs(Theme.levels) do level_ids[#level_ids + 1] = level.id end
eq(table.concat(level_ids, " "), "medium strong vivid", "the intensities, weakest first")
eq(#Theme.grid(), 12, "twelve squares")
for _, id in ipairs(Theme.grid()) do check(Theme.palettes[id], "square is a palette: " .. id) end
local wood = {}
for _, id in ipairs(Theme.order) do
    if Theme.palettes[id].wood then wood[#wood + 1] = id end
end
table.sort(wood)
eq(table.concat(wood, " "), "birch cherry oak walnut", "the wood palettes")

local token_names = { "accent", "tint", "card", "card_line", "rail", "rail_line", "glyph", "step", "step_line",
    "rail_icon", "wash", "shelf", "highlight" }
local function valid(c)
    if type(c) ~= "table" or #c ~= 3 then return false end
    for i = 1, 3 do
        if type(c[i]) ~= "number" or c[i] < 0 or c[i] > 255 or c[i] ~= math.floor(c[i]) then return false end
    end
    return true
end
local combinations = 0
for _, id in ipairs(Theme.order) do
    local previous
    for _, level in ipairs(Theme.levels) do
        combinations = combinations + 1
        local t = Theme.tokens(id, level.id)
        local where = id .. " at " .. level.id
        for _, name in ipairs(token_names) do check(valid(t[name]), where .. ": " .. name .. " is a color") end
        -- Text and icons in the accent stay readable on paper and on the tint.
        check(Theme.contrast(t.accent, Theme.PAPER) >= 4.5, where .. ": accent on paper " ..
            Theme.contrast(t.accent, Theme.PAPER))
        check(Theme.contrast(t.accent, t.card) >= 3, where .. ": accent on a card " .. Theme.contrast(t.accent, t.card))
        -- Accent text (card and section labels) keeps 5:1 on paper and on a card.
        check(Theme.contrast(t.text, Theme.PAPER) >= 5, where .. ": accent text on paper " ..
            Theme.contrast(t.text, Theme.PAPER))
        check(Theme.contrast(t.text, t.card) >= 5, where .. ": accent text on a card " ..
            Theme.contrast(t.text, t.card))
        -- And on the Background-tint wash.
        check(Theme.contrast(t.text, t.wash) >= 5, where .. ": accent text on the wash " ..
            Theme.contrast(t.text, t.wash))
        -- At night on the color screen: as painted (turned), then inverted.
        local function night(c)
            local turned = Theme.rotate(c)
            return { 255 - turned[1], 255 - turned[2], 255 - turned[3] }
        end
        for _, ground in ipairs({ { "paper", Theme.PAPER }, { "a card", t.card }, { "the wash", t.wash } }) do
            local ratio = Theme.contrast(night(t.night_text), night(ground[2]))
            check(ratio >= 5, where .. ": kept-hue accent text at night on " .. ground[1] .. " " .. ratio)
            ratio = Theme.contrast(night(t.accent), night(ground[2]))
            check(ratio >= 3, where .. ": kept-hue glyph at night on " .. ground[1] .. " " .. ratio)
        end
        check(Theme.luma(t.night_text) <= Theme.luma(t.text), where .. ": night text is never lighter than day text")
        check(Theme.contrast(t.glyph, t.tint) >= 4.5, where .. ": rail glyph on tint " .. Theme.contrast(t.glyph, t.tint))
        check(Theme.contrast(Theme.INK, t.tint) >= 7, where .. ": ink on tint " .. Theme.contrast(Theme.INK, t.tint))
        check(Theme.luma(t.tint) > Theme.luma(t.accent), where .. ": the tint is lighter than the accent")
        check(Theme.luma(t.wash) >= Theme.luma(t.tint), where .. ": the wash is lighter than the tint")
        -- Each step up is a stronger tint.
        if previous then
            check(Theme.luma(t.tint) < Theme.luma(previous.tint), where .. ": darker tint than the level below")
        end
        previous = t
        -- The highlight pastel does not depend on the intensity.
        eq(hex(t.highlight), hex(Theme.tokens(id, "medium").highlight), where .. ": fixed highlight pastel")
        -- Resolving the combination works as a whole.
        store.kobo_theme_palette, store.kobo_theme_intensity = id, level.id
        Theme.invalidate()
        local resolved = Theme.resolved()
        check(resolved.palette == id and resolved.level == level.id, where .. ": resolves")
        for _, name in ipairs({ "icon", "check", "label", "rail_mark", "rail", "rail_active", "card", "paper" }) do
            check(valid(resolved[name]), where .. ": resolved " .. name)
        end
        eq(resolved.exact, id == "sage" and level.id == "medium", where .. ": exact look only for the default")
    end
end
eq(combinations, 84, "28 palettes × 3 intensities")
store.kobo_theme_palette, store.kobo_theme_intensity = nil, nil
Theme.invalidate()
-- Medium is the palette's own tint; the documented Rose values.
eq(hex(Theme.tokens("rose", "medium").tint), hex(Theme.palettes.rose.tint), "medium is the palette tint")
eq(hex(Theme.tokens("oak", "medium").accent), "7a5532", "oak accent")
eq(hex(Theme.tokens("oak", "strong").tint), "e7d4b7", "oak strong tint (theme-notes table)")
eq(hex(Theme.tokens("oak", "vivid").tint), "dfc59f", "oak vivid tint (theme-notes table)")
eq(hex(Theme.tokens("oak", "medium").card), "f8f1e4", "oak card (theme-notes table)")
eq(hex(Theme.tokens("oak", "medium").card_line), "c6b198", "oak card line (theme-notes table)")
eq(hex(Theme.tokens("teal", "vivid").tint), "93d7d5", "teal vivid tint (theme-notes table)")

-- A non-default palette paints the ink glyph in its accent.
Theme.set("palette", "rose")
set_name, tint = Theme.iconTone("green")
check(set_name == "ink" and hex(tint) == hex(Theme.resolved().icon), "rose row glyphs are tinted ink glyphs")
Theme.setAccent("icons", false)
set_name, tint = Theme.iconTone("green")
check(set_name == "ink" and tint == nil, "icons accent off: plain ink glyphs")
eq(hex(Theme.resolved().check), hex(Theme.tokens("rose", "strong").accent), "checks keep their accent")
Theme.setAccent("labels", false)
eq(hex(Theme.resolved().label), hex(Theme.MUTED), "labels accent off: muted text")
Theme.set("surfaces", false)
eq(hex(Theme.resolved().rail), "f1f1ed", "soft surfaces off: neutral rail")
eq(hex(Theme.resolved().card), "f3f3ef", "soft surfaces off: neutral card")
local look = Theme.snapshot()
Theme.reset()
eq(Theme.get("surfaces"), true, "reset enables the default tint")
check(Theme.restore(look), "Undo restores the saved look")
eq(Theme.get("surfaces"), false, "Undo restores disabled tint")
eq(hex(Theme.resolved().card), "f3f3ef", "Undo restores the neutral card")
Theme.reset()

-- ── The former Press highlight ──────────────────────────────────────────
-- Its value stays in the file, unread: it never makes a look of its own, and the reset leaves it.
for _, scope in ipairs({ "off", "panel", "menus", "everywhere" }) do
    store.kobo_theme_press = scope
    Theme.invalidate()
    check(Theme.isDefault(), "a saved press highlight is not a changed look: " .. scope)
    eq(hex(Theme.resolved().accent), hex(sage_strong.accent), "and colors nothing: " .. scope)
    Theme.set("palette", "rose")
    check(not Theme.isDefault(), "a changed palette still is")
    Theme.reset()
    eq(store.kobo_theme_press, scope, "Restore the default look leaves the saved value: " .. scope)
end
store.kobo_theme_press = nil
Theme.invalidate()

-- ── Night palette ───────────────────────────────────────────────────────
screen.night_mode = true
Theme.invalidate()
eq(Theme.resolved().palette, "sage", "night without a night palette keeps the day palette")
check(Theme.resolved().night, "night is resolved")
Theme.set("night_palette", "indigo")
eq(Theme.activePalette(true), "indigo", "the night palette is used at night")
eq(Theme.activePalette(false), "sage", "the day palette is used by day")
eq(Theme.resolved().palette, "indigo", "night mode resolves the night palette")
eq(hex(Theme.resolved().accent), hex(Theme.tokens("indigo", "strong").accent), "night accent")
check(not Theme.resolved().exact, "the night palette is not the generated glyph look")
screen.night_mode = false
eq(Theme.resolved().palette, "sage", "leaving night mode switches back without a setting change")
eq(hex(Theme.resolved().accent), hex(sage_strong.accent), "day stays the default look")
screen.night_mode = true
eq(Theme.resolved().palette, "indigo", "and back again")
-- Night mode: the painted color is turned so the inversion restores it.
local turned = Theme.display(Theme.triple(0x3c6252))
local back = { 255 - turned[1], 255 - turned[2], 255 - turned[3] }
check(back[2] > back[1] and back[2] > back[3], "a kept hue is still green after the inversion: " .. hex(back))
screen.night_mode = false
eq(hex(Theme.display(Theme.triple(0x3c6252))), "3c6252", "day paints true colors with color enabled")
Theme.set("night_palette", false)
eq(store.kobo_theme_night_color, nil, "'Same as day' clears the night palette")
Theme.reset()
-- Kept hues at night: labels take the night-safe text, everything else is as by day.
Theme.set("palette", "lavender")
local lavender = Theme.tokens("lavender", "strong")
check(hex(lavender.night_text) ~= hex(lavender.text), "lavender's label steps darker for kept hues at night")
screen.night_mode = true
eq(hex(Theme.resolved().label), hex(lavender.night_text), "night with kept hues: the night-safe label")
eq(hex(Theme.resolved().icon), hex(lavender.accent), "night with kept hues: glyphs keep the accent")
screen.night_mode = false
eq(hex(Theme.resolved().label), hex(lavender.text), "day with kept hues on: the day label")
eq(hex(Theme.tokens("sage", "strong").night_text), hex(Theme.tokens("sage", "strong").text),
    "the default look is unchanged")
Theme.reset()

-- ── Primary fill (one rule for Playback speed, its page in the panel and Choose a device) ────
-- White text on the fill reaches 5:1 by day, and as painted at night with
-- a color screen (turned, then inverted). Day fills are the copies'
-- loop exactly; only a kept-hue night steps further.
do
    local function shown(c)
        local turned = Theme.rotate(c)
        return { 255 - turned[1], 255 - turned[2], 255 - turned[3] }
    end
    local function copies(a)
        local c, step = a, 0
        while step < 20 and Theme.contrast(Theme.WHITE, c) < 5 do
            step = step + 1
            c = Theme.mix(a, Theme.INK, step * 0.05)
        end
        return Theme.rounded(c)
    end
    check(type(Theme.primaryFill) == "function", "Theme.primaryFill exists")
    for _, id in ipairs(Theme.order) do
        for _, level in ipairs({ "medium", "strong", "vivid" }) do
            for _, boost in ipairs({ false, true }) do
                local where = ("%s at %s, contrast boost %s"):format(id, level, boost and "on" or "off")
                Theme.reset()
                Theme.set("palette", id); Theme.set("intensity", level); Theme.set("contrast", boost)
                screen.night_mode = false
                local accent = Theme.resolved().accent
                local day = Theme.primaryFill(accent)
                check(valid(day), where .. ": the primary fill is a color")
                check(Theme.contrast(Theme.WHITE, day) >= 5, where .. ": white on the primary fill by day " ..
                    Theme.contrast(Theme.WHITE, day))
                eq(hex(day), hex(copies(accent)), where .. ": the day fill is the copies' fill")
                screen.night_mode = true
                local night = Theme.primaryFill(Theme.resolved().accent)
                check(Theme.contrast(Theme.WHITE, night) >= 5, where .. ": the night fill still passes by day")
                local ratio = Theme.contrast(shown(night), shown(Theme.WHITE))
                check(ratio >= 5, where .. ": white on the primary fill at night with kept hues " .. ratio)
                check(Theme.luma(night) <= Theme.luma(day), where .. ": the night fill is never lighter")
                screen.night_mode = false
            end
        end
    end
    Theme.reset()
    eq(hex(Theme.primaryFill(Theme.triple(0x3c6252))), "3c6252", "the default pine is its own primary fill")
    eq(hex(Theme.primaryFill()), hex(Theme.primaryFill(Theme.resolved().accent)),
        "without an accent: the resolved accent")
end

-- ── E-ink contrast boost ────────────────────────────────────────────────
for _, id in ipairs({ "sage", "butter", "sky", "oak" }) do
    Theme.reset(); Theme.set("palette", id)
    local plain = Theme.resolved()
    local accent, icon, label, card = plain.accent, plain.icon, plain.label, plain.card
    Theme.set("contrast", true)
    local boosted = Theme.resolved()
    check(Theme.luma(boosted.accent) < Theme.luma(accent), id .. ": boosted accent is darker")
    check(Theme.contrast(boosted.icon, Theme.PAPER) > Theme.contrast(icon, Theme.PAPER), id .. ": boosted icons")
    check(Theme.contrast(boosted.label, Theme.PAPER) > Theme.contrast(label, Theme.PAPER), id .. ": boosted labels")
    eq(hex(boosted.card), hex(card), id .. ": the boost leaves surfaces alone")
    check(not boosted.exact, id .. ": a boosted look is painted, not the generated sets")
end
Theme.reset()

-- ── Additions ───────────────────────────────────────────────────────────
Theme.set("palette", "sky")
eq(hex(Theme.resolved().paper), "fffdf6", "background tint off: paper")
Theme.set("background", true)
eq(hex(Theme.resolved().paper), hex(Theme.tokens("sky", "strong").wash), "background tint on: the palette wash")
check(Theme.luma(Theme.resolved().paper) > 235, "the wash stays a light paper")
local painted = {}
local target = {
    getType = function() return BB.TYPE_BBRGB32 end,
    paintRectRGB32 = function(_, x, y, w, h, c) painted[#painted + 1] = { "rgb", x, y, w, h, c } end,
    paintRect = function(_, x, y, w, h, c) painted[#painted + 1] = { "gray", x, y, w, h, c } end,
}
Theme.set("bars", false)
check(Theme.paintBar(target, 1, 2, 3, 4) == false and #painted == 0, "bars off: the caller keeps its white")
check(Theme.paintBarLine(target, 1, 2, 3, 4) == false and #painted == 0, "bars off: the caller keeps its divider")
Theme.set("bars", true)
local sky_tint = Theme.tokens("sky", "strong").tint
local bar = Theme.paintBar(target, 1, 2, 3, 4)
check(valid(bar) and hex(bar) == hex(sky_tint), "bars on: painted, and the painted color is returned")
eq(painted[1][1], "rgb", "a color screen takes the palette color")
eq(hex(painted[1][6]), hex(sky_tint), "the bar is the palette tint")
local line = Theme.paintBarLine(target, 1, 5, 3, 1)
check(valid(line) and hex(line) == hex(Theme.tokens("sky", "strong").rail_line), "the divider is the palette line")
check(Theme.luma(line) < Theme.luma(bar), "the divider is darker than the bar")
painted = {}
color_screen = false
bar = Theme.paintBar(target, 1, 2, 3, 4)
eq(painted[1][1], "gray", "without color the bar takes the tint's gray")
check(bar[1] == Theme.luma(sky_tint) and bar[1] == bar[2] and bar[2] == bar[3] and painted[1][6].a == bar[1],
    "the returned color is that gray")
color_screen, screen.night_mode = true, true
bar = Theme.paintBar(target, 1, 2, 3, 4)
eq(painted[2][1], "rgb", "Night mode keeps the bar color")
eq(hex(bar), hex(Theme.rotate(sky_tint)), "night with kept hues: the hue is turned for the inversion")
screen.night_mode = false
Theme.reset()

-- ── Battery rows ────────────────────────────────────────────────────────
check(Theme.batterySet("style", "icon"), "battery style is stored")
eq(store.kobo_battery_style, "icon", "the battery mark's own key")
eq(Theme.batteryGet("style"), "icon", "battery style reads back")
eq(seen[#seen], "battery_style", "listeners hear a battery change")
check(not Theme.batterySet("style", "huge"), "an unknown style is refused")
check(Theme.batterySet("style", "inside"), "back to percentage inside")
eq(store.kobo_battery_style, nil, "the default style clears its key")
for _, value in ipairs({ "soft", "outline" }) do
    check(Theme.batterySet("contrast", value), "number contrast " .. value)
    eq(store.kobo_battery_contrast, value, "number contrast key")
end
check(Theme.batterySet("contrast", "split"), "back to split color")
eq(store.kobo_battery_contrast, nil, "the default contrast clears its key")
check(Theme.isDefault(), "the battery rows are not part of the default look")
-- Soft fill: Sage at Medium is the mark's approved pair; every other look
-- gives its own tint and night tone. The hook always returns two triples of
-- whole numbers from 0 to 255 (the mark's contract). The default look is
-- Strong, so the approved pair is checked at Medium.
local default_soft = Theme.batterySoft()
check(valid(default_soft) and hex(default_soft) ~= "c9d8c2", "the default look (Strong) has its own soft fill")
Theme.set("intensity", "medium")
local soft_day, soft_night_default = Theme.batterySoft()
check(valid(soft_day) and hex(soft_day) == "c9d8c2", "the default look keeps the approved soft fill")
check(valid(soft_night_default) and hex(soft_night_default) == "4d5e49", "the default look keeps the approved night tone")
soft_day[1] = 0
eq(hex((Theme.batterySoft())), "c9d8c2", "a caller cannot change the approved pair")
Theme.set("intensity", "strong")
local soft_sage = Theme.batterySoft()
check(valid(soft_sage), "sage at Strong has its own soft fill")
Theme.set("intensity", "medium")
Theme.set("palette", "rose")
local soft_rose, soft_rose_night = Theme.batterySoft()
check(valid(soft_rose) and valid(soft_rose_night), "soft fill colors")
check(hex(soft_rose) ~= hex(soft_sage), "the soft fill follows the palette")
check(Theme.luma(soft_rose) < Theme.luma(Theme.tokens("rose", "medium").tint), "the soft fill is stronger than the tint")
local previous_soft
for _, level in ipairs(Theme.levels) do
    Theme.set("intensity", level.id)
    for _, id in ipairs(Theme.order) do
        Theme.set("palette", id)
        for _, night_id in ipairs({ false, "indigo", "sage" }) do
            Theme.set("night_palette", night_id)
            local results = { Theme.batterySoft() }
            eq(#results, 2, id .. " at " .. level.id .. ": the hook returns the day and night colors")
            check(valid(results[1]) and valid(results[2]), id .. " at " .. level.id .. ": two triples from 0 to 255")
        end
        Theme.set("night_palette", false)
        local day = Theme.batterySoft()
        check(Theme.contrast(Theme.INK, day) >= 7, id .. " at " .. level.id .. ": ink digits on the soft fill "
            .. Theme.contrast(Theme.INK, day))
    end
    Theme.set("palette", "rose")
    local day = Theme.batterySoft()
    if previous_soft then check(Theme.luma(day) <= Theme.luma(previous_soft), level.id .. ": never a weaker fill") end
    previous_soft = day
end
Theme.set("night_palette", "indigo")
local _, soft_night = Theme.batterySoft()
check(hex(soft_night) ~= hex(soft_rose_night), "the night soft fill follows the night palette")
check(Theme.luma(soft_night) < 120, "the night soft fill is a dark tone")
Theme.reset()

T.finish()
