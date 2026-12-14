-- LuaJIT tests/kobo-theme.lua <patches directory>
-- run-host: {patches}
-- Host checks for the theme (Settings › Theme & colors): KoboTheme.lua, its
-- stock-module consumers (2-kobo-theme.lua: reader footer and highlights) and
-- the Fern name (2-fern-name.lua). Everything else is a stub: nothing here
-- touches a device, a book or a settings file.
local patches = assert(arg[1], "usage: luajit tests/kobo-theme.lua patches")
if patches:sub(-1) ~= "/" then patches = patches .. "/" end
local mods = package.loaded

local failures, checks = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then
        failures = failures + 1
        print("FAIL " .. tostring(message))
    end
end
local function eq(a, b, message)
    check(a == b, ("%s: got %s, want %s"):format(message, tostring(a), tostring(b)))
end
local function hex(c)
    return ("%02x%02x%02x"):format(c[1], c[2], c[3])
end

-- ── Stubs ───────────────────────────────────────────────────────────────
local store, writes = {}, 0
G_reader_settings = {
    readSetting = function(_, key, default)
        if store[key] == nil then return default end
        return store[key]
    end,
    saveSetting = function(_, key, value) store[key] = value; writes = writes + 1 end,
    delSetting = function(_, key) store[key] = nil; writes = writes + 1 end,
    isTrue = function(_, key) return store[key] == true end,
    nilOrTrue = function(_, key) return store[key] ~= false end,
    has = function(_, key) return store[key] ~= nil end,
}
local function stored()
    local n = 0
    for _ in pairs(store) do n = n + 1 end
    return n
end

local screen = { night_mode = false, color = true }
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(n) return n * 3 end
mods["device"] = { screen = screen }
mods["gettext"] = setmetatable({}, { __call = function(_, text) return text end })
mods["ffi/util"] = { template = function(text, ...)
    local args = { ... }
    return (text:gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
end }
local BB = {
    TYPE_BBRGB32 = 5, HIGHLIGHT_COLORS = { yellow = "#FFFF33", blue = "#0066FF" },
    Color8 = function(v) return { gray = v } end,
    ColorRGB32 = function(r, g, b) return { r, g, b } end,
}
mods["ffi/blitbuffer"] = BB

local Theme = dofile(patches .. "KoboTheme.lua")
eq(mods.kobo_theme, Theme, "the theme is one shared instance")
eq(dofile(patches .. "KoboTheme.lua"), Theme, "a second load returns the same instance")

-- ── Defaults and migration from no settings ─────────────────────────────
eq(Theme.get("palette"), "sage", "default palette")
eq(Theme.get("intensity"), "strong", "default intensity")
eq(Theme.get("press"), "everywhere", "default press scope")
for _, name in ipairs({ "background", "bars", "shelves", "highlight", "contrast", "night_hues", "night_palette" }) do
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
eq(r.bar, nil, "bars are plain by default")
eq(r.gray, 15, "default gray press is 15%")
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
eq(r.gray, 10, "medium gray press is 10%")
set_name, tint = Theme.iconTone("green")
check(set_name == "green" and tint == nil, "sage at medium row glyphs come from the green set")
set_name, tint = Theme.iconTone("rail-active")
check(set_name == "rail-active" and tint == nil, "sage at medium rail glyphs come from their set")
store.kobo_theme_intensity = nil
Theme.invalidate()
r = Theme.resolved()

-- Unknown or damaged values mean the default, and are not rewritten.
store.kobo_theme_palette, store.kobo_theme_intensity, store.kobo_theme_press = "nope", 7, "somewhere"
store.kobo_theme_accent, store.kobo_theme_night_palette, store.kobo_theme_bars = "all", "nope", "yes"
store.kobo_battery_style, store.kobo_battery_contrast = "big", 3
Theme.invalidate()
eq(Theme.get("palette"), "sage", "unknown palette falls back")
eq(Theme.get("intensity"), "strong", "unknown intensity falls back")
eq(Theme.get("press"), "everywhere", "unknown scope falls back")
eq(Theme.get("accent").icons, true, "damaged accent falls back")
eq(Theme.get("night_palette"), false, "unknown night palette falls back")
eq(Theme.get("bars"), false, "a non-boolean switch reads as its default")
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
    if type(default) == "boolean" and name ~= "night_palette" then -- night_palette is a palette id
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
eq(#Theme.quick, 8, "eight quick chips")
for _, id in ipairs(Theme.quick) do check(Theme.palettes[id], "quick chip is a palette: " .. id) end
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
        eq(t.gray, level.gray, where .. ": gray press opacity")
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
        -- At night with "Keep palette hues": as painted (turned), then inverted.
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

-- ── Where colors apply ──────────────────────────────────────────────────
-- The speed dial and the headphone picker are outside the press-tint trial:
-- gray under every scope, the default "everywhere" included.
local zones = { "panel", "sheet", "popup", "status", "library", "dial", "picker" }
local scope_rules = {
    everywhere = { panel = true, sheet = true, popup = true, status = true, library = true, dial = false,
        picker = false },
    menus = { panel = true, sheet = true, popup = true, status = false, library = false, dial = false,
        picker = false },
    panel = { panel = true, sheet = false, popup = false, status = false, library = false, dial = false,
        picker = false },
    off = { panel = false, sheet = false, popup = false, status = false, library = false, dial = false,
        picker = false },
}
eq(#Theme.scopes, 4, "four scopes")
for _, scope in ipairs(Theme.scopes) do
    check(scope_rules[scope.id], "known scope " .. tostring(scope.id))
end
for scope, rules in pairs(scope_rules) do
    Theme.set("press", scope)
    for _, zone in ipairs(zones) do
        local tinted, color, gray = Theme.press(zone)
        eq(tinted, rules[zone], ("scope %s in %s"):format(scope, zone))
        eq(hex(color), hex(sage_strong.tint), "the press tint is the palette tint")
        eq(gray, 0.15, "the gray press keeps the level's opacity")
    end
    eq(Theme.press(nil), scope == "everywhere", "a consumer without a zone tints only with 'everywhere': " .. scope)
end
Theme.set("press", "off")
Theme.set("intensity", "vivid")
local _, _, vivid_gray = Theme.press("panel")
eq(vivid_gray, 0.20, "vivid gray press is 20%")
Theme.reset()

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
-- Keep palette hues: the painted color is turned so the inversion restores it.
eq(hex(Theme.display(Theme.triple(0x3c6252))), "3c6252", "without 'Keep palette hues' colors paint as they are")
Theme.set("night_hues", true)
local turned = Theme.display(Theme.triple(0x3c6252))
local back = { 255 - turned[1], 255 - turned[2], 255 - turned[3] }
check(back[2] > back[1] and back[2] > back[3], "a kept hue is still green after the inversion: " .. hex(back))
screen.night_mode = false
eq(hex(Theme.display(Theme.triple(0x3c6252))), "3c6252", "day paints true colors with 'Keep palette hues' on")
Theme.set("night_palette", false)
eq(store.kobo_theme_night_palette, nil, "'Same as day' clears the night palette")
Theme.reset()
-- Kept hues at night: labels take the night-safe text, everything else is as by day.
Theme.set("palette", "lavender")
local lavender = Theme.tokens("lavender", "strong")
check(hex(lavender.night_text) ~= hex(lavender.text), "lavender's label steps darker for kept hues at night")
screen.night_mode = true
eq(hex(Theme.resolved().label), hex(lavender.text), "night without kept hues: the day label")
Theme.set("night_hues", true)
eq(hex(Theme.resolved().label), hex(lavender.night_text), "night with kept hues: the night-safe label")
eq(hex(Theme.resolved().icon), hex(lavender.accent), "night with kept hues: glyphs keep the accent")
screen.night_mode = false
eq(hex(Theme.resolved().label), hex(lavender.text), "day with kept hues on: the day label")
eq(hex(Theme.tokens("sage", "strong").night_text), hex(Theme.tokens("sage", "strong").text),
    "the default look is unchanged")
Theme.reset()

-- ── Primary fill (one rule for the speed dial, Speed page and picker) ────
-- White text on the fill reaches 5:1 by day, and as painted at night with
-- "Keep palette hues" (turned, then inverted). Day fills are the copies'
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
                Theme.set("night_hues", true)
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
screen.color = false
bar = Theme.paintBar(target, 1, 2, 3, 4)
eq(painted[1][1], "gray", "without color the bar takes the tint's gray")
check(bar[1] == Theme.luma(sky_tint) and bar[1] == bar[2] and bar[2] == bar[3] and painted[1][6].gray == bar[1],
    "the returned color is that gray")
screen.color, screen.night_mode = true, true
Theme.paintBar(target, 1, 2, 3, 4)
eq(painted[2][1], "gray", "night without kept hues: gray bar")
Theme.set("night_hues", true)
bar = Theme.paintBar(target, 1, 2, 3, 4)
eq(painted[3][1], "rgb", "night with kept hues: color bar")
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

-- ── Stock consumers: reader footer and highlights ───────────────────────
local Footer = { calls = 0 }
function Footer:updateFooterContainer()
    self.calls = self.calls + 1
    local frame = { background = "white", painted = {} }
    function frame:getSize() return { w = 100, h = 20 } end
    function frame:paintTo(bb, x, y) self.painted[#self.painted + 1] = { background = self.background, x = x, y = y } end
    self.footer_content = frame
end
mods["apps/reader/modules/readerfooter"] = Footer

local Highlight = {
    highlight_colors = { { "Yellow", "yellow" }, { "Blue", "blue" } },
    _fallback_color = "yellow",
}
function Highlight:getHighlightColorString(name)
    for _, color in ipairs(self.highlight_colors) do
        if color[2] == name then return color[1] end
    end
    return name
end
function Highlight:onReadSettings(config)
    self.view.highlight.saved_color = config:readSetting("highlight_color")
        or G_reader_settings:readSetting("highlight_color") or self.view.highlight.saved_color
end
function Highlight:onSaveSettings()
    self.ui.doc_settings:saveSetting("highlight_color", self.view.highlight.saved_color)
end
function Highlight:setSelectionColor() self.selection = self.view.highlight.saved_color end
-- Stock's Highlights menu: the style rows, then the color row whose long press
-- saves the book's color as the default for new books.
function Highlight:addToMainMenu(menu_items)
    local rows = {}
    menu_items.highlight_options = { sub_item_table = rows }
    rows[1] = { hold_callback = function(menu) menu.style_held = true end }
    rows[2] = {
        callback = function() end,
        hold_callback = function(menu)
            G_reader_settings:saveSetting("highlight_color", self.view.highlight.saved_color)
            menu:updateItems()
        end,
    }
end
mods["apps/reader/modules/readerhighlight"] = Highlight

local function book(doc)
    doc = doc or {}
    local settings = {
        data = doc,
        readSetting = function(self, key) return self.data[key] end,
        saveSetting = function(self, key, value) self.data[key] = value end,
        delSetting = function(self, key) self.data[key] = nil end,
    }
    local reader = setmetatable({
        view = { highlight = { saved_color = "yellow" } },
        ui = { doc_settings = settings }, document = {},
    }, { __index = Highlight })
    return reader, settings
end

-- The battery mark's module loads with the Status Bar, after this patch.
local ticks = {}
mods["ui/uimanager"] = { nextTick = function(_, fn) ticks[#ticks + 1] = fn end }
mods.kobo_battery_icon = nil
store.highlight_color = "fern-sky"
local Stock = dofile(patches .. "2-kobo-theme.lua")
eq(store.highlight_color, nil, "a pastel saved as the global default before is cleared")

-- Battery mark: its Soft fill hook is the theme's.
eq(#ticks, 1, "the battery hook waits for the first UI tick when the mark is not loaded yet")
local mark = { palette = { soft = { 0xC9, 0xD8, 0xC2 } } }
mods.kobo_battery_icon = mark
ticks[1]()
eq(mark.softTint, Theme.batterySoft, "the mark's Soft fill asks the theme")
Theme.set("intensity", "medium")
check(select("#", mark.softTint()) == 2 and hex((mark.softTint())) == "c9d8c2", "sage at medium: the mark's own sage")
Theme.reset()
mark.softTint = nil
Theme.set("palette", "rose")
eq(mark.softTint, Theme.batterySoft, "a theme change re-checks the hook")
eq(hex((mark.softTint())), hex((Theme.batterySoft())), "the mark gets the palette's soft fill")
Theme.reset()

-- Footer.
local footer = setmetatable({}, { __index = Footer })
footer:updateFooterContainer()
local frame = footer.footer_content
painted = {}
frame:paintTo(target, 5, 6)
check(frame.painted[1].background == "white" and #painted == 0, "bars off: the stock footer paint, on white")
Theme.set("bars", true); Theme.set("palette", "teal")
frame:paintTo(target, 5, 6)
check(#painted == 1 and hex(painted[1][6]) == hex(Theme.tokens("teal", "strong").tint), "bars on: footer on the tint")
check(painted[1][2] == 5 and painted[1][3] == 6 and painted[1][4] == 100 and painted[1][5] == 20, "the footer's own box")
eq(frame.painted[2].background, nil, "the frame paints no white over the tint")
eq(frame.background, "white", "the frame's background is put back")
Theme.set("bars", false)
frame:paintTo(target, 5, 6)
eq(frame.painted[3].background, "white", "bars off again: live, on white")
Stock.colorFooter(frame)
frame:paintTo(target, 5, 6)
eq(#frame.painted, 4, "a footer frame is wrapped once")
Theme.reset()

-- The progress bar's white track shows the bar color; fill, border and the
-- thin style's gray track keep theirs. A small pixel canvas stands in for the
-- screen and a stock-like progress bar for the footer's.
do
    BB.COLOR_WHITE = { gray = 0xFF }
    local function canvas(w, h)
        local pixels = {}
        local bb = {}
        function bb:getType() return BB.TYPE_BBRGB32 end
        function bb:getWidth() return w end
        function bb:getHeight() return h end
        function bb:setPixel(x, y, c)
            pixels[y * w + x] = c.gray and { c.gray, c.gray, c.gray } or { c[1], c[2], c[3] }
        end
        function bb:getPixel(x, y)
            local c = pixels[y * w + x]
            return { r = c[1], g = c[2], b = c[3] }
        end
        function bb:paintRect(x, y, rw, rh, c)
            for py = y, y + rh - 1 do
                for px = x, x + rw - 1 do self:setPixel(px, py, c) end
            end
        end
        bb.paintRectRGB32 = bb.paintRect
        function bb:at(x, y) return hex(pixels[y * w + x]) end
        bb:paintRect(0, 0, w, h, { gray = 0x40 })
        return bb
    end
    -- Border, white track inside it, then the fill (inset by the margin) over
    -- its first 6 pixels, as stock's rounded style paints them.
    local track = { bgcolor = BB.COLOR_WHITE, margin_h = 1, margin_v = 0, bordersize = 1,
        fillcolor = { gray = 0x55 }, bordercolor = { gray = 0 } }
    function track:getSize() return { w = 20, h = 6 } end
    function track:paintTo(bb, x, y)
        bb:paintRect(x, y, 20, 6, self.bordercolor)
        bb:paintRect(x + 1, y + 1, 18, 4, self.bgcolor)
        bb:paintRect(x + 2, y + 2, 6, 2, self.fillcolor)
    end
    local footer_frame = { background = BB.COLOR_WHITE }
    function footer_frame:getSize() return { w = 30, h = 10 } end
    function footer_frame:paintTo(bb, x, y)
        if self.background then bb:paintRect(x, y, 30, 10, self.background) end
        track:paintTo(bb, x + 5, y + 2)
    end
    Stock.colorFooter(footer_frame, track)
    local paint = track.paintTo
    Stock.colorFooter(footer_frame, track)
    eq(track.paintTo, paint, "a progress bar is wrapped once")
    local function draw()
        local bb = canvas(30, 10)
        footer_frame:paintTo(bb, 0, 0)
        return bb
    end
    local bb = draw()
    check(bb:at(0, 0) == "ffffff" and bb:at(17, 4) == "ffffff" and bb:at(8, 4) == "555555",
        "bars off: the stock footer and its white track")
    Theme.set("bars", true)
    Theme.set("palette", "teal")
    local tint = hex(Theme.tokens("teal", "strong").tint)
    bb = draw()
    eq(bb:at(0, 0), tint, "colored bars: the footer is on the tint")
    eq(bb:at(17, 4), tint, "colored bars: the empty track shows the tint")
    eq(bb:at(13, 3), tint, "colored bars: the whole empty track")
    eq(bb:at(8, 3), tint, "colored bars: the margin around the fill")
    eq(bb:at(8, 4), "555555", "the fill keeps its color")
    check(bb:at(5, 2) == "000000" and bb:at(5, 4) == "000000" and bb:at(24, 4) == "000000" and bb:at(10, 7) == "000000",
        "the border keeps its color")
    local alone = canvas(30, 10)
    track:paintTo(alone, 5, 2)
    eq(alone:at(17, 4), "ffffff", "a progress bar painted outside a colored footer keeps its white")
    screen.color = false
    Theme.invalidate()
    bb = draw()
    local gray = Theme.luma(Theme.tokens("teal", "strong").tint)
    eq(bb:at(17, 4), hex({ gray, gray, gray }), "grayscale: the track is the bar's gray")
    eq(bb:at(8, 4), "555555", "grayscale: the fill keeps its color")
    eq(track.bgcolor, BB.COLOR_WHITE, "the track's own color is put back")
    screen.color = true
    Theme.invalidate()
    track.bgcolor = { gray = 0x88 }
    bb = draw()
    eq(bb:at(17, 4), "888888", "the thin style's gray track stays")
    Theme.reset()
end

-- Highlights: every palette's pastel is a registered color name.
for _, id in ipairs(Theme.order) do
    local name = "fern-" .. id
    check(type(BB.HIGHLIGHT_COLORS[name]) == "string" and BB.HIGHLIGHT_COLORS[name]:match("^#%x%x%x%x%x%x$"),
        "registered highlight color " .. name)
end
eq(BB.HIGHLIGHT_COLORS.yellow, "#FFFF33", "stock colors are untouched")
eq(#Highlight.highlight_colors, 2, "option off: the picker lists the stock colors")

-- Off: nothing changes for a new book or an old one.
local reader, doc = book()
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "yellow", "option off: stock default for a new book")
reader, doc = book({ highlight_color = "blue" })
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "blue", "option off: a book's own color")

-- On: new highlights take the palette pastel; existing highlights and picks stay.
mods["apps/reader/readerui"] = { instance = nil }
Theme.set("palette", "rose")
Theme.set("highlight", true)
eq(Highlight.highlight_colors[1][2], "fern-rose", "the picker lists the palette pastel first")
eq(Highlight.highlight_colors[1][1], "Theme: Rose", "with the palette's name")
eq(#Highlight.highlight_colors, 3, "one extra picker entry")
reader, doc = book()
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "fern-rose", "a new book highlights in the palette pastel")
eq(reader.selection, "fern-rose", "the selection color follows")
reader, doc = book({ highlight_color = "yellow" })
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "fern-rose", "a book still on the stock default follows the palette")
reader, doc = book({ highlight_color = "blue" })
reader:onReadSettings(doc)
eq(reader.view.highlight.saved_color, "blue", "a color picked for the book is kept")

-- Existing highlights keep the color name they were made with.
local annotations = { { color = "yellow" }, { color = "blue" }, { color = "fern-sky" }, { drawer = "underscore" } }
reader, doc = book({ annotations = annotations })
reader:onReadSettings(doc)
mods["apps/reader/readerui"].instance = { highlight = reader }
local sky = BB.HIGHLIGHT_COLORS["fern-sky"]
Theme.set("palette", "teal")
eq(reader.view.highlight.saved_color, "fern-teal", "an open book follows a palette change at once")
eq(Highlight.highlight_colors[1][2], "fern-teal", "the picker entry follows the palette")
eq(#Highlight.highlight_colors, 3, "still one extra picker entry")
Theme.set("intensity", "vivid")
eq(reader.view.highlight.saved_color, "fern-teal", "the intensity does not change the highlight")
check(annotations[1].color == "yellow" and annotations[2].color == "blue" and annotations[3].color == "fern-sky"
    and annotations[4].color == nil, "existing highlights are untouched")
eq(BB.HIGHLIGHT_COLORS["fern-sky"], sky, "an old pastel keeps its exact color after palette and intensity changes")
eq(reader:getHighlightColorString("fern-sky"), "Theme: Sky", "an old pastel is named in the highlight list")
eq(reader:getHighlightColorString("blue"), "Blue", "stock names are unchanged")

-- The followed color is a default, not a per-book choice.
reader:onSaveSettings()
eq(doc.data.highlight_color, nil, "the followed color is not written to the book")
reader.view.highlight.saved_color = "blue"
reader:onSaveSettings()
eq(doc.data.highlight_color, "blue", "a picked color is written as before")
reader.view.highlight.saved_color = "fern-teal"

-- A global stock default set by the reader is respected as the fallback.
store.highlight_color = "blue"
local other = book({ highlight_color = "blue" })
other:onReadSettings(other.ui.doc_settings)
eq(other.view.highlight.saved_color, "fern-teal", "a book on the reader's global default follows the palette")
Theme.set("highlight", false)
eq(reader.view.highlight.saved_color, "blue", "option off: the open book returns to the reader's default")
eq(#Highlight.highlight_colors, 2, "option off: the picker entry is gone")
store.highlight_color = nil
check(annotations[3].color == "fern-sky" and BB.HIGHLIGHT_COLORS["fern-sky"] == sky,
    "option off: highlights made with a pastel still have their color")
mods["apps/reader/readerui"].instance = nil
Theme.reset()

-- "Set as default for new books" never saves a pastel globally.
do
    Theme.set("palette", "rose")
    Theme.set("highlight", true)
    local menu = { updates = 0 }
    function menu:updateItems() self.updates = self.updates + 1 end
    local function hold(reader, row)
        local items = {}
        reader:addToMainMenu(items)
        items.highlight_options.sub_item_table[row].hold_callback(menu)
    end
    local reader = book()
    reader:onReadSettings(reader.ui.doc_settings)
    eq(reader.view.highlight.saved_color, "fern-rose", "a new book follows the palette")
    hold(reader, 2)
    eq(store.highlight_color, nil, "a followed pastel is not saved as the global default")
    eq(menu.updates, 2, "the row is redrawn with the kept default")
    store.highlight_color = "blue"
    hold(reader, 2)
    eq(store.highlight_color, "blue", "the previous global default stays")
    reader.view.highlight.saved_color = "red"
    reader:setSelectionColor()
    hold(reader, 2)
    eq(store.highlight_color, "red", "a stock color is saved as the default as before")
    hold(reader, 1)
    check(menu.style_held and store.highlight_color == "red", "the other long presses are untouched")
    store.highlight_color = nil
    Theme.reset()
end

-- A pick of the stock default is kept: stock writes the color into every book,
-- so the pick is marked.
do
    Theme.set("palette", "rose")
    Theme.set("highlight", true)
    local reader, doc = book()
    reader:onReadSettings(doc)
    mods["apps/reader/readerui"].instance = { highlight = reader }
    eq(reader.view.highlight.saved_color, "fern-rose", "a new book follows the palette")
    reader.view.highlight.saved_color = "yellow" -- the reader picks yellow, the stock default
    reader:setSelectionColor()
    reader:onSaveSettings()
    eq(doc.data.highlight_color, "yellow", "the pick is written to the book")
    eq(doc.data.kobo_theme_highlight_picked, true, "and marked as a pick")
    Theme.set("palette", "teal")
    eq(reader.view.highlight.saved_color, "yellow", "a picked stock default does not follow a palette change")
    local again = book(doc.data)
    again:onReadSettings(again.ui.doc_settings)
    eq(again.view.highlight.saved_color, "yellow", "the pick is kept when the book opens again")
    local unmarked = book({ highlight_color = "yellow" })
    unmarked:onReadSettings(unmarked.ui.doc_settings)
    eq(unmarked.view.highlight.saved_color, "fern-teal", "an unmarked stock default follows the palette")
    reader.view.highlight.saved_color = "fern-teal" -- the reader picks the palette's entry
    reader:setSelectionColor()
    reader:onSaveSettings()
    check(doc.data.highlight_color == nil and doc.data.kobo_theme_highlight_picked == nil,
        "picking the palette's entry follows it again")
    Theme.set("palette", "sky")
    eq(reader.view.highlight.saved_color, "fern-sky", "and follows the next palette change")
    reader.view.highlight.saved_color = "blue"
    reader:setSelectionColor()
    Theme.set("highlight", false)
    reader:onSaveSettings()
    check(doc.data.highlight_color == "blue" and doc.data.kobo_theme_highlight_picked == true,
        "option off: a pick is written and marked as before")
    mods["apps/reader/readerui"].instance = nil
    Theme.reset()
end

-- ── Theme & colors menu ─────────────────────────────────────────────────
-- What a change repaints: the panel always, the whole screen only when the
-- change alters something outside it (colored bars, toned shelves, Soft fill).
do
    local Base = {}
    function Base:extend(o)
        o = o or {}
        self.__index = self
        return setmetatable(o, self)
    end
    Base.new = Base.extend
    mods["ui/widget/container/inputcontainer"] = Base:extend{}
    mods["ui/widget/textboxwidget"] = Base:extend{}
    local whole = 0
    mods["ui/uimanager"] = { setDirty = function(_, widget) if widget == "all" then whole = whole + 1 end end }
    local fills = {}
    local kit = setmetatable({
        u = function(n) return n end, token = function(c) return c end,
        fillRound = function(_, _, _, _, _, c) fills[#fills + 1] = hex(c) end,
        palette = function() return {} end,
    }, { __index = function() return function() end end })
    local Menu = dofile(patches .. "kobo-theme-menu.lua")({ kit = kit, Row = Base:extend{} })
    local row = Menu.row(function() error("Theme & colors opened a native setting twice") end)
    local function find(list, text)
        for _, item in ipairs(list) do
            if item.text == text then return item end
        end
        error("no row " .. text)
    end
    local main = row.sub_item_table_func()
    local apply = find(main, "Where colors apply").sub_item_table_func()
    local extras = find(main, "More color").sub_item_table_func()
    local night = find(main, "Grayscale & night").sub_item_table_func()
    for _, item in ipairs(main) do
        check(item.text ~= "Accent color", "Where colors apply is the sole accent editor")
    end
    for _, item in ipairs(night) do
        check(item.text ~= "Color rendering", "Screen is the sole color rendering editor")
    end
    local soft = find(find(main, "Number contrast").sub_item_table_func(), "Soft fill")
    local split = find(find(main, "Number contrast").sub_item_table_func(), "Split color")
    local intensity = find(main, "Intensity")
    local panel = { host = "reader", refreshSoon = function() end, item_table_stack = { main, apply, extras, night } }
    intensity.kobo_panel = panel
    local function tap(item) item.callback(panel) end
    local function repaints(action, want, message)
        local before = whole
        action()
        eq(whole - before, want and 1 or 0, message)
    end
    local panel_only = {
        { "press scope", function() tap(find(apply, "Menus and sheets")) end },
        { "accent", function() tap(find(apply, "Row and rail icons")) end },
        { "surfaces", function() tap(find(apply, "Tint the selected tab and cards")) end },
        { "background", function() tap(find(extras, "Tint menu and sheet backgrounds")) end },
        { "highlight", function() tap(find(extras, "Highlights follow the palette")) end },
        { "contrast boost", function() tap(find(extras, "Contrast boost")) end },
        { "night hues by day", function() tap(find(night, "Keep palette hues")) end },
    }
    local function panelOnly(state)
        for _, change in ipairs(panel_only) do
            repaints(change[2], false, state .. ": " .. change[1] .. " repaints the panel only")
        end
    end

    panelOnly("default look")
    repaints(function() intensity.kobo_stepper.step("+") end, false, "default look: intensity, panel only")
    repaints(function() tap(find(main, "Restore the default look")) end, false, "nothing outside: restore, panel only")

    repaints(function() tap(find(extras, "Color the top and bottom bars")) end, true, "bars on: whole screen")
    panelOnly("colored bars")
    repaints(function() intensity.kobo_stepper.step("+") end, true, "colored bars: intensity, whole screen")
    repaints(function() tap(find(night, "Invert like the page")) end, false, "colored bars: night hues by day")
    screen.night_mode = true
    Theme.invalidate()
    repaints(function() tap(find(night, "Keep palette hues")) end, true, "colored bars: night hues at night")
    screen.night_mode = false
    Theme.invalidate()
    repaints(function() tap(find(main, "Restore the default look")) end, true, "colored bars: restore, whole screen")

    repaints(function() tap(find(extras, "Shelves follow the palette")) end, true, "shelves on: whole screen")
    panelOnly("toned shelves")
    Theme.reset()

    repaints(function() tap(soft) end, true, "Soft fill: whole screen")
    panelOnly("Soft fill")
    repaints(function() intensity.kobo_stepper.step("-") end, true, "Soft fill: intensity, whole screen")
    repaints(function() tap(split) end, true, "Split color: whole screen")
    Theme.reset()

    -- The Settings row shows the palette in use: the night palette at night.
    Theme.set("palette", "rose")
    Theme.set("night_palette", "teal")
    local function swatch()
        fills = {}
        row.kobo_swatch({}, 0, 0, 20)
        return fills[#fills]
    end
    eq(row.mandatory_func(), "Rose", "by day the row names the day palette")
    eq(swatch(), hex(Theme.tokens("rose", "strong").accent), "by day the swatch is the day palette")
    screen.night_mode = true
    Theme.invalidate()
    eq(row.mandatory_func(), "Teal", "at night the row names the night palette")
    eq(swatch(), hex(Theme.tokens("teal", "strong").accent), "at night the swatch is the night palette")
    screen.night_mode = false
    Theme.invalidate()
    Theme.reset()
    store.kobo_battery_contrast = nil
end

-- ── Fern name ───────────────────────────────────────────────────────────
local shown = {}
mods["ui/bidi"] = { ltr = function(text) return text end }
mods["ui/uimanager"] = { show = function(_, widget) shown[#shown + 1] = widget end }
mods["ui/widget/infomessage"] = { new = function(_, o) return o end }
mods["version"] = { getCurrentRevision = function() return "v2026.07.1" end }
mods["ui/renderimage"] = { renderSVGImageFile = function(_, file, w, h) return { file = file, w = w, h = h } end }
local FileManager = { title = "KOReader" }
mods["apps/filemanager/filemanager"] = FileManager
local function menuClass(prefix)
    local Menu = {}
    function Menu:setUpdateItemTable()
        self.menu_items = {
            about = { text = "About", keep_menu_open = true, callback = function() error("stock About") end },
            restart_koreader = { text = "Restart KOReader", callback = function() return "stock restart" end },
        }
        mods["ui/menusorter"]:mergeAndSort(prefix, self.menu_items)
        return "built"
    end
    return Menu
end
local HomeMenu, ReaderMenu = menuClass("filemanager"), menuClass("reader")
mods["apps/filemanager/filemanagermenu"], mods["apps/reader/modules/readermenu"] = HomeMenu, ReaderMenu
DGENERIC_ICON_SIZE = 40
mods["ui/menusorter"] = { mergeAndSort = function(_, _, items) return items end }
local Fern = dofile(patches .. "2-fern-name.lua")
for _, prefix in ipairs{ "reader", "filemanager", "other" } do
    local items = mods["ui/menusorter"]:mergeAndSort(prefix, { ota_update = {}, version = {}, quickstart_guide = {}, report_bug = {}, about = {} })
    check((items.quickstart_guide ~= nil) == (prefix == "other"), prefix .. ": no guide in the menu or search")
    check((items.version ~= nil) == (prefix == "other"), prefix .. ": hide only the upstream version row")
    check((items.ota_update ~= nil) == (prefix == "other"), prefix .. ": keep the upstream updater hidden")
    check(items.about and items.report_bug, prefix .. ": retain About and Report a bug")
end
local guide = require("ui/quickstart")
check(guide:isShown() and not guide.getQuickStart and guide.quickstart_filename == "", "no guide access on startup or upgrade")
eq(FileManager.title, "Fern", "file browser title")
for label, Menu in pairs({ Home = HomeMenu, reader = ReaderMenu }) do
    local menu = setmetatable({}, { __index = Menu })
    eq(menu:setUpdateItemTable(), "built", label .. ": the menu is built as before")
    local about = menu.menu_items.about
    check(about.text == "About" and about.keep_menu_open == true, label .. ": the About row is the stock row")
    shown = {}
    about.callback()
    eq(#shown, 1, label .. ": About opens one dialog")
    local text = shown[1].text
    check(text:match("^Fern\n"), label .. ": About is titled Fern")
    check(text:find("\nBased on KOReader\n", 1, true), label .. ": About credits the upstream project")
    check(text:find("Licensed under Affero GPL v3. All dependencies are free software.", 1, true),
        label .. ": About keeps the AGPL notice")
    check(not text:find("2026", 1, true) and select(2, text:lower():gsub("koreader", "")) == 1, label .. ": one unversioned credit")
    check(shown[1].image and shown[1].image.file == patches .. "kobo-menu-icons/fern.svg" and shown[1].alpha == true,
        label .. ": About shows the frond")
    eq(shown[1].image_width, 240, label .. ": the frond is twice the stock icon size")
    eq(shown[1].image_height, 240, label .. ": the frond is square")
    local restart = menu.menu_items.restart_koreader
    eq(restart.text, "Restart Fern", label .. ": the Restart row names Fern")
    eq(restart.callback(), "stock restart", label .. ": Restart keeps the stock action")
end
local logo = io.open(Fern.logo)
check(logo ~= nil, "the frond file ships with the patches")
if logo then logo:close() end
mods["ui/renderimage"].renderSVGImageFile = function() error("no renderer") end
shown = {}
Fern.showAbout()
check(shown[1] and shown[1].image == nil and shown[1].icon == "koreader", "without the frond, About keeps the stock icon")

if failures > 0 then
    print(("%d of %d checks failed"):format(failures, checks))
    os.exit(1)
end
print(("PASS kobo-theme: %d checks (defaults, migration, 84 palette × intensity looks, scopes, night palette, "
    .. "contrast boost, additions, battery rows, footer, highlights, Fern name)"):format(checks))
