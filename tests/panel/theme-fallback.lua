-- run-host:
-- covers: patches/2-kobo-home-sheets.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/FernStorytellerAccount.lua patches/KoboAbout.lua patches/KoboActionSheet.lua
-- covers: patches/KoboMenuPanel.lua patches/KoboPopup.lua patches/KoboPressFeedback.lua
-- covers: patches/KoboSettingsGlyphs.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-menu-plan.lua
-- covers: patches/FernBookLink.lua patches/FernExtensions.lua patches/FernLanguageTools.lua
-- covers: patches/FernNumber.lua patches/FernWindow.lua
-- covers: patches/FernRoundedCorners.lua
-- tier: everyday
-- Without a working KoboTheme.lua, everything that paints with the theme gets a stand-in from KoboThemeLoad.lua:
-- Sage at Medium, the look whose glyphs come from the shipped icon sets. A theme file that is missing, raises,
-- does not parse, returns nothing useful or lacks the painting functions is logged once and never registered.
-- Then the panel, the floating sheet and the Home sheets run beside each of them. The status bar's own run is in status-bar-theme.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq, loaded = T.check, T.eq, package.loaded

local function hex(c) return type(c) == "table" and ("%02x%02x%02x"):format(c[1], c[2], c[3]) or tostring(c) end
local function write(path, content)
    os.remove(path)
    if not content then return end
    local file = assert(io.open(path, "wb"))
    file:write(content)
    file:close()
end
-- A folder of links to these patches, so that a broken theme file can sit beside them.
local function linked(names)
    local folder = T.folder()
    for _, name in ipairs(names) do
        assert(T.run(("ln -s %s/patches/%s %s/"):format(T.quote(T.repo), name, T.quote(folder))))
    end
    return folder .. "/"
end

local CASES = {
    { "missing theme file" },
    { "theme file that registers itself without the painting API",
        "local T = { resolved = function() return {} end }\npackage.loaded.kobo_theme = T\nreturn T\n" },
    { "theme file that raises", "error('broken theme')\n" },
    { "theme file that does not parse", "local x = = 1\n" },
    { "theme file that returns no module", "return 42\n" },
    { "theme file without the painting API", "return { resolved = function() return {} end }\n" },
    { "theme file that raises nil", "error()\n" },
}

-- ── The loader, against the real module at Medium ───────────────────────
local k = T.koreader{ settings = { kobo_theme_intensity = "medium", kobo_theme_bars = false } }
local screen, warnings = k.screen, {}
local Real = T.patch("KoboTheme")
local function realLook(night)
    screen.night_mode = night
    Real.invalidate()
    return Real.resolved()
end
local day, night = realLook(false), realLook(true)
-- With no working theme the stand-in keeps the original generated assets.
night.hues, night.exact, night.rail_active = false, true, day.rail_active
screen.night_mode = false

local folder = linked({ "KoboThemeLoad.lua" })
-- The loader beside a theme file with this content, as the first consumer after a start gets it.
local function load(content)
    write(folder .. "KoboTheme.lua", content)
    loaded.kobo_theme, loaded.kobo_theme_fallback, warnings = nil, nil, {}
    return pcall(dofile, folder .. "KoboThemeLoad.lua")
end
loaded.logger.warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end

local _, working = load(("return dofile(%q)"):format(T.repo .. "/patches/KoboTheme.lua"))
check(working == loaded.kobo_theme and type(working.families) == "table", "a working theme file is the shared module")
eq(#warnings, 0, "a working theme file logs nothing")

for _, case in ipairs(CASES) do
    local message = case[1]
    local ok, Theme = load(case[2])
    check(ok and type(Theme) == "table" and Theme.fallback == true, message .. ": the loader returns the stand-in")
    eq(loaded.kobo_theme, nil, message .. ": the stand-in is not registered as the theme")
    eq(#warnings, 1, message .. ": the failure is logged")
    eq(dofile(folder .. "KoboThemeLoad.lua"), Theme, message .. ": a second consumer gets the same stand-in")
    eq(#warnings, 1, message .. ": logged once")
    for when, want in pairs({ day = day, night = night }) do
        screen.night_mode = when == "night"
        Real.invalidate()
        local got = Theme.resolved()
        for key, value in pairs(want) do
            eq(hex(got[key]), hex(value), ("%s, %s: resolved().%s is the default look"):format(message, when, key))
        end
        for key in pairs(got) do
            check(want[key] ~= nil, ("%s, %s: resolved().%s is a real token"):format(message, when, key))
        end
    end
    screen.night_mode = false
    Real.invalidate()
    for _, tone in ipairs({ "green", "check", "rail", "rail-active", "ink", "muted", "soft", "off" }) do
        local set, tint = Theme.iconTone(tone)
        local real_set, real_tint = Real.iconTone(tone)
        check(set == real_set and tint == real_tint, message .. ": the " .. tone .. " glyph set")
    end
    local c = { 0x3c, 0x62, 0x52 }
    eq(hex(Theme.display(c)), "3c6252", message .. ": display")
    eq(Theme.luma(c), Real.luma(c), message .. ": luma")
    eq(hex(Theme.rotate(c)), hex(Real.rotate(c)), message .. ": rotate")
    local rgb = Theme.color(c, true)
    eq(("%02x%02x%02x"):format(rgb.r, rgb.g, rgb.b), "3c6252", message .. ": color in RGB")
    eq(Theme.color(c, false).a, Real.luma(c), message .. ": color in gray")
    local painted = false
    local bb = setmetatable({}, { __index = function() return function() painted = true end end })
    check(Theme.paintBar(bb, 0, 0, 10, 10) == false and Theme.paintBarLine(bb, 0, 9, 10, 1) == false
        and not painted, message .. ": plain bars")
end

-- The stand-in never raises, even when logging fails.
loaded.logger.warn = function() error("no log") end
local ok, Theme = load(nil)
check(ok and Theme.fallback, "a failing logger does not break the stand-in")

-- ── The screens that load it ────────────────────────────────────────────
for _, case in ipairs(CASES) do
    local message = case[1]
    T.koreader()
    local env = T.use("panel")
    local patches = linked({ "*" })
    write(patches .. "KoboTheme.lua", case[2])
    local function run(name) return pcall(dofile, patches .. name .. ".lua") end
    local logged = 0
    loaded.logger.warn = function() logged = logged + 1 end
    local BB = require("ffi/blitbuffer")
    local function gray(c) return BB.Color8(math.floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)) end

    local bb = env.screen.bb

    -- The panel: its palette is the default look's.
    local started, Kobo = run("KoboMenuPanel")
    check(started and type(Kobo) == "table", message .. ": the panel loads: " .. tostring(Kobo))
    _, Kobo.plan = run("kobo-menu-plan")
    local panel = Kobo.Panel:new{ host = "reader", ui = env.document("cre"), top = 129,
        tab_item_table = { Kobo.tab("text", "Text", "type", "Text & layout", {}) }, not_shown = true }
    panel.not_shown = nil
    env.UI:show(panel)
    env.UI:runTicks()
    check(pcall(panel.paintTo, panel, bb, 0, 0), message .. ": the panel opens")
    env.UI:close(panel)
    local p = Kobo.kit.palette()
    check(p and p.card == gray(day.card) and p.rail == gray(day.rail) and p.paper == gray(day.paper)
        and p.green == gray(day.label), message .. ": the panel paints the default look")

    -- The floating sheet and the Home sheets.
    local Sheet, Home
    started, Sheet = run("KoboActionSheet")
    check(started and type(Sheet) == "table", message .. ": the floating sheet loads: " .. tostring(Sheet))
    p = Sheet.palette()
    check(p.paper == gray(day.paper) and p.green == gray(day.icon), message .. ": the floating sheet paints the default look")
    started, Home = run("2-kobo-home-sheets")
    check(started, message .. ": the Home sheets load: " .. tostring(Home))
    Home = type(Home) == "table" and Home or loaded.kobo_home_sheets
    check(type(Home) == "table" and type(Home.palette) == "function", message .. ": the Home sheets export their palette")
    p = Home.palette()
    check(p.paper == gray(day.paper) and p.sage == gray(day.rail_active), message .. ": the Home sheets paint the default look")

    check(loaded.kobo_theme_fallback and loaded.kobo_theme_fallback.fallback, message .. ": the consumers use the stand-in")
    eq(logged, 1, message .. ": logged once across the consumers")
    eq(loaded.kobo_theme, nil, message .. ": no theme module is registered")
end

T.finish()
