-- Candidate color steps for the Kobo Libra Colour in Light mode.
local colors = {
    levels = { 0, 17, 34, 51, 68, 85, 102, 119, 136, 153, 170, 187, 204, 221, 238, 255 },
    higher_tide = { { 238, 221, 221 }, { 255, 238, 221 }, { 221, 238, 238 }, { 204, 221, 238 }, { 238, 221, 238 } },
    wood = { 221, 204, 170 },
}
local ffi = require("ffi")
local BB = require("ffi/blitbuffer")
local bit = require("bit")
local band, bxor, rshift = bit.band, bit.bxor, bit.rshift
local M = {}

function M.enabled(screen, chooser)
    return screen.hw_dithering and rawget(screen, "waveform_color") ~= nil
        and not screen.night_mode and screen.isColorEnabled and screen:isColorEnabled()
        and not (chooser.ui and chooser.ui.selected_files)
        or false
end

-- Give hue extra weight in OKLab so neighboring tints stay distinct.
local levels, lower, upper = colors.levels, {}, {}
local lo = 1
for value = 0, 255 do
    while lo < #levels and value >= levels[lo + 1] do lo = lo + 1 end
    lower[value] = lo
    upper[value] = value > levels[lo] and lo < #levels and lo + 1 or lo
end

local linear, labs, color_keys, color_values
local function lab(r, g, b)
    r, g, b = linear[r], linear[g], linear[b]
    local l = (0.4122214708*r + 0.5363325363*g + 0.0514459929*b) ^ (1/3)
    local m = (0.2119034982*r + 0.6806995451*g + 0.1073969566*b) ^ (1/3)
    local s = (0.0883024619*r + 0.2817188376*g + 0.6299787005*b) ^ (1/3)
    return 0.2104542553*l + 0.7936177850*m - 0.0040720468*s,
        1.9779984951*l - 2.4285922050*m + 0.4505937099*s,
        0.0259040371*l + 0.7827717662*m - 0.8086757660*s
end

local function initPalette()
    linear, labs = {}, {}
    for c = 0, 255 do
        local v = c / 255
        linear[c] = v <= 0.04045 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
    end
    color_keys, color_values = ffi.new("uint32_t[8192]"), ffi.new("uint32_t[8192]")
end

local function grayLevel(v)
    local lo, hi = levels[lower[math.floor(v)]], levels[upper[math.ceil(v)]]
    return v - lo < hi - v and lo or hi
end

function M.nearest(r, g, b)
    -- Preserve neutrality in grayscale artwork and gray near-neutral pixels.
    if math.max(r, g, b) - math.min(r, g, b) <= 3 then
        local gray = grayLevel(0.2126*r + 0.7152*g + 0.0722*b)
        return gray, gray, gray
    end
    if not linear then initPalette() end
    local key = r * 65536 + g * 256 + b
    local slot = band(bxor(key, rshift(key, 11)), 8191)
    local chosen
    if color_keys[slot] == key + 1 then
        chosen = color_values[slot]
    else
        local l, a, v = lab(r, g, b)
        local chroma = math.sqrt(a * a + v * v)
        if chroma < 0.010 then
            chosen = grayLevel(0.2126*r + 0.7152*g + 0.0722*b) * 65793
        else
            local hue_weight = 6 * chroma
            local best = math.huge
            for ir = lower[r], upper[r] do
                local cr = levels[ir]
                for ig = lower[g], upper[g] do
                    local cg = levels[ig]
                    for ib = lower[b], upper[b] do
                        local cb = levels[ib]
                        local candidate = cr * 65536 + cg * 256 + cb
                        local tone = labs[candidate]
                        if not tone then
                            local tl, ta, tv = lab(cr, cg, cb)
                            local chroma = math.sqrt(ta * ta + tv * tv)
                            tone = { tl, ta, tv, chroma > 1e-5 and 1 / chroma or 0 }
                            labs[candidate] = tone
                        end
                        local dl, da, dv = l - tone[1], a - tone[2], v - tone[3]
                        local projection = (a * tone[2] + v * tone[3]) * tone[4]
                        local distance = dl * dl + da * da + dv * dv - hue_weight * projection
                        if distance < best then best, chosen = distance, candidate end
                    end
                end
            end
        end
        color_keys[slot], color_values[slot] = key + 1, chosen
    end
    return rshift(chosen, 16), band(rshift(chosen, 8), 255), band(chosen, 255)
end

-- Keep supported fine strokes and remove isolated pixels from JPEG edges.
local function cleanSpecks(bytes, width, height, stride, channels)
    if width < 3 or height < 3 then return end
    local row_type = ffi.typeof("uint32_t[?]")
    local above, row, below = row_type(width + 2), row_type(width + 2), row_type(width + 2)
    local function readRow(dest, y)
        local src = bytes + y * stride
        for x = 0, width - 1 do
            local i = x * channels
            dest[x + 1] = channels == 1 and src[i] or src[i] * 65536 + src[i + 1] * 256 + src[i + 2]
        end
        dest[0], dest[width + 1] = dest[1], dest[width]
    end
    local counts, nearby = {}, {}
    local function replacement(x, center, left, right, up, down)
        -- Keep a supported stroke or contour. Replace unsupported pixels with
        -- a neighborhood majority, including a 4–4 split across an edge.
        nearby[1], nearby[2], nearby[3], nearby[4] = left, right, up, down
        nearby[5], nearby[6], nearby[7], nearby[8] = above[x - 1], above[x + 1], below[x - 1], below[x + 1]
        local best, votes = center, 3
        for _, value in ipairs(nearby) do
            local count = (counts[value] or 0) + 1
            counts[value] = count
            if count > votes then best, votes = value, count end
        end
        if (counts[center] or 0) >= 2 then best = center end
        for _, value in ipairs(nearby) do counts[value] = nil end
        return best
    end
    readRow(above, 0)
    readRow(row, 0)
    for y = 0, height - 1 do
        local out = bytes + y * stride
        readRow(below, math.min(y + 1, height - 1))
        for x = 1, width do
            local center = row[x]
            local left, right, up, down = row[x - 1], row[x + 1], above[x], below[x]
            local has_neighbor = center == left or center == right
            if not ((has_neighbor and (center == up or center == down))
                    or (center == left and center == right) or (center == up and center == down)) then
                local color = replacement(x, center, left, right, up, down)
                if color ~= center then
                    local i = (x - 1) * channels
                    if channels == 1 then
                        out[i] = color
                    else
                        out[i], out[i + 1], out[i + 2] = rshift(color, 16), band(rshift(color, 8), 255), band(color, 255)
                    end
                end
            end
        end
        above, row, below = row, below, above
    end
end

-- These palettes follow the artwork. Higher tide has five solid bands, so
-- a JPEG fringe should join a neighboring band rather than gain a new color.
local tide_sources = {
    { 240, 231, 226 }, { 247, 240, 230 }, { 220, 234, 234 }, { 214, 228, 237 }, { 229, 223, 235 },
}
local function tideBand(r, g, b)
    local best, index = math.huge, nil
    for i, source in ipairs(tide_sources) do
        local dr, dg, db = r - source[1], g - source[2], b - source[3]
        local distance = dr * dr + dg * dg + db * db
        if distance < best then best, index = distance, i end
    end
    return index
end

local function woodColor()
    -- Wood's smooth ground is one beige. Wood grain keeps its own texture.
    return unpack(colors.wood)
end

local function softGray(r, g, b)
    local value = grayLevel(0.2126*r + 0.7152*g + 0.0722*b)
    return value, value, value
end

local backgrounds = {
    ["shelf-wood"] = woodColor,
    ["shelf-wood-roomy"] = woodColor,
    ["m7-1"] = softGray, ["m7-2"] = softGray, ["m7-4"] = softGray,
    ["m8-1"] = softGray, ["m8-2"] = softGray, ["m8-4"] = softGray,
}

-- In each column the palette follows the painted bands from top to bottom.
-- Confirm a transition with the next source pixel before advancing, so a
-- JPEG fringe never introduces a second edge in that column.
local function paintTide(bytes, width, height, stride, channels)
    local last = ffi.new("uint8_t[?]", width)
    local prev_r, prev_g, prev_b, mapped
    for y = 0, height - 1 do
        local row = bytes + y * stride
        local next_row = row + stride
        for x = 0, width - 1 do
            local offset = x * channels
            local r, g, b = row[offset], row[offset + 1], row[offset + 2]
            if r ~= prev_r or g ~= prev_g or b ~= prev_b then
                mapped = tideBand(r, g, b)
                prev_r, prev_g, prev_b = r, g, b
            end
            local band = mapped
            if band < last[x] or (band > last[x] and last[x] > 0 and y + 1 < height
                    and tideBand(next_row[offset], next_row[offset + 1], next_row[offset + 2]) < band) then
                band = last[x]
            end
            local color = colors.higher_tide[band]
            row[offset], row[offset + 1], row[offset + 2] = color[1], color[2], color[3]
            last[x] = band
        end
    end
end

-- Home backgrounds and the ledge rasters are unrotated, owned buffers.
local function quantize(image, background)
    local kind = image:getType()
    local channels = kind == BB.TYPE_BBRGB32 and 4 or kind == BB.TYPE_BBRGB24 and 3 or kind == BB.TYPE_BB8 and 1
    if not channels or image:getRotation() ~= 0 or image:getInverse() ~= 0 then return false end
    local bytes = ffi.cast("uint8_t *", image.data)
    local width, height, stride = image:getWidth(), image:getHeight(), tonumber(image.stride)
    if background == "c1-4" and channels > 1 then
        paintTide(bytes, width, height, stride, channels)
        return true
    end
    local nearest = backgrounds[background] or M.nearest
    local last_r, last_g, last_b, mapped_r, mapped_g, mapped_b
    for y = 0, height - 1 do
        local row = bytes + y * stride
        if channels == 1 then
            for x = 0, width - 1 do row[x] = grayLevel(row[x]) end
        else
            for x = 0, width - 1 do
                local index = x * channels
                local r, g, b = row[index], row[index + 1], row[index + 2]
                if r ~= last_r or g ~= last_g or b ~= last_b then
                    mapped_r, mapped_g, mapped_b = nearest(r, g, b)
                    last_r, last_g, last_b = r, g, b
                end
                row[index], row[index + 1], row[index + 2] = mapped_r, mapped_g, mapped_b
            end
        end
    end
    if nearest ~= woodColor then cleanSpecks(bytes, width, height, stride, channels) end
    return true
end

function M.prepare(layer)
    if layer.image and quantize(layer.image, layer.key) then layer.color_ledges = {} end
end

function M.clear(layer)
    local cache = layer.color_ledges
    layer.color_ledges = nil
    for _, ledge in pairs(cache or {}) do ledge.image:free() end
end

-- Composite the existing ledge over the background before snapping the
-- results. Quantizing the source alone would miss the blend on angled ends,
-- bevel and shadow. Keep one entry per shelf row in each layout.
function M.paintLedge(layer, slot, bb, x, y, w, h, source, binding, geometry, tones)
    local cache = layer.color_ledges
    if not cache or w <= 0 or h <= 0 then return false end
    local left, top = x - layer.x, y - layer.y
    if left < 0 or top < 0 or left + w > layer.w or top + h > layer.h then return false end
    local scale, edge, base, height
    if geometry then scale, edge, base, height = geometry.scale, geometry.top, geometry.base, geometry.height end
    local ledge = cache[slot]
    if not ledge or ledge.left ~= left or ledge.top ~= top or ledge.w ~= w or ledge.h ~= h
            or ledge.source ~= source or ledge.binding ~= binding or ledge.scale ~= scale
            or ledge.edge ~= edge or ledge.base ~= base or ledge.height ~= height then
        local image
        local ok, prepared = pcall(function()
            image = BB.new(w, h, BB.TYPE_BBRGB32)
            image:blitFrom(layer.image, 0, 0, left, top, w, h)
            if binding then
                binding.ledge(image, 0, 0, w, h, source, geometry, tones)
            else
                image:pmulalphablitFrom(source, 0, 0, 0, 0, w, h)
            end
            return quantize(image)
        end)
        if not ok or not prepared then
            if image then image:free() end
            return false
        end
        cache[slot] = { image = image, left = left, top = top, w = w, h = h,
            source = source, binding = binding, scale = scale, edge = edge, base = base, height = height }
        if ledge then ledge.image:free() end
        ledge = cache[slot]
    end
    bb:blitFrom(ledge.image, x, y, 0, 0, w, h)
    return true
end

return M
