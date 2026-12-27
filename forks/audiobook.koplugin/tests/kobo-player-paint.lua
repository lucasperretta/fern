-- run-host:
-- covers: forks/audiobook.koplugin/playerbar.lua
-- tier: read-along
-- A second of narration with stock pixels and stand-ins for text and icons.
local T = dofile((os.getenv("FERN_TESTS") or (arg[0]:match(".*/") or "./") .. "../../../tests") .. "/support/fern.lua")
local S = T.use("player"){ bb = "stock" }
local Bar = S.load("playerbar.lua")
local screen, BB = S.Screen, S.BB
local bb = screen.bb
local p = { is_playing = true, progress = 30, current_time_str = "12:00 / 40:00" }
local bar = Bar:new{ player = p }
local function tick(i)
    p.current_time_str = ("12:%02d / 40:00"):format(i)
    p.progress = 30 + i / 10
    bar:paintTo(bb, 0, bb:getHeight() - bar.L.h)
end
local function time(label)
    for i = 1, 8 do tick(i) end
    local start = os.clock()
    for i = 1, 40 do tick(i) end
    print(("%s: %.3f ms/paint"):format(label, (os.clock() - start) * 1000 / 40))
end
time("normal")
for _, fn in ipairs{ bb.setPixelClamped, bb.setPixel, bb.getInverse, bb.getPhysicalCoordinates,
        bb.paintRoundedCorner, bb.paintCircle } do
    jit.off(fn)
end
time("interpreted pixel helpers")
local counts = { [bb.setPixelClamped] = 0, [bb.setPixel] = 0 }
debug.sethook(function()
    local f = debug.getinfo(2, "f").func
    if counts[f] then counts[f] = counts[f] + 1 end
end, "c")
tick(41)
tick(42)
debug.sethook()
for _, name in ipairs{ "setPixelClamped", "setPixel" } do
    T.eq(counts[bb[name]], 0, name .. " calls on two warm ticks")
end
-- Use the same player with stock's drawing methods as a reference. Compare
-- every byte, including the page around the corners and the moving dot.
local stock = Bar:new{ player = p }
function stock:_curves(buffer) return buffer end
local ffi = require("ffi")
ffi.cdef("int memcmp(const void *, const void *, size_t);")
local function compare(target, progress)
    p.progress = progress
    target:fill(BB.Color8(143))
    local expected = target:copy()
    stock:paintTo(expected, 0, 0)
    bar:paintTo(target, 0, 0)
    T.eq(ffi.C.memcmp(expected.data, target.data, target.stride * target.h), 0,
        "stock pixels at " .. progress .. "%, rotation " .. target:getRotation())
    expected:free()
end
for rotation = 0, 3 do
    local portrait = rotation % 2 == 0
    local target = BB.new(portrait and 1264 or 416, portrait and 416 or 1264, BB.TYPE_BBRGB32)
    target:setRotation(rotation)
    screen.night_mode = rotation >= 2
    target:setInverse(rotation == 2 and 1 or 0)
    p._controls_locked = rotation == 1
    p._sleep_timer_active, p._sleep_timer_remaining = rotation ~= 0, 840
    bar.accent = function() return { 100, 30, 50 + rotation * 30 } end
    stock.accent = bar.accent
    local previous = bar._curves_cache
    compare(target, 0)
    local current = bar._curves_cache
    T.check(current and current ~= previous, "a changed appearance releases the runs")
    for _, progress in ipairs{ 0.5, 50, 100 } do compare(target, progress) end
    T.check(bar._curves_cache == current, "the moving dot reuses the runs")
    target:free()
end
local gray = BB.new(1264, 416, BB.TYPE_BB8)
screen.isColorEnabled = function() return false end
compare(gray, 27)
gray:free()
stock:free()
bar:free()
T.check(not bar._curves_cache, "free releases the runs")
T.finish()
