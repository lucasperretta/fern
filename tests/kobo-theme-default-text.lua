-- run-host: {patches}
-- Theme & colors text (bug hunt M6): the text describes the look Strong-by-default, three
-- levels, not the look from before Strong became the default and Soft was removed.
--
-- Usage: luajit tests/kobo-theme-default-text.lua <patches directory>
--
-- 1. "Restore the default look": the Fern screens dropped its caption (R17: the reset acts at
--    once and its Undo names it). A caption, if one comes back, names the level Theme.reset()
--    gives (it clears every key, and the default intensity is Strong); checked after Medium.
-- 2. The Intensity page's grayscale note was dropped the same way. A note, if one comes back,
--    lists exactly the levels' grayscale press darkening (Theme.levels gray: 10, 15, 20).
-- Same stubs as tests/kobo-theme.lua; no device or settings file.
local patches = assert(arg[1], "usage: luajit tests/kobo-theme-default-text.lua patches")
if patches:sub(-1) ~= "/" then patches = patches .. "/" end
local mods = package.loaded

local failures = 0
local function check(ok, message)
    print((ok and "ok   " or "FAIL ") .. message)
    if not ok then failures = failures + 1 end
end

-- ── Stubs (as in tests/kobo-theme.lua) ──────────────────────────────────
local store = {}
G_reader_settings = {
    readSetting = function(_, key, default)
        if store[key] == nil then return default end
        return store[key]
    end,
    saveSetting = function(_, key, value) store[key] = value end,
    delSetting = function(_, key) store[key] = nil end,
    isTrue = function(_, key) return store[key] == true end,
    nilOrTrue = function(_, key) return store[key] ~= false end,
    has = function(_, key) return store[key] ~= nil end,
}
local screen = { night_mode = false, color = true }
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(n) return n * 3 end
mods["device"] = { screen = screen }
mods["gettext"] = setmetatable({}, { __call = function(_, text) return text end })
mods["ffi/util"] = { template = function(text, ...)
    local args = { ... }
    return (text:gsub("%%(%d)", function(n) return tostring(args[tonumber(n)]) end))
end }
mods["ffi/blitbuffer"] = {
    TYPE_BBRGB32 = 5, HIGHLIGHT_COLORS = { yellow = "#FFFF33", blue = "#0066FF" },
    Color8 = function(v) return { gray = v } end,
    ColorRGB32 = function(r, g, b) return { r, g, b } end,
}
local Base = {}
function Base:extend(o)
    o = o or {}
    self.__index = self
    return setmetatable(o, self)
end
Base.new = Base.extend
mods["ui/widget/container/inputcontainer"] = Base:extend{}
mods["ui/widget/textboxwidget"] = Base:extend{}
mods["ui/uimanager"] = { setDirty = function() end }

local Theme = dofile(patches .. "KoboTheme.lua")
local kit = setmetatable({ u = function(n) return n end, token = function(c) return c end,
    palette = function() return {} end }, { __index = function() return function() end end })
local Menu = dofile(patches .. "kobo-theme-menu.lua")({ kit = kit, Row = Base:extend{} })

local function find(list, text)
    for _, item in ipairs(list) do
        if item.text == text then return item end
    end
end

-- ── 1. The Restore caption names the look reset() restores ──────────────
Theme.set("intensity", "medium") -- a user who prefers Medium; Restore now appears
local main = Menu.row().sub_item_table_func()
local restore = find(main, "Restore the default look")
check(restore ~= nil, "Restore the default look is shown after a change")
local caption = restore and restore.kobo_caption or ""
restore.callback({ host = "reader", refreshSoon = function() end, item_table_stack = { main } })
local after = Theme.level[Theme.get("intensity")].name
print(("     caption %q, intensity after Restore: %s"):format(caption, after))
check(caption == "" or caption:find(after, 1, true) ~= nil,
    "no Restore caption, or one that names the intensity Restore gives (" .. after .. ")")
check(caption == "" or caption:find(Theme.palettes[Theme.get("palette")].name, 1, true) ~= nil,
    "no Restore caption, or one that names the default palette")

-- ── 2. The grayscale note lists the levels that exist ───────────────────
local source = assert(io.open(patches .. "kobo-theme-menu.lua")):read("*a")
local note = source:match('_%("(In grayscale the press darkens[^"]*)"%)')
local listed = {}
for n in (note or ""):gmatch("%d+") do listed[#listed + 1] = n end
local levels = {}
for _, level in ipairs(Theme.levels) do levels[#levels + 1] = tostring(level.gray) end
print(("     note lists %s; Theme.levels gray is %s"):format(table.concat(listed, ", "), table.concat(levels, ", ")))
check(note == nil or table.concat(listed, ",") == table.concat(levels, ","),
    "no grayscale note, or one that lists exactly the levels' press darkening")

print(failures == 0 and "PASS" or ("FAILED " .. failures))
os.exit(failures == 0 and 0 or 1)
