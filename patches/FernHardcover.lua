-- Hardcover on Home. Paint back, cover, front, then Reading progress.
-- Only depth takes the outer size. Both book painters take the face size.
local BB = require("ffi/blitbuffer")
local Screen = require("device").screen
local ceil, floor, min, max = math.ceil, math.floor, math.min, math.max
local M = {}

local function round(n) return floor(n + 0.5) end

function M.depth(w, h)
    -- Keep the same slope on wide covers. Tiny covers stay flat.
    local scale = min(w / 284, h / 426)
    if scale < 1 / 12 then return 0, 0 end
    return round(8 * scale), round(12 * scale)
end

-- The cover artwork stays positive in Night mode. Match its inversion
-- for the boards, paper and light on the hinge.
local function material(color, fallback)
    local c = fallback
    if color then
        c = BB.ColorRGB32(color[1], color[2], color[3], 255)
        if not Screen:isColorEnabled() then c = c:getColor8() end
    end
    return Screen.night_mode and c:invert() or c
end

function M.back(bb, x, y, w, h, dx, dy)
    if dx <= 0 or dy <= 0 or w <= 0 or h <= 0 then return end
    local theme = package.loaded.kobo_theme
    local tokens = theme and theme.resolved()
    local board = material(tokens and tokens.ink, BB.COLOR_BLACK)
    local paper_color = tokens and tokens.paper
    if theme and theme.hardcoverPaper then paper_color = theme.hardcoverPaper(paper_color) end
    local paper = material(paper_color, BB.COLOR_WHITE)
    local shade = Screen.night_mode and bb.lightenRect or bb.darkenRect
    local right = x + w

    -- The fore edge rises behind the cover. Its paper sits inside the boards.
    local side_rim = max(1, round(dx / 4))
    local inset = max(1, round(dy / 3))
    for i = 0, dx - 1 do
        local top = y - round((i + 0.5) * dy / dx)
        -- Start the lower board at the face's bottom edge, then follow its slope.
        local bottom = y + h - floor(i * dy / dx)
        bb:paintRectRGB32(right + i, top, 1, bottom - top, board)
        local paper_height = bottom - side_rim - top - inset
        if i >= side_rim and i < dx - side_rim and paper_height > 0 then
            bb:paintRectRGB32(right + i, top + inset, 1, paper_height, paper)
            shade(bb, right + i, top + inset, 1, paper_height, i % 2 == 0 and 0.13 or 0.27)
        end
    end
    local top_rim = max(1, round(dy / 6))
    local upper_line = floor((dy - top_rim) / 4) * 4
    -- Move the upper line toward the cover only when two or more lines fit.
    local shift_upper = upper_line - 4 >= top_rim
    for rise = 1, dy do
        local left = x + round(rise * dx / dy)
        local top = y - rise
        bb:paintRectRGB32(left, top, w, 1, board)
        if rise >= top_rim and rise <= dy - top_rim and w > 2 * inset then
            bb:paintRectRGB32(left + inset, top, w - 2 * inset, 1, paper)
            local page_line = rise % 4 == 0
            if shift_upper and (rise == upper_line or rise == upper_line - 1) then
                page_line = rise == upper_line - 1
            end
            if page_line then
                shade(bb, left + inset, top, w - 2 * inset, 1, 0.30)
            end
        end
    end
end

-- Position across the spine and signed opacity (shadow to highlight).
local stops = { { 0, -0.53 }, { 0.15, 0.33 }, { 0.39, 0.07 },
    { 0.58, -0.27 }, { 0.65, -0.47 }, { 0.73, 0.27 }, { 1, 0 } }

function M.front(bb, x, y, w, h, dx, dy, on_artwork)
    if dx <= 0 or dy <= 0 or w <= 0 or h <= 0 then return end
    local width = round(min(w, h * 2 / 3) * 0.1)
    local k = 2
    for i = 0, width - 1 do
        local u = i / width
        while u > stops[k][1] do k = k + 1 end
        local a, b = stops[k - 1], stops[k]
        local alpha = a[2] + (b[2] - a[2]) * (u - a[1]) / (b[1] - a[1])
        if Screen.night_mode and not on_artwork then alpha = -alpha end
        local blend = alpha < 0 and bb.darkenRect or bb.lightenRect
        blend(bb, x + i, y, 1, h, math.abs(alpha))
    end
end

local function edgeBackground(bb, x, y, alpha)
    if x >= 0 and x < bb:getWidth() and y >= 0 and y < bb:getHeight() then
        local color = bb:getPixel(x, y):getColorRGB32()
        return BB.ColorRGB32(color.r, color.g, color.b, alpha)
    end
end

local contact_fade = { 0.50, 0.43, 0.33, 0.24, 0.16, 0.10, 0.058, 0.027 }
local ledge_fade = { 0.28, 0.27, 0.25, 0.22, 0.18, 0.145, 0.11, 0.075, 0.045, 0.025, 0.012 }

-- The book meets the ledge at the bottom of its cover.
function M.contact(bb, x, bottom, w, ledge_height, geometry, seat)
    if w <= 0 or ledge_height <= 0 then return end
    local shade = Screen.night_mode and bb.lightenRect or bb.darkenRect
    local scale = geometry and geometry.scale or ledge_height / 61
    local height = max(1, round(#contact_fade * scale))
    local available = geometry and geometry.top - seat or height
    local feather = min(floor((w - 1) / 2), round(w * 0.055))
    for j = 0, min(height, available) - 1 do
        local alpha = contact_fade[1 + floor(j * #contact_fade / height)]
        shade(bb, x + feather, bottom + j, w - 2 * feather, 1, alpha)
        for i = 0, feather - 1 do
            local edge_alpha = alpha * (i + 0.5) / feather
            shade(bb, x + i, bottom + j, 1, 1, edge_alpha)
            shade(bb, x + w - 1 - i, bottom + j, 1, 1, edge_alpha)
        end
    end
end

-- Draw the grain once per shelf and keep it with the cached Home background.
local grain_strength = { faint = 0.50, light = 0.85, clear = 1.32 }
local function grain(bb, w, y, h, seed, strength)
    if h < 2 then return end
    local function random()
        seed = (seed * 1664525 + 1013904223) % 4294967296
        return seed / 4294967296
    end
    local step = max(2, round(w / 150))
    for n = 1, 46 do
        local start, length = (random() - 0.16) * w, (0.13 + 0.44 * random()) * w
        local center = (0.03 + 0.94 * random()) * h
        local bend = (random() - 0.45) * 0.42 * h
        local shade = random() > 0.33 and bb.darkenRect or bb.lightenRect
        local alpha = (0.045 + 0.115 * random()) * strength
        for x = max(0, round(start)), min(w, round(start + length)) - 1, step do
            local t = (x - start) / length
            local offset = bend * math.exp(-((t - 0.52) / 0.25) ^ 2)
                + math.sin(x * 10 / w + n * 0.83) * 0.55
            local line = y + max(0, min(h - 1, round(center + offset)))
            shade(bb, x, line, min(step, w - x, round(start + length) - x), 1,
                alpha * max(0, min(1, t / 0.24, (1 - t) / 0.26)))
        end
    end
    local knot_x, knot_y = round(w * (0.23 + 0.16 * random())), y + floor(h / 2)
    local knot_w = round(w * (0.018 + 0.006 * random()))
    for ring = 0, 2 do
        local radius = max(1, round(knot_w * (1 - 0.18 * ring)))
        for dx = -radius, radius do
            local rise = round(math.sqrt(1 - (dx / radius) ^ 2) * (0.7 + ring * 0.65))
            local alpha = strength * (0.095 - ring * 0.018)
            if knot_x + dx >= 0 and knot_x + dx < w and knot_y - rise >= y and knot_y + rise < y + h then
                bb:darkenRect(knot_x + dx, knot_y - rise, 1, 1, alpha)
                if rise > 0 then bb:darkenRect(knot_x + dx, knot_y + rise, 1, 1, alpha) end
            end
        end
    end
end

function M.wood(w, h, top, colors, visibility, row)
    local bb = BB.new(w, h, BB.TYPE_BBRGB32)
    local strength = grain_strength[visibility] or grain_strength.clear
    bb:paintRectRGB32(0, 0, w, top, material(colors[1], BB.COLOR_WHITE))
    bb:paintRectRGB32(0, top, w, h - top, material(colors[2], BB.COLOR_WHITE))
    if visibility then
        if Screen.night_mode then strength = strength * 0.42 end
        grain(bb, w, 0, top, 439 + 413 * row, strength)
        grain(bb, w, top, h - top, 616 + 413 * row, strength)
    end
    return bb
end

function M.ledge(bb, x, y, w, h, source, geometry, wood)
    if not source or w <= 0 or h <= 0 then return end
    if h < 6 or w < 6 then
        bb:pmulalphablitFrom(source, x, y, 0, 0, w, h)
        return
    end
    local scale = geometry and geometry.scale or h / 61
    local top = min(h, geometry and geometry.top or round(h * 32 / 61))
    local base = min(h, geometry and geometry.base or round(h * 52 / 61))
    local bevel = min(base - top, max(1, round(scale * 3)))
    local limit = floor((w - 1) / 2)
    local slope, lip = min(round(scale * 13), limit), max(1, round(scale * 2))
    local outline = 1.8 * scale * math.sqrt(1 + (slope / top) ^ 2)
    local shade = 0.53 * 0.5 -- Blend with a half-tone of the shelf at the approved opacity.
    local darken = Screen.night_mode and bb.lightenRect or bb.darkenRect
    for j = 0, top - 1 do
        local edge = slope * (top - j) / top
        local inset = floor(edge)
        local left, right, row = x + inset, x + w - inset - 1, y + j
        -- Blend only the outermost pixel on each angled end.
        local fraction = edge - inset
        local alpha = round(255 * fraction)
        local left_bg, right_bg
        if alpha > 0 then
            left_bg = edgeBackground(bb, left, row, alpha)
            right_bg = edgeBackground(bb, right, row, alpha)
        end
        local span = w - 2 * inset
        bb:pmulalphablitFrom(source, left, row, inset, j, span, 1)
        if j < lip then
            if wood then
                local back = material(wood[5], BB.COLOR_BLACK):getColorRGB32()
                bb:blendRectRGB32(left, row, span, 1, BB.ColorRGB32(back.r, back.g, back.b, 96))
            else
                bb:darkenRect(left, row, span, 1, 0.2)
            end
        elseif not wood then
            bb:lightenRect(left, row, span, 1, 0.28)
        end
        if slope > 0 then
            -- Keep the outline inside the angled ends so the shelf's footprint stays fixed.
            local stop = fraction + outline
            for i = 0, min(ceil(stop), floor(span / 2)) - 1 do
                local start = max(0, fraction - i)
                local coverage = (min(1, stop - i) - start) / (1 - start)
                darken(bb, left + i, row, 1, 1, shade * coverage)
                darken(bb, right - i, row, 1, 1, shade * coverage)
            end
        end
        if left_bg then bb:blendRectRGB32(left, row, 1, 1, left_bg) end
        if right_bg then bb:blendRectRGB32(right, row, 1, 1, right_bg) end
    end
    if base > top then
        bb:pmulalphablitFrom(source, x, y + top, 0, top, w, base - top)
        if wood then
            bb:paintRectRGB32(x + 1, y + top, w - 2, bevel, material(wood[3], BB.COLOR_WHITE))
            local edge = min(base - top, max(1, round(scale * 2)))
            bb:paintRectRGB32(x + 1, y + base - edge, w - 2, edge, material(wood[4], BB.COLOR_BLACK))
        else
            bb:lightenRect(x + 1, y + top, w - 2, bevel, 0.52)
            bb:darkenRect(x, y + top + bevel, w, base - top - bevel, 0.1)
            bb:darkenRect(x + 1, y + base - bevel, w - 2, bevel, 0.27)
        end
    end
    local shadow_height = (geometry and geometry.height or h) - base
    for j = 0, h - base - 1 do
        local band = floor(j * #ledge_fade / shadow_height)
        local inset = min(limit, round((2 + 1.15 * band) * scale))
        darken(bb, x + inset, y + base + j, w - 2 * inset, 1, ledge_fade[band + 1])
    end
end

return M
