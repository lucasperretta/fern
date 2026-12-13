--[[
Loads the shared theme (KoboTheme.lua) for the parts of the Fern UI that paint
with it, and never fails. Each consumer loads it with one line:

    local Theme = package.loaded.kobo_theme or dofile(directory .. "KoboThemeLoad.lua")

When KoboTheme.lua is missing, raises while loading or returns no module, the
consumer gets a small stand-in with the same painting API that always paints
the default look (Sage at Medium, every option at its default: the colors of a
fresh install) and stores nothing. The failure is logged once. The stand-in is
kept in package.loaded.kobo_theme_fallback, never as kobo_theme, so the Theme &
colors menu and 2-kobo-theme.lua, which need the real module, stay off on their
own (both are loaded under protection).
]]
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local loaded = package.loaded

if loaded.kobo_theme_fallback then return loaded.kobo_theme_fallback end

-- What the consumers call (KoboPressFeedback, the Status Bar, the panel and
-- the sheets).
local API = { "resolved", "display", "color", "luma", "rotate", "press", "iconTone", "tintedIcon",
    "paintBar", "paintBarLine" }

local ok, Theme = pcall(dofile, directory .. "KoboTheme.lua")
local problem
if not ok then
    problem = Theme or "raised an error"
elseif type(Theme) ~= "table" then
    problem = "returned no module"
else
    for _, name in ipairs(API) do
        if type(Theme[name]) ~= "function" then problem = "has no " .. name end
    end
end
if not problem then return Theme end
-- An incomplete theme registers itself before it is rejected: drop it, so
-- later consumers come here for the stand-in instead of taking it.
if ok and loaded.kobo_theme == Theme then loaded.kobo_theme = nil end

local function triple(hex)
    return { math.floor(hex / 0x10000) % 0x100, math.floor(hex / 0x100) % 0x100, hex % 0x100 }
end

-- KoboTheme.resolved() of a fresh install (tests/kobo-theme-fallback.lua compares the two).
local DEFAULT = {
    accent = 0x3c6252, icon = 0x3c6252, check = 0x3c6252, label = 0x3c6252, rail_mark = 0x3c6252,
    rail_icon = 0x435845, rail_glyph = 0x243f32, tint = 0xe1eadc, rail_active = 0xe1eadc,
    rail = 0xf0f1e8, rail_line = 0xafb8a7, card = 0xf2f3e9, card_line = 0xa8b19f,
    step = 0xf3f4eb, step_line = 0x9ca793, paper = 0xfffdf6, shelf = 0xc3d5b9, highlight = 0xc3d5b9,
    edge = 0x31382f, head_line = 0x8e9486, row_line = 0xc7cabd,
    ink = 0x252a24, muted = 0x525849, disabled = 0x999999, shadow = 0xc9cbc2, pair = 0xf6f6ee, pair_line = 0x94938b,
    quote = 0x4c4b47,
}
local looks = {}
local function look(night)
    if looks[night] then return looks[night] end
    local r = { night = night, palette = "sage", level = "medium", gray = 10, hues = false, wood = false, exact = true }
    for name, hex in pairs(DEFAULT) do r[name] = triple(hex) end
    looks[night] = r
    return r
end

local Fallback = { fallback = true, error = tostring(problem) }

function Fallback.night()
    local got, Device = pcall(require, "device")
    local screen = got and type(Device) == "table" and Device.screen
    return screen and screen.night_mode == true or false
end

function Fallback.resolved() return look(Fallback.night()) end
function Fallback.display(c) return c end
function Fallback.luma(c) return math.floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5) end

function Fallback.rotate(c)
    local sum = math.max(c[1], c[2], c[3]) + math.min(c[1], c[2], c[3])
    return { sum - c[1], sum - c[2], sum - c[3] }
end

function Fallback.color(c, rgb)
    local BB = require("ffi/blitbuffer")
    if rgb then return BB.ColorRGB32(c[1], c[2], c[3], 0xFF) end
    return BB.Color8(Fallback.luma(c))
end

-- The tint press everywhere but the Playback speed sheet and the Choose headphones dialog,
-- which are outside the press-tint trial (KoboTheme.pressScope); 10% gray
-- without color.
function Fallback.press(zone)
    return zone ~= "dial" and zone ~= "picker", look(false).tint, 0.10
end

-- The default look uses the generated glyph sets, so nothing is tinted.
local tone_set = { green = "green", check = "green", rail = "rail", ["rail-active"] = "rail-active" }
function Fallback.iconTone(tone) return tone_set[tone] or tone, nil end

function Fallback.tintedIcon(file, size)
    return require("ui/widget/iconwidget"):new{ file = file, width = size, height = size, alpha = true }
end

-- Plain bars: the caller keeps its own white.
function Fallback.paintBar() return false end
function Fallback.paintBarLine() return false end

pcall(function()
    require("logger").warn("Kobo theme: KoboTheme.lua did not load; painting the default look:", Fallback.error)
end)

loaded.kobo_theme_fallback = Fallback
return Fallback
