-- run-host: {repo} {stock}
-- Grid layout landscape values (bug hunt E11): reading a grid setting must not save it,
-- so Landscape keeps following Portrait until the user sets a landscape value.
--
-- Usage: luajit tests/clean-library-grid-landscape.lua <repo root> <stock KOReader tree>
--
-- docs/display.md: "Landscape values inherit portrait values until overridden."
-- Runs the patch's own gridSetting and orientedGridSetting (cut verbatim from
-- patches/2-clean-library-grid.lua) against the stock v2026.07.1 LuaSettings.
-- Steps: lay out in portrait, rotate to landscape once, rotate back, set Cover spacing
-- under Portrait (the SpinWidget callback's saveSetting), rotate to landscape again: the
-- landscape spacing follows the new portrait value. Then a landscape value set by the
-- user wins, and reading never saved a default.
local root, stock = assert(arg[1], "repo root"), assert(arg[2], "stock KOReader tree")
local loaded = package.loaded
loaded["dump"] = dofile(stock .. "/frontend/dump.lua")
loaded["libs/libkoreader-lfs"] = { attributes = function() end }
loaded["logger"] = { warn = function() end, info = function() end, dbg = function() end }
loaded["util"] = {}
local LuaSettings = dofile(stock .. "/frontend/luasettings.lua")
G_reader_settings = LuaSettings:wrap({})

local file = assert(io.open(root .. "/patches/2-clean-library-grid.lua", "rb"))
local source = file:read("*a")
file:close()
local function cut(first, last)
    local start = assert(source:find(first, 1, true), "not found: " .. first)
    local _, stop = assert(source:find(last, start, true))
    return source:sub(start, stop)
end
local helpers = cut("local function gridSetting(key, default)", "\nend\n")
    .. cut("local function orientedGridSetting(key, default)", "    return saved\nend\n")
local width, height = 1264, 1680
local Screen = { getWidth = function() return width end, getHeight = function() return height end }
local chunk = assert(loadstring("local Screen = ...\n" .. helpers
    .. "\nreturn gridSetting, orientedGridSetting", "2-clean-library-grid helpers"))
local _, orientedGridSetting = chunk(Screen)
local default_gap = 8

local function portrait() width, height = 1264, 1680 end
local function landscape() width, height = 1680, 1264 end

portrait()
orientedGridSetting("library_grid_gap", default_gap)
landscape()
orientedGridSetting("library_grid_gap", default_gap)
portrait()
G_reader_settings:saveSetting("library_grid_gap", 20) -- Settings › Grid layout › Portrait › Cover spacing
landscape()
local gap = orientedGridSetting("library_grid_gap", default_gap)

local failures = 0
local function check(condition, message)
    print((condition and "OK:   " or "FAIL: ") .. message)
    if not condition then failures = failures + 1 end
end
print("saved settings: " .. loaded.dump(G_reader_settings.data))
check(gap == 20, "landscape spacing follows the portrait value (20), got " .. tostring(gap))
check(G_reader_settings:readSetting("library_grid_gap_landscape") == nil, "no landscape value was saved by reading")
check(orientedGridSetting("library_grid_radius", 4) == 4
    and G_reader_settings:readSetting("library_grid_radius") == nil, "a default is returned, not saved")
G_reader_settings:saveSetting("library_grid_gap_landscape", 12) -- Landscape › Cover spacing
check(orientedGridSetting("library_grid_gap", default_gap) == 12, "a landscape value set by the user wins")
portrait()
check(orientedGridSetting("library_grid_gap", default_gap) == 20, "portrait keeps its own value")
os.exit(failures == 0 and 0 or 1)
