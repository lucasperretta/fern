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
eq(Theme.get("intensity"), "medium", "default intensity")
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

-- The default look is today's constants.
local today = {
    accent = "3c6252", tint = "e1eadc", icon = "3c6252", check = "3c6252", label = "3c6252", rail_mark = "3c6252",
    rail_icon = "435845", rail_glyph = "243f32", rail = "f0f1e8", rail_active = "e1eadc", rail_line = "afb8a7",
    card = "f2f3e9", card_line = "a8b19f", step = "f3f4eb", step_line = "9ca793", paper = "fffdf6",
}
local r = Theme.resolved()
for name, want in pairs(today) do eq(hex(r[name]), want, "default token " .. name) end
check(r.exact, "the default look uses the generated glyph sets")
eq(r.bar, nil, "bars are plain by default")
eq(r.gray, 10, "default gray press is 10%")
local set_name, tint = Theme.iconTone("green")
check(set_name == "green" and tint == nil, "default row glyphs come from the green set")
set_name, tint = Theme.iconTone("rail-active")
check(set_name == "rail-active" and tint == nil, "default rail glyphs come from their set")

-- Unknown or damaged values mean the default, and are not rewritten.
store.kobo_theme_palette, store.kobo_theme_intensity, store.kobo_theme_press = "nope", 7, "somewhere"
store.kobo_theme_accent, store.kobo_theme_night_palette, store.kobo_theme_bars = "all", "nope", "yes"
store.kobo_battery_style, store.kobo_battery_contrast = "big", 3
Theme.invalidate()
eq(Theme.get("palette"), "sage", "unknown palette falls back")
eq(Theme.get("intensity"), "medium", "unknown intensity falls back")
eq(Theme.get("press"), "everywhere", "unknown scope falls back")
eq(Theme.get("accent").icons, true, "damaged accent falls back")
eq(Theme.get("night_palette"), false, "unknown night palette falls back")
eq(Theme.get("bars"), false, "a non-boolean switch is off")
eq(Theme.batteryGet("style"), "inside", "unknown battery style falls back")
eq(Theme.batteryGet("contrast"), "split", "unknown number contrast falls back")
eq(hex(Theme.resolved().accent), "3c6252", "damaged settings still resolve to the default look")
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
eq(#Theme.levels, 4, "four intensities")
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
eq(combinations, 112, "28 palettes × 4 intensities")
store.kobo_theme_palette, store.kobo_theme_intensity = nil, nil
Theme.invalidate()
-- Medium is the palette's own tint; the documented Rose values.
eq(hex(Theme.tokens("rose", "medium").tint), hex(Theme.palettes.rose.tint), "medium is the palette tint")
eq(hex(Theme.tokens("oak", "medium").accent), "7a5532", "oak accent")
eq(hex(Theme.tokens("oak", "soft").tint), "f6efe5", "oak soft tint (theme-notes table)")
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
eq(hex(Theme.resolved().check), hex(Theme.tokens("rose", "medium").accent), "checks keep their accent")
Theme.setAccent("labels", false)
eq(hex(Theme.resolved().label), hex(Theme.MUTED), "labels accent off: muted text")
Theme.set("surfaces", false)
eq(hex(Theme.resolved().rail), "f1f1ed", "soft surfaces off: neutral rail")
eq(hex(Theme.resolved().card), "f3f3ef", "soft surfaces off: neutral card")
Theme.reset()

-- ── Where colors apply ──────────────────────────────────────────────────
local zones = { "panel", "sheet", "popup", "status", "library" }
local scope_rules = {
    everywhere = { panel = true, sheet = true, popup = true, status = true, library = true },
    menus = { panel = true, sheet = true, popup = true, status = false, library = false },
    panel = { panel = true, sheet = false, popup = false, status = false, library = false },
    off = { panel = false, sheet = false, popup = false, status = false, library = false },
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
        eq(hex(color), "e1eadc", "the press tint is the palette tint")
        eq(gray, 0.10, "the gray press keeps the level's opacity")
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
eq(hex(Theme.resolved().accent), hex(Theme.tokens("indigo", "medium").accent), "night accent")
check(not Theme.resolved().exact, "the night palette is not the generated glyph look")
screen.night_mode = false
eq(Theme.resolved().palette, "sage", "leaving night mode switches back without a setting change")
check(Theme.resolved().exact, "day stays the default look")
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
eq(hex(Theme.resolved().paper), hex(Theme.tokens("sky", "medium").wash), "background tint on: the palette wash")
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
local sky_tint = Theme.tokens("sky", "medium").tint
local bar = Theme.paintBar(target, 1, 2, 3, 4)
check(valid(bar) and hex(bar) == hex(sky_tint), "bars on: painted, and the painted color is returned")
eq(painted[1][1], "rgb", "a color screen takes the palette color")
eq(hex(painted[1][6]), hex(sky_tint), "the bar is the palette tint")
local line = Theme.paintBarLine(target, 1, 5, 3, 1)
check(valid(line) and hex(line) == hex(Theme.tokens("sky", "medium").rail_line), "the divider is the palette line")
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
-- whole numbers from 0 to 255 (the mark's contract).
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
local Stock = dofile(patches .. "2-kobo-theme.lua")

-- Battery mark: its Soft fill hook is the theme's.
eq(#ticks, 1, "the battery hook waits for the first UI tick when the mark is not loaded yet")
local mark = { palette = { soft = { 0xC9, 0xD8, 0xC2 } } }
mods.kobo_battery_icon = mark
ticks[1]()
eq(mark.softTint, Theme.batterySoft, "the mark's Soft fill asks the theme")
check(select("#", mark.softTint()) == 2 and hex((mark.softTint())) == "c9d8c2", "default look: the mark's own sage")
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
check(#painted == 1 and hex(painted[1][6]) == hex(Theme.tokens("teal", "medium").tint), "bars on: footer on the tint")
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

-- ── Fern name ───────────────────────────────────────────────────────────
local shown = {}
mods["ui/bidi"] = { ltr = function(text) return text end }
mods["ui/uimanager"] = { show = function(_, widget) shown[#shown + 1] = widget end }
mods["ui/widget/infomessage"] = { new = function(_, o) return o end }
mods["version"] = { getCurrentRevision = function() return "v2026.07.1" end }
mods["ui/renderimage"] = { renderSVGImageFile = function(_, file, w, h) return { file = file, w = w, h = h } end }
local FileManager = { title = "KOReader" }
mods["apps/filemanager/filemanager"] = FileManager
local function menuClass()
    local Menu = {}
    function Menu:setUpdateItemTable()
        self.menu_items = { about = { text = "About", keep_menu_open = true, callback = function() error("stock About") end } }
        return "built"
    end
    return Menu
end
local HomeMenu, ReaderMenu = menuClass(), menuClass()
mods["apps/filemanager/filemanagermenu"], mods["apps/reader/modules/readermenu"] = HomeMenu, ReaderMenu
DGENERIC_ICON_SIZE = 40
local Fern = dofile(patches .. "2-fern-name.lua")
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
    check(text:find("Based on KOReader v2026.07.1.", 1, true), label .. ": About credits KOReader with its version")
    check(text:find("Licensed under Affero GPL v3. All dependencies are free software.", 1, true),
        label .. ": About keeps the AGPL notice")
    check(text:find("http://koreader.rocks", 1, true), label .. ": About keeps KOReader's address")
    check(shown[1].image and shown[1].image.file == patches .. "kobo-menu-icons/fern.svg" and shown[1].alpha == true,
        label .. ": About shows the frond")
    eq(shown[1].image_width, 240, label .. ": the frond is twice the stock icon size")
    eq(shown[1].image_height, 240, label .. ": the frond is square")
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
print(("PASS kobo-theme: %d checks (defaults, migration, 112 palette × intensity looks, scopes, night palette, "
    .. "contrast boost, additions, battery rows, footer, highlights, Fern name)"):format(checks))
