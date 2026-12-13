-- run-host: {repo} {stock} {tmp}
--[[
The theme's fail-safe load (patches/KoboThemeLoad.lua).

Usage: luajit tests/kobo-theme-fallback.lua <repo root> <stock koreader root> <empty directory>

Every part of the Fern UI that paints with the theme loads it through
KoboThemeLoad.lua. When KoboTheme.lua is missing, raises, does not parse or
returns no module, they get a stand-in that paints Sage at Medium (the look
from before the theme; a fresh install now defaults to Strong), logs once and
never raises. This checks the stand-in against the real module's Medium look,
then loads the press feedback, the panel, the floating sheet and the Home
sheets from a copy of patches/ beside each broken theme file. The Status Bar's run is in
tests/kobo-status-bar-theme.lua.
]]
local root, stock, tmp = assert(arg[1], "repo root"), assert(arg[2], "stock koreader root"), assert(arg[3], "tmp")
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
    return type(c) == "table" and ("%02x%02x%02x"):format(c[1], c[2], c[3]) or tostring(c)
end
local function shell(command)
    local ok = os.execute(command)
    assert(ok == 0 or ok == true, command)
end

local CASES = {
    { "missing theme file" },
    { "theme file that raises", "error('broken theme')\n" },
    { "theme file that does not parse", "local x = = 1\n" },
    { "theme file that returns no module", "return 42\n" },
    { "theme file without the painting API", "return { resolved = function() return {} end }\n" },
    { "theme file that registers itself without the painting API",
        "local T = { resolved = function() return {} end }\npackage.loaded.kobo_theme = T\nreturn T\n" },
    { "theme file that raises nil", "error()\n" },
}
local CONSUMERS = { "KoboPressFeedback.lua", "kobo-status-bar.lua", "KoboMenuPanel.lua", "KoboActionSheet.lua",
    "2-kobo-home-sheets.lua" }

local function read(path)
    local file = assert(io.open(path, "rb"))
    local content = file:read("*a")
    file:close()
    return content
end
local function write(path, content)
    local file = assert(io.open(path, "wb"))
    file:write(content)
    file:close()
end

-- ── Every consumer loads through the fail-safe loader ───────────────────
for _, name in ipairs(CONSUMERS) do
    local source = read(root .. "/patches/" .. name)
    check(source:find('local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")', 1, true),
        name .. " loads the theme through KoboThemeLoad.lua")
    check(not source:find('"KoboTheme.lua"', 1, true), name .. " never loads KoboTheme.lua directly")
end

-- ── The stand-in is the default look ────────────────────────────────────
local screen = { night_mode = false }
local warnings = {}
mods.device = { screen = screen }
mods.gettext = function(text) return text end
mods.logger = { warn = function(...) warnings[#warnings + 1] = table.concat({ ... }, " ") end }
mods["ffi/blitbuffer"] = {
    Color8 = function(v) return { gray = v } end,
    ColorRGB32 = function(r, g, b) return { r, g, b } end,
}
-- The stand-in is Sage at Medium: the exact look whose glyphs come from the
-- generated icon sets, since it cannot tint icons at run time. The real
-- default intensity is Strong, so the real module is pinned to Medium here.
G_reader_settings = { readSetting = function(_, key)
    if key == "kobo_theme_intensity" then return "medium" end
    return nil
end }

local Real = dofile(root .. "/patches/KoboTheme.lua")
local function realLook(night)
    screen.night_mode = night
    Real.invalidate()
    return Real.resolved()
end
local day, night = realLook(false), realLook(true)
screen.night_mode = false
mods.kobo_theme = nil

local loader_dir = tmp .. "/loader"
shell("mkdir -p '" .. loader_dir .. "'")
write(loader_dir .. "/KoboThemeLoad.lua", read(root .. "/patches/KoboThemeLoad.lua"))

-- With the real file beside it, the loader returns the real, shared module.
write(loader_dir .. "/KoboTheme.lua", read(root .. "/patches/KoboTheme.lua"))
mods.kobo_theme, mods.kobo_theme_fallback = nil, nil
local Loaded = dofile(loader_dir .. "/KoboThemeLoad.lua")
check(Loaded == mods.kobo_theme and type(Loaded.families) == "table", "a working theme file is the shared module")
eq(#warnings, 0, "a working theme file logs nothing")

for _, case in ipairs(CASES) do
    local message = case[1]
    os.remove(loader_dir .. "/KoboTheme.lua")
    if case[2] then write(loader_dir .. "/KoboTheme.lua", case[2]) end
    mods.kobo_theme, mods.kobo_theme_fallback = nil, nil
    warnings = {}
    local ok, Theme = pcall(dofile, loader_dir .. "/KoboThemeLoad.lua")
    check(ok and type(Theme) == "table" and Theme.fallback == true, message .. ": the loader returns the stand-in")
    if ok and type(Theme) == "table" then
        eq(mods.kobo_theme, nil, message .. ": the stand-in is not registered as the theme")
        eq(#warnings, 1, message .. ": the failure is logged")
        eq(dofile(loader_dir .. "/KoboThemeLoad.lua"), Theme, message .. ": a second consumer gets the same stand-in")
        eq(#warnings, 1, message .. ": logged once")
        for when, want in pairs({ day = day, night = night }) do
            screen.night_mode = when == "night"
            local got = Theme.resolved()
            for key, value in pairs(want) do
                eq(hex(got[key]), hex(value), ("%s, %s: resolved().%s is the default look"):format(message, when, key))
            end
            for key in pairs(got) do
                check(want[key] ~= nil, ("%s, %s: resolved().%s is a real token"):format(message, when, key))
            end
            for _, zone in ipairs({ "panel", "sheet", "popup", "status", "library", "dial", "picker" }) do
                local tinted, tint, opacity = Theme.press(zone)
                local real_tinted, real_tint, real_opacity = Real.press(zone)
                check(tinted == real_tinted and hex(tint) == hex(real_tint) and opacity == real_opacity,
                    ("%s, %s: the %s press"):format(message, when, zone))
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
        eq(hex(Theme.color(c, true)), "3c6252", message .. ": color in RGB")
        eq(Theme.color(c, false).gray, Real.luma(c), message .. ": color in gray")
        local painted = false
        local bb = setmetatable({}, { __index = function() return function() painted = true end end })
        check(Theme.paintBar(bb, 0, 0, 10, 10) == false and Theme.paintBarLine(bb, 0, 9, 10, 1) == false
            and not painted, message .. ": plain bars")
    end
end

-- The stand-in never raises, even when logging fails.
os.remove(loader_dir .. "/KoboTheme.lua")
mods.kobo_theme, mods.kobo_theme_fallback = nil, nil
mods.logger = { warn = function() error("no log") end }
local ok, Theme = pcall(dofile, loader_dir .. "/KoboThemeLoad.lua")
check(ok and Theme.fallback, "a failing logger does not break the stand-in")
mods.logger = nil
mods.kobo_theme, mods.kobo_theme_fallback = nil, nil
for _, name in ipairs({ "device", "gettext", "ffi/blitbuffer" }) do mods[name] = nil end

-- ── The consumers load and paint without the theme file ─────────────────
-- A copy of patches/ (and the menu orders the panel reads) per case.
local env_file = root .. "/tests/kobo-menu-panel-env.lua"
local copy_root = tmp .. "/root"
for _, case in ipairs(CASES) do
    local message = case[1]
    shell("rm -rf '" .. copy_root .. "' && mkdir -p '" .. copy_root .. "' && cp -R '" .. root .. "/patches' '"
        .. root .. "/settings' '" .. copy_root .. "/'")
    os.remove(copy_root .. "/patches/KoboTheme.lua")
    if case[2] then write(copy_root .. "/patches/KoboTheme.lua", case[2]) end
    mods.kobo_theme, mods.kobo_theme_fallback = nil, nil
    local env = dofile(env_file)(copy_root, stock)
    local logged = 0
    mods.logger.warn = function() logged = logged + 1 end
    local BB = mods["ffi/blitbuffer"]
    local function gray(c) return BB.Color8(math.floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)) end

    -- Press feedback: the gray press at the default 10%.
    local loaded, Press = pcall(env.load, "KoboPressFeedback.lua")
    check(loaded and type(Press) == "table", message .. ": the press feedback loads: " .. tostring(Press))
    if loaded and type(Press) == "table" then
        local darkened
        local bb = setmetatable({ darkenRect = function(_, _, _, _, _, opacity) darkened = opacity end },
            { __index = function() return function() end end })
        local painted = pcall(Press.paint, bb, 0, 0, 10, 10)
        check(painted and darkened == 0.10, message .. ": the press paints the default gray press")
    end

    -- The panel: its palette is the default look's.
    local panel_ok, Kobo = pcall(env.load, "KoboMenuPanel.lua")
    check(panel_ok and type(Kobo) == "table", message .. ": the panel loads: " .. tostring(Kobo))
    if panel_ok and type(Kobo) == "table" then
        Kobo.plan = env.load("kobo-menu-plan.lua")
        local tabs = { Kobo.tab("text", "Text", "type", "Text & layout", {}) }
        local shown = pcall(function()
            local panel = Kobo.Panel:new{ host = "reader", ui = env.document("cre"), top = 129, tab_item_table = tabs,
                not_shown = true }
            panel.not_shown = nil
            env.UI:show(panel)
            env.UI:runTicks()
            env.UI:close(panel)
        end)
        check(shown, message .. ": the panel opens")
        local p = Kobo.kit.palette()
        check(p and p.card == gray(day.card) and p.rail == gray(day.rail) and p.paper == gray(day.paper)
            and p.green == gray(day.label), message .. ": the panel paints the default look")
    end

    -- The floating sheet: its palette is the default look's.
    local sheet_ok, Sheet = pcall(env.load, "KoboActionSheet.lua")
    check(sheet_ok and type(Sheet) == "table", message .. ": the floating sheet loads: " .. tostring(Sheet))
    if sheet_ok and type(Sheet) == "table" then
        local got, p = pcall(Sheet.palette)
        check(got and p.paper == gray(day.paper) and p.green == gray(day.icon),
            message .. ": the floating sheet paints the default look")
    end

    -- The Home sheets: the patch loads and its palette is the default look's.
    local home_ok, Home = pcall(env.load, "2-kobo-home-sheets.lua")
    check(home_ok, message .. ": the Home sheets load: " .. tostring(Home))
    Home = home_ok and (type(Home) == "table" and Home or mods.kobo_home_sheets)
    check(type(Home) == "table" and type(Home.palette) == "function", message .. ": the Home sheets export their palette")
    if type(Home) == "table" and type(Home.palette) == "function" then
        local got, p = pcall(Home.palette)
        check(got and p.paper == gray(day.paper) and p.sage == gray(day.rail_active),
            message .. ": the Home sheets paint the default look")
    end
    check(mods.kobo_theme_fallback and mods.kobo_theme_fallback.fallback, message .. ": the consumers use the stand-in")
    check(logged <= 1, message .. ": logged at most once across the consumers")
    eq(mods.kobo_theme, nil, message .. ": no theme module is registered")
end
shell("rm -rf '" .. copy_root .. "' '" .. loader_dir .. "'")

if failures > 0 then
    print(("%d of %d checks failed"):format(failures, checks))
    os.exit(1)
end
print(("PASS kobo-theme-fallback: %d checks (loader, default look, press, panel, sheets, Home sheets; "
    .. "missing, raising, unparsable, empty and partial theme files)"):format(checks))
