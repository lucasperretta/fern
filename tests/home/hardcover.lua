-- run-host:
-- covers: patches/FernHardcover.lua patches/KoboTheme.lua
-- tier: everyday
-- Hardcover, pixel by pixel: the pages, boards and spine around a cover, the shadow under a book and the ledge it
-- stands on, in color, in gray and in Night mode. Nothing is ever painted outside the place it was given.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader()
local screen, color = k.screen, true
screen.isColorEnabled = function() return color end
local BB = require("ffi/blitbuffer")
local Theme = T.module("kobo_theme", dofile(T.repo .. "/patches/KoboTheme.lua"))
local M = dofile(T.repo .. "/patches/FernHardcover.lua")

local X, Y, PAPER = 5, 7, 113 -- each canvas has this much room around it, in one gray
local function canvas(w, h, kind)
    local bb = BB.new(w + 2 * X, h + 2 * Y, kind)
    bb:fill(BB.Color8(PAPER))
    return bb
end
local function gray(bb, i, j) return bb:getPixel(X + i, Y + j):getColor8().a end
local function inside(bb, w, h, where)
    local outside
    for j = -Y, h + Y - 1 do
        for i = -X, w + X - 1 do
            if (i < 0 or i >= w or j < 0 or j >= h) and gray(bb, i, j) ~= PAPER then outside = outside or (i .. ", " .. j) end
        end
    end
    eq(outside, nil, where .. ": nothing is painted outside")
end
local function kindName(kind) return kind == BB.TYPE_BB8 and "gray" or "color" end

local dx, dy = M.depth(284, 426)
do -- How deep a book is.
    check(dx == 8 and dy == 12, "a cover of the Home grid is 8 × 12 deep")
    local x, y = M.depth(264, 398)
    check(x == 7 and y == 11, "a slightly smaller one 7 × 11")
    for _, size in ipairs({ { 1, 1 }, { 8, 40 }, { 24, 36 }, { 75, 110 }, { 800, 90 }, { 284, 426 }, { 100, 900 } }) do
        local w, h = unpack(size)
        local where = w .. " × " .. h
        x, y = M.depth(w, h)
        check(x == math.floor(x) and y == math.floor(y) and x >= 0 and y >= 0, where .. ": whole pixels")
        check(x <= w * 0.08 and y <= h * 0.04 and x <= h * 0.05 and y <= w * 0.06, where .. ": a small part of the cover")
        local bb = canvas(w, h, BB.TYPE_BB8)
        M.back(bb, X, Y + y, w - x, h - y, x, y)
        M.front(bb, X, Y + y, w - x, h - y, x, y)
        inside(bb, w, h, where)
        if w < 24 then check(x == 0 and y == 0 and gray(bb, 0, 0) == PAPER, where .. ": too small for a binding") end
        bb:free()
    end
end

local w, h = 284 - dx, 426 - dy
for _, kind in ipairs({ BB.TYPE_BB8, BB.TYPE_BBRGB32 }) do
    color = kind == BB.TYPE_BBRGB32
    for _, night in ipairs({ false, true }) do -- The book around its cover.
        local where = "book, " .. kindName(kind) .. (night and ", night: " or ": ")
        screen.night_mode = night
        local bb = canvas(w + dx, h + dy, kind)
        local function pixel(i, j) return gray(bb, i, j + dy) end
        local function value(i, j) return night and 255 - pixel(i, j) or pixel(i, j) end
        M.back(bb, X, Y + dy, w, h, dx, dy)
        check(pixel(dx - 1, -dy) == PAPER and value(w + dx - 1, -dy) < 60, where .. "the back board is up and to the right")
        check(pixel(w - 1, 0) == PAPER and pixel(w - 1, h - 1) == PAPER, where .. "the cover's own place is left to the cover")
        check(value(w, h - 1) < 60, where .. "the board reaches the cover's lower edge")
        check(value(w + 2, h - 7) > value(w + 2, h - 5) + 75, where .. "the pages reach the board, with a thin rim")
        local joined = true
        for i = 0, dx - 1 do
            local bottom = h - 1 - math.floor(i * dy / dx)
            joined = joined and value(w + i, bottom) < 60 and pixel(w + i, bottom + 1) == PAPER
        end
        check(joined, where .. "the lower edge slants to the back board without a gap")
        check(pixel(w + dx - 1, h - 1) == PAPER and value(w + dx - 1, -1) < 60, where .. "up to its corner")
        check(value(w, 100) < 60 and value(w + dx - 1, 100) < 60 and value(w + 2, 100) > value(w + 6, 100) + 75, where .. "at the right the pages are between two boards, darker further back")
        check(value(100, -5) > value(100, -4) and value(100, -4) > value(100, -dy), where .. "above the cover, too")
        local paper = value(100, -6)
        check(value(100, -8) == paper and value(100, -7) == value(100, -4), where .. "the line between the pages is one pixel high")
        check(math.abs(value(100, -7) - paper * 0.70) <= 3, where .. "and 30 % darker than they are")
        M.front(bb, X, Y + dy, w, h, dx, dy)
        check(value(0, 99) < value(4, 99) and value(17, 99) < value(20, 99), where .. "the cover has a spine and a hinge")
        check(pixel(0, 0) == pixel(0, 99) and pixel(0, h - 1) == pixel(0, 99), where .. "from its first row to its last")
        local untouched = true
        for j = 0, h - 1 do untouched = untouched and pixel(28, j) == PAPER and pixel(w - 1, j) == PAPER end
        check(untouched, where .. "the rest of the cover is not touched")
        inside(bb, w + dx, h + dy, where .. "book")
        bb:free()
    end

    local bb = canvas(w, 61, kind) -- The shadow under a book.
    local center = math.floor(w / 2)
    for _, night in ipairs({ false, true }) do
        local where = "shadow, " .. kindName(kind) .. (night and ", night: " or ": ")
        screen.night_mode = night
        bb:fill(BB.Color8(PAPER))
        M.contact(bb, X, Y, w, 61)
        local near, far = gray(bb, center, 0), gray(bb, center, 3)
        check(night and near > far and far > PAPER or not night and near < far and far < PAPER, where .. "strongest under the book")
        local even, soft = true, true
        for j = 0, 7 do
            local middle, edge = gray(bb, center, j), gray(bb, 0, j)
            even = even and edge == gray(bb, w - 1, j)
            soft = soft and (night and middle >= edge or not night and middle <= edge)
            local before = j > 0 and gray(bb, center, j - 1) or middle
            soft = soft and (night and before >= middle or not night and before <= middle)
        end
        check(even and soft, where .. "it fades downward and to both ends")
        inside(bb, w, 8, where .. "eight rows")
    end
    screen.night_mode = false
    bb:fill(BB.Color8(PAPER))
    M.contact(bb, X, Y, w, 0)
    inside(bb, w, 0, "no ledge, no shadow")
    M.contact(bb, X, Y, w, 1)
    check(gray(bb, center, 0) < PAPER, "a ledge of one row has one row of shadow")
    inside(bb, w, 1, "one row")
    bb:free()
end

screen.night_mode, color = false, true
do -- A small cover.
    local x, y = M.depth(160, 240)
    local bb = canvas(160, 240, BB.TYPE_BBRGB32)
    M.back(bb, X, Y + y, 160 - x, 240 - y, x, y)
    check(gray(bb, 80, y - 4) < gray(bb, 80, y - 3) and gray(bb, 80, y - 3) == gray(bb, 80, y - 5), "a small cover has one line between its pages")
    bb:free()
end

do -- Wood.
    local top, base, height = 39, 59, 70
    local colors = Theme.shelfWood("oak", 1)
    local first, second = M.wood(320, height, top, colors, "clear", 1), M.wood(320, height, top, colors, "clear", 2)
    local differs = false
    for i = 0, 319 do differs = differs or first:getPixel(i, 20):getColor8().a ~= second:getPixel(i, 20):getColor8().a end
    check(differs, "two ledges of one color differ in their grain")
    local bb = canvas(320, height, BB.TYPE_BBRGB32)
    M.ledge(bb, X, Y, 320, height, first, { top = top, base = base, height = height, scale = 1 }, colors)
    check(gray(bb, 100, base) < gray(bb, 100, height - 1), "the shadow below a ledge fades")
    inside(bb, 320, height, "a wood ledge")
    for _, buffer in ipairs({ bb, first, second }) do buffer:free() end
end

for name, shade in pairs({ wood = { 174, 130, 86 }, gray = { 183, 183, 183 }, green = { 137, 179, 153 } }) do -- A ledge.
    local source = BB.new(320, 61, BB.TYPE_BBRGB32)
    source:paintRectRGB32(0, 0, 320, 61, BB.ColorRGB32(shade[1], shade[2], shade[3], 255))
    for _, kind in ipairs({ BB.TYPE_BBRGB32, BB.TYPE_BB8 }) do
        local where = name .. " ledge, " .. kindName(kind) .. ": "
        local bb = canvas(320, 61, kind)
        M.ledge(bb, X, Y, 320, 61, source)
        check(gray(bb, 12, 0) == PAPER and gray(bb, 13, 0) ~= PAPER and gray(bb, 0, 31) ~= PAPER, where .. "its ends are cut at an angle")
        local softened, solid, within = gray(bb, 9, 8), gray(bb, 10, 8), gray(bb, 100, 8)
        check(gray(bb, 8, 8) == PAPER and PAPER < softened and softened < solid, where .. "with a smooth edge")
        check(softened == gray(bb, 310, 8) and solid == gray(bb, 309, 8), where .. "the same at both ends")
        check(solid < gray(bb, 11, 8) and gray(bb, 11, 8) < within and gray(bb, 12, 8) == within, where .. "its outline fades over the angled end only")
        local even = true
        for j = 32, 51 do even = even and gray(bb, 0, j) == gray(bb, 319, j) and gray(bb, 0, j) ~= PAPER end
        check(even, where .. "the front has the full width")
        check(gray(bb, 100, 32) > within and within > gray(bb, 100, 0), where .. "its top is darker toward the wall")
        check(gray(bb, 100, 40) > gray(bb, 100, 51), where .. "its front darker toward the foot")
        check(gray(bb, 100, 52) < gray(bb, 100, 60) and gray(bb, 100, 60) < PAPER, where .. "and a shadow below")
        if kind == BB.TYPE_BBRGB32 then
            local c = bb:getPixel(X + 100, Y + 23)
            check(name == "wood" and c.r > c.g and c.g > c.b or name == "green" and c.g > c.b and c.b > c.r
                or name == "gray" and c.r == c.g and c.g == c.b, where .. "it keeps its color")
        end
        inside(bb, 320, 61, where .. "all of it")
        bb:free()
    end
    eq(source:getPixel(100, 23).r, shade[1], name .. " ledge: the picture it is made from is not changed")
    source:free()
end

do -- A pixel that is half transparent holds a color already multiplied; a ledge of two rows is drawn as it is.
    local source, bb = BB.new(120, 2, BB.TYPE_BBRGB32), canvas(120, 2, BB.TYPE_BBRGB32)
    source:paintRectRGB32(0, 0, 120, 2, BB.ColorRGB32(90, 60, 40, 128))
    M.ledge(bb, X, Y, 120, 2, source)
    local c = bb:getPixel(X, Y)
    check(math.abs(c.r - 146) <= 1 and math.abs(c.g - 116) <= 1 and math.abs(c.b - 96) <= 1, "a transparent ledge lets the background through")
    inside(bb, 120, 2, "two rows")
    bb:free()
    source:free()
end

screen.night_mode = true
for _, kind in ipairs({ BB.TYPE_BBRGB32, BB.TYPE_BB8 }) do -- Ledges at night. Stock keeps an inverted picture then.
    color = kind == BB.TYPE_BBRGB32
    for _, style in ipairs({ "wood", "grayscale" }) do
        local where = style .. " at night, " .. kindName(kind) .. ": "
        local colors = style == "wood" and Theme.shelfWood("walnut", 1, true) or Theme.shelfNightGrayscale()
        local source = M.wood(320, 70, 39, colors, style == "wood" and "clear" or nil, 1)
        local bb = canvas(320, 70, kind)
        bb:setInverse(1)
        bb:fill(BB.Color8(245))
        M.ledge(bb, X, Y, 320, 70, source, { top = 39, base = 59, height = 70, scale = 1 }, colors)
        local top, front = gray(bb, 160, 18), gray(bb, 160, 48)
        check(top < front and front < 245, where .. "the top is lighter than the front")
        check(front > 190 and top > 160, where .. "both are dark")
        check(gray(bb, 0, 0) == 245 and gray(bb, 160, 39) < front, where .. "the angled ends and the edge show")
        M.contact(bb, X + 110, Y + 25, 100, 70, { top = 39, scale = 1 }, 25)
        check(gray(bb, 160, 25) > top, where .. "a book's shadow darkens the ledge")
        bb:setInverse(0)
        local shown = bb:getPixel(X + 160, Y + 18):getColorRGB32()
        check(style == "wood" and color and shown.r > shown.g and shown.g > shown.b
            or not (style == "wood" and color) and shown.r == shown.g and shown.g == shown.b, where .. "warm wood only in color")
        bb:free()
        source:free()
    end
end
T.finish()
