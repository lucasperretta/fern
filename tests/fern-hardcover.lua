-- run-host: {patches} {stock}
-- Draw into padded buffers using KOReader's blitter. No device or artwork.
local patches, stock = assert(arg[1]), assert(arg[2])
package.path = stock .. "/?.lua;" .. stock .. "/frontend/?.lua;" .. package.path
local screen = {}
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(n) return math.ceil(n * 1264 / 600) end
package.loaded.device = { screen = screen }
package.loaded.gettext = function(s) return s end
package.loaded["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
local BB = require("ffi/blitbuffer")
dofile(patches .. "/KoboTheme.lua")
local M = dofile(patches .. "/FernHardcover.lua")

local x, y, sentinel = 5, 7, 113
local function canvas(w, h, kind)
    local bb = BB.new(w + 2 * x, h + 2 * y, kind)
    bb:fill(BB.Color8(sentinel))
    return bb
end
local function gray(bb, i, j)
    return bb:getPixel(x + i, y + j):getColor8().a
end
local function bounds(bb, w, h)
    for j = -y, h + y - 1 do
        for i = -x, w + x - 1 do
            if i < 0 or i >= w or j < 0 or j >= h then
                assert(gray(bb, i, j) == sentinel, "paint outside bounds")
            end
        end
    end
end

local dx, dy = M.depth(284, 426)
assert(dx == 6 and dy == 12)
for _, size in ipairs({ {1, 1}, {8, 40}, {24, 36}, {75, 110}, {800, 90}, {284, 426}, {100, 900} }) do
    local width, height = unpack(size)
    local sx, sy = M.depth(width, height)
    assert(sx == math.floor(sx) and sy == math.floor(sy))
    assert(sx >= 0 and sx <= width * 0.08 and sy >= 0 and sy <= height * 0.04)
    assert(sx <= height * 0.05 and sy <= width * 0.06)
    local bb = canvas(width, height, BB.TYPE_BB8)
    M.back(bb, x, y + sy, width - sx, height - sy, sx, sy)
    M.front(bb, x, y + sy, width - sx, height - sy, sx, sy)
    bounds(bb, width, height)
    if width < 24 then assert(sx == 0 and sy == 0 and gray(bb, 0, 0) == sentinel) end
    bb:free()
end

local w, h = 284 - dx, 426 - dy
for _, kind in ipairs({ BB.TYPE_BB8, BB.TYPE_BBRGB32 }) do
    screen.color = kind == BB.TYPE_BBRGB32
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        local bb = canvas(w + dx, h + dy, kind)
        local function pixel(i, j)
            return gray(bb, i, j + dy)
        end
        local function value(i, j)
            local g = pixel(i, j)
            return night and 255 - g or g
        end
        M.back(bb, x, y + dy, w, h, dx, dy)
        assert(pixel(dx - 1, -dy) == sentinel and value(w + dx - 1, -dy) < 60)
        assert(pixel(w - 1, 0) == sentinel and pixel(w - 1, h - 1) == sentinel)
        assert(value(w, h - 1) < 60, "the lower board reaches the face's bottom edge")
        assert(value(w + 2, h - 7) > value(w + 2, h - 5) + 75,
            "the paper reaches the board with a thin rim")
        for i = 0, dx - 1 do
            local bottom = h - 1 - math.floor(i * dy / dx)
            assert(value(w + i, bottom) < 60 and pixel(w + i, bottom + 1) == sentinel,
                "the bottom edge follows the original slope through the join")
        end
        assert(pixel(w + dx - 1, h - 1) == sentinel)
        assert(value(w + dx - 1, -1) < 60)
        assert(value(w, 100) < 60 and value(w + dx - 1, 100) < 60)
        assert(value(w + 2, 100) > value(w + 5, 100) + 75)
        assert(value(100, -5) > value(100, -4) and value(100, -4) > value(100, -dy))
        M.front(bb, x, y + dy, w, h, dx, dy)
        assert(value(0, 99) < value(4, 99) and value(17, 99) < value(20, 99))
        assert(pixel(0, 0) == pixel(0, 99) and pixel(0, h - 1) == pixel(0, 99),
            "the spine reaches the first and last rows")
        for j = 0, h - 1 do
            assert(pixel(28, j) == sentinel and pixel(w - 1, j) == sentinel)
        end
        bounds(bb, w + dx, h + dy)
        bb:free()
    end

    local bb = canvas(w, 61, kind)
    for _, night in ipairs({ false, true }) do
        screen.night_mode = night
        bb:fill(BB.Color8(sentinel))
        M.contact(bb, x, y, w, 61)
        local center = math.floor(w / 2)
        local near, far = gray(bb, center, 0), gray(bb, center, 3)
        if night then
            assert(near == sentinel and far == sentinel)
        else
            assert(near < far and far < sentinel)
        end
        for j = 0, 7 do
            assert(gray(bb, 0, j) == gray(bb, w - 1, j))
            assert(gray(bb, center, j) <= gray(bb, 0, j))
            if j > 0 then assert(gray(bb, center, j - 1) <= gray(bb, center, j)) end
        end
        bounds(bb, w, 8)
    end
    screen.night_mode = false
    bb:fill(BB.Color8(sentinel))
    M.contact(bb, x, y, w, 0)
    bounds(bb, w, 0)
    M.contact(bb, x, y, w, 1)
    assert(gray(bb, math.floor(w / 2), 0) < sentinel)
    bounds(bb, w, 1)
    bb:free()
end

screen.night_mode = false
screen.color = true
do
    local theme = package.loaded.kobo_theme
    local top, base, height = 39, 59, 70
    local colors = theme.shelfWood("oak", 1)
    local first = M.wood(320, height, top, colors, "clear", 1)
    local second = M.wood(320, height, top, colors, "clear", 2)
    local distinct = false
    for i = 0, 319 do
        if first:getPixel(i, 20):getColor8().a ~= second:getPixel(i, 20):getColor8().a then
            distinct = true
            break
        end
    end
    assert(distinct, "shelves with the same color can carry distinct grain")
    local bb = canvas(320, height, BB.TYPE_BBRGB32)
    M.ledge(bb, x, y, 320, height, first, { top = top, base = base, height = height, scale = 1 }, colors)
    assert(gray(bb, 100, base) < gray(bb, 100, height - 1))
    bounds(bb, 320, height)
    bb:free()
    first:free()
    second:free()
end

for _, color in ipairs({ {174, 130, 86}, {183, 183, 183}, {137, 179, 153} }) do
    local source = BB.new(320, 61, BB.TYPE_BBRGB32)
    source:paintRectRGB32(0, 0, 320, 61, BB.ColorRGB32(color[1], color[2], color[3], 255))
    for _, kind in ipairs({ BB.TYPE_BBRGB32, BB.TYPE_BB8 }) do
        local bb = canvas(320, 61, kind)
        M.ledge(bb, x, y, 320, 61, source)
        assert(gray(bb, 12, 0) == sentinel and gray(bb, 13, 0) ~= sentinel)
        assert(gray(bb, 0, 31) ~= sentinel)
        local softened, solid = gray(bb, 9, 8), gray(bb, 10, 8)
        assert(gray(bb, 8, 8) == sentinel and sentinel < softened and softened < solid)
        assert(softened == gray(bb, 310, 8) and solid == gray(bb, 309, 8))
        local interior = gray(bb, 100, 8)
        assert(solid < gray(bb, 11, 8) and gray(bb, 11, 8) < interior and gray(bb, 12, 8) == interior,
            "the wider outline fades over only the angled ends")
        for j = 32, 51 do
            assert(gray(bb, 0, j) == gray(bb, 319, j) and gray(bb, 0, j) ~= sentinel)
        end
        assert(gray(bb, 100, 32) > gray(bb, 100, 8) and gray(bb, 100, 8) > gray(bb, 100, 0))
        assert(gray(bb, 100, 40) > gray(bb, 100, 51))
        assert(gray(bb, 100, 52) < gray(bb, 100, 60) and gray(bb, 100, 60) < sentinel)
        if kind == BB.TYPE_BBRGB32 then
            local c = bb:getPixel(x + 100, y + 23)
            if color[1] > color[2] then assert(c.r > c.g and c.g > c.b)
            elseif color[1] < color[2] then assert(c.g > c.b and c.b > c.r)
            else assert(c.r == c.g and c.g == c.b) end
        end
        bounds(bb, 320, 61)
        bb:free()
    end
    assert(source:getPixel(100, 23).r == color[1])
    source:free()
end

-- A half-transparent pixel contains the color already multiplied by alpha.
-- The narrowest ledges pass through unmodified and Night mode hides them.
local source = BB.new(120, 2, BB.TYPE_BBRGB32)
source:paintRectRGB32(0, 0, 120, 2, BB.ColorRGB32(90, 60, 40, 128))
local bb = canvas(120, 2, BB.TYPE_BBRGB32)
M.ledge(bb, x, y, 120, 2, source)
local c = bb:getPixel(x, y)
assert(math.abs(c.r - 146) <= 1 and math.abs(c.g - 116) <= 1 and math.abs(c.b - 96) <= 1)
bounds(bb, 120, 2)
screen.night_mode = true
bb:fill(BB.Color8(sentinel))
M.ledge(bb, x, y, 120, 2, source)
assert(gray(bb, 0, 0) == sentinel)
bb:free()
source:free()
print("Hardcover bounds, page edges, hinge, Night mode, ledge tones and contact shadow passed")
