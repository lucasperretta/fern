-- Sleep screen cover affects only the book cover selected for sleep: whether it
-- is cropped, what fills the space around it and its shadow. KOReader still
-- decides whether a cover is allowed and handles rotation and messages.
-- FernSleepCovers.lua keeps finished pictures, so that sleep need not draw them.
-- FernAiSides.lua adds AI sides and AI whole cover, which an image service paints ahead.
local Screen = require("device").screen
local SleepScreen = require("ui/screensaver")
local BookList = require("ui/widget/booklist")
local RenderImage = require("ui/renderimage")
local Blitbuffer = require("ffi/blitbuffer")
local logger = require("logger")
local ffi = require("ffi")
local _ = require("gettext")
local abs, ceil, exp, floor, min, max = math.abs, math.ceil, math.exp, math.floor, math.min, math.max

local Crop = {}
local setting = "fern_sleep_cover_crop"
local override = "fern_sleep_cover_always_crop"
local fill_setting = "fern_sleep_cover_fill"
local shadow_setting = "fern_sleep_cover_shadow"
local blend_setting = "fern_sleep_cover_blend"
local blur_setting = "fern_sleep_cover_blur"

-- In the order the Sleep screen cover page steps through them.
Crop.MODES = {
    { "home", _("Match Home") }, { "always", _("Always crop") }, { "never", _("Never crop") },
}
Crop.FILLS = {
    { "black", _("Black") }, { "white", _("White") }, { "color", _("Cover color") },
    { "blur", _("Blurred cover") }, { "blurdim", _("Blurred, dimmed") },
    { "stretch", _("Stretched edges") }, { "mirror", _("Mirrored edges") },
    { "fadeblack", _("Fade to black") }, { "fadewhite", _("Fade to white") },
}

-- What each fill paints: one gray level (flat), the average of each edge
-- (average), or a softened copy of the enlarged cover, of its outermost pixels
-- or of its reflection. `soften` is the blur's standard deviation in pixels on
-- a screen 1264 wide, `keep` the share of light left, `fade` the level reached
-- at the screen's edge.
local recipes = {
    black = { flat = 0 },
    white = { flat = 255 },
    color = { average = true },
    blur = { from = "cover", soften = 40 },
    blurdim = { from = "cover", soften = 40, keep = 0.55 },
    stretch = { from = "edge", soften = 16 },
    mirror = { from = "mirror", soften = 10, keep = 0.85 },
    fadeblack = { from = "edge", soften = 26, fade = 0 },
    fadewhite = { from = "edge", soften = 26, fade = 255 },
}
local ENLARGE = 1.12 -- the blurred copy, beyond filling the screen
local EDGE_STRIP = 0.03 -- the share of the cover that Cover color averages
Crop.BLEND_MAX = 20 -- the largest share of the cover, in percent, that blends on each side
Crop.BLUR_MIN, Crop.BLUR_MAX = 100, 300
local SHADOW = { strength = 0.65, soften = 22, drop = 8 }

function Crop.mode()
    local mode = G_reader_settings:readSetting(setting)
    if mode == "never" or mode == "always" then return mode end
    return "home"
end

function Crop.setMode(mode)
    if mode == "never" or mode == "always" or mode == "home" then
        G_reader_settings:saveSetting(setting, mode)
    end
end

function Crop.limit()
    -- KOReader displays book covers in portrait even after reading in landscape.
    local value = tonumber(G_reader_settings:readSetting("library_grid_crop_tolerance")) or 12
    return max(0, min(30, value))
end

function Crop.forced(settings)
    return settings ~= nil and settings:isTrue(override)
end

function Crop.setForced(settings, enabled)
    if enabled then settings:makeTrue(override) else settings:delSetting(override) end
end

-- The choice in Around the cover.
function Crop.choice()
    local fill = G_reader_settings:readSetting(fill_setting)
    return recipes[fill] and fill or "blur"
end

-- What it fills with: "ai" for AI sides and for AI whole cover, which Crop.whole() tells apart.
function Crop.whole() return Crop.choice() == "aiwhole" end
function Crop.fill() return Crop.whole() and "ai" or Crop.choice() end

function Crop.setFill(fill)
    if recipes[fill] then G_reader_settings:saveSetting(fill_setting, fill) end
end

function Crop.shadow()
    return G_reader_settings:isTrue(shadow_setting)
end

function Crop.setShadow(enabled)
    G_reader_settings:saveSetting(shadow_setting, enabled and true or false)
end

-- Whether the fill in use is a soft one that the cover's edges can run into. The
-- shadow marks those same edges, so the two exclude each other. AI sides have no
-- shadow: until a picture is ready, Blurred cover shows without one.
function Crop.canBlend()
    return recipes[Crop.fill()].from ~= nil and (Crop.fill() == "ai" or not Crop.shadow())
end

-- The chosen percentage, also while it does not apply.
function Crop.blend()
    local value = tonumber(G_reader_settings:readSetting(blend_setting)) or 10
    return max(0, min(Crop.BLEND_MAX, floor(value + 0.5)))
end

function Crop.setBlend(value)
    G_reader_settings:saveSetting(blend_setting, max(0, min(Crop.BLEND_MAX, floor(value + 0.5))))
end

-- How soft the fills are, in percent of each one's own `soften`.
function Crop.canBlur()
    return recipes[Crop.fill()].from ~= nil
end

function Crop.blur()
    local value = tonumber(G_reader_settings:readSetting(blur_setting)) or 100
    return max(Crop.BLUR_MIN, min(Crop.BLUR_MAX, floor(value + 0.5)))
end

function Crop.setBlur(value)
    G_reader_settings:saveSetting(blur_setting, max(Crop.BLUR_MIN, min(Crop.BLUR_MAX, floor(value + 0.5))))
end

local function bookSettings(ui, file)
    file = file or G_reader_settings:readSetting("lastfile")
    if not file then return end
    if ui.document and ui.document.file == file then return ui.doc_settings end
    if BookList.hasBookBeenOpened(file) then return BookList.getDocSettings(file) end
end

-- ── The cover on the screen ─────────────────────────────────────────────
-- How a w × h cover meets a W × H screen: "crop" and the centered part that
-- fills the screen, "bars" when it leaves space, or nothing when KOReader's
-- own fit fills the screen. `turned` says KOReader turns the cover a quarter
-- turn, so that W × H is the screen as the unturned cover meets it.
local function fit(w, h, W, H, mode, turned)
    if w * H == h * W then return end
    local crop = mode == "always"
    if mode == "home" then
        -- As on Home, compare the retained fraction after rounding to pixels.
        local limit = Crop.limit()
        local scale = max(W / w, H / h)
        local retained = 1 - limit / 100
        crop = limit > 0 and W / floor(w * scale + 0.5) >= retained and H / floor(h * scale + 0.5) >= retained
    end
    if crop then
        -- Crop before scaling to bound memory even for a very wide cover.
        local cw = max(1, min(w, floor(h * W / H + 0.5)))
        local ch = max(1, min(h, floor(w * H / W + 0.5)))
        return "crop", { x = floor((w - cw) / 2), y = floor((h - ch) / 2), w = cw, h = ch }
    end
    if not G_reader_settings:isFalse("screensaver_stretch_images") then
        -- KOReader's own stretch setting, tested as its ImageWidget does: on
        -- the turned cover against the screen, which is not the same number.
        local limit = G_reader_settings:readSetting("screensaver_stretch_limit_percentage")
        local ratio = (w / h) / (W / H)
        if turned then ratio = 1 / ratio end
        if not limit or abs(100 - ratio * 100) <= limit then return end
    end
    return "bars"
end

-- Where an uncropped cover sits: KOReader's best fit, centered as ImageWidget
-- centers it. The side that touches the screen is set to its exact length,
-- which ImageWidget can round one pixel short.
local function place(w, h, W, H)
    local scale = min(W / w, H / h)
    local dw, dh = max(1, floor(w * scale)), max(1, floor(h * scale))
    if W / w <= H / h then dw = W else dh = H end
    return { x = ceil((W - dw) / 2), y = ceil((H - dh) / 2), w = dw, h = dh }
end

-- Run work(own), then free every bitmap given to own() except the one returned.
local function scoped(work)
    local made = {}
    local function own(bb)
        made[#made + 1] = bb
        return bb
    end
    local ok, result = pcall(work, own)
    for _i, bb in ipairs(made) do
        if not ok or bb ~= result then bb:free() end
    end
    if not ok then error(result, 0) end
    return result
end

-- A new bitmap of the given part of a cover at width × height.
local function scaledPart(own, source, x, y, w, h, width, height)
    if w == width and h == height then
        -- A no-op scale would return a view into the soon-to-be-freed source.
        local copy = own(Blitbuffer.new(width, height, source:getType()))
        copy:blitFrom(source, 0, 0, x, y, width, height)
        return copy
    end
    return own(RenderImage:scaleBlitBuffer(source:viewport(x, y, w, h), width, height, false))
end

-- ── The fill ────────────────────────────────────────────────────────────
-- Everything soft is made on a coarse grid, two cells to a standard deviation,
-- covering one bar and a margin around it, and drawn up to size smoothly. The
-- grid is as fine for a preview as for the screen, so both look the same.
local CELLS = 2 -- the standard deviation, in cells
local REACH = 5 -- the blur's radius, in cells
local MARGIN = REACH + 1
-- The blur's weights, from the middle cell to the farthest.
local k0, k1, k2, k3, k4, k5
do
    local weights, sum = {}, 0
    for i = 0, REACH do
        weights[i] = exp(-i * i / (2 * CELLS * CELLS))
        sum = sum + (i == 0 and 1 or 2) * weights[i]
    end
    k0, k1, k2 = weights[0] / sum, weights[1] / sum, weights[2] / sum
    k3, k4, k5 = weights[3] / sum, weights[4] / sum, weights[5] / sum
end

-- Pixels of a part of a bitmap, in the canvas's own layout.
local function pixels(own, canvas, bb, x, y, w, h)
    local copy = own(Blitbuffer.new(w, h, canvas.type))
    copy:blitFrom(bb, 0, 0, x, y, w, h)
    return ffi.cast("const uint8_t*", copy.data), tonumber(copy.stride)
end

-- The mean color of a strip of the cover.
local function averageColor(own, canvas, source, x, y, w, h)
    local px, stride = pixels(own, canvas, source, x, y, w, h)
    local mean = {}
    for c = 0, canvas.channels - 1 do
        local sum = 0
        for row = 0, h - 1 do
            for at = row * stride + c, row * stride + (w - 1) * canvas.bytes + c, canvas.bytes do
                sum = sum + px[at]
            end
        end
        mean[c] = sum / (w * h)
    end
    return mean
end

-- The cover's two outermost pixels on one side, averaged into `count` steps
-- along that side and written to the planes' border.
local function edgeLine(own, canvas, source, planes, side, last, count)
    local sw, sh = source:getWidth(), source:getHeight()
    local depth, length = min(2, side and sw or sh), side and sh or sw
    local px, stride = pixels(own, canvas, source, side and last and sw - depth or 0,
        not side and last and sh - depth or 0, side and depth or sw, side and sh or depth)
    local along, across = side and stride or canvas.bytes, side and canvas.bytes or stride
    for c = 0, canvas.channels - 1 do
        for i = 0, count - 1 do
            local from = floor(i * length / count)
            local to = max(from, floor((i + 1) * length / count) - 1)
            local sum = 0
            for step = from, to do
                for d = 0, depth - 1 do sum = sum + px[step * along + d * across + c] end
            end
            local at = last and (side and planes.w or planes.h) + 1 or 0
            local cell = side and (i + 1) * planes.row + at or at * planes.row + i + 1
            planes[c][cell] = sum / ((to - from + 1) * depth)
        end
    end
end

-- A small copy of the cover as one plane per channel, with a one-cell border
-- that holds the outermost pixels when a fill pulls them out.
local function smallCover(own, canvas, source, w, h, side, edges)
    local small = scaledPart(own, source, 0, 0, source:getWidth(), source:getHeight(), w, h)
    local px, stride = pixels(own, canvas, small, 0, 0, w, h)
    local planes = { w = w, h = h, row = w + 2 }
    for c = 0, canvas.channels - 1 do
        local plane = ffi.new("float[?]", (w + 2) * (h + 2))
        for y = 0, h - 1 do
            for x = 0, w - 1 do
                plane[(y + 1) * (w + 2) + x + 1] = px[y * stride + x * canvas.bytes + c]
            end
        end
        planes[c] = plane
    end
    if edges then
        for _i, last in ipairs{ false, true } do
            edgeLine(own, canvas, source, planes, side, last, side and h or w)
        end
    end
    return planes
end

-- Along one axis, the two cells of the small cover (`size` cells, drawn from
-- `start` over `length` pixels) that each grid cell mixes, and their shares.
local function sampler(cells, origin, q, start, length, size, from)
    local low, high, share = ffi.new("int[?]", cells), ffi.new("int[?]", cells), ffi.new("float[?]", cells)
    for i = 0, cells - 1 do
        local u = (origin + (i + 0.5) * q - start) / length
        if from == "edge" and (u < 0 or u > 1) then
            low[i] = u < 0 and 0 or size + 1
            high[i] = low[i]
        else
            if from == "mirror" then
                u = u % 2
                if u > 1 then u = 2 - u end
            end
            local at = max(0, min(size - 1, u * size - 0.5))
            low[i] = floor(at) + 1
            high[i] = min(low[i] + 1, size)
            share[i] = at - floor(at)
        end
    end
    return low, high, share
end

-- Blur the cells at least REACH from the grid's border: the margin is there so
-- that these are all a bar needs.
local function blurAlong(from, to, step, x0, x1, y0, y1, w)
    local s2, s3, s4, s5 = 2 * step, 3 * step, 4 * step, 5 * step
    for y = y0, y1 do
        for i = y * w + x0, y * w + x1 do
            to[i] = k0 * from[i] + k1 * (from[i - step] + from[i + step]) + k2 * (from[i - s2] + from[i + s2])
                + k3 * (from[i - s3] + from[i + s3]) + k4 * (from[i - s4] + from[i + s4])
                + k5 * (from[i - s5] + from[i + s5])
        end
    end
end

local function soften(grid, spare, w, h)
    blurAlong(grid, spare, 1, REACH, w - 1 - REACH, 0, h - 1, w)
    blurAlong(spare, grid, w, REACH, w - 1 - REACH, REACH, h - 1 - REACH, w)
end

-- The softened grid behind one bar.
local function softGrid(canvas, planes, bar, box, side, q, from)
    local w, h = ceil(bar.w / q) + 2 * MARGIN, ceil(bar.h / q) + 2 * MARGIN
    local x0, x1, xs = sampler(w, bar.x - MARGIN * q, q, box.x, box.w, planes.w, side and from)
    local y0, y1, ys = sampler(h, bar.y - MARGIN * q, q, box.y, box.h, planes.h, not side and from)
    local grid, spare = { w = w, h = h, q = q }, ffi.new("float[?]", w * h)
    for c = 0, canvas.channels - 1 do
        local plane, cells = planes[c], ffi.new("float[?]", w * h)
        for y = 0, h - 1 do
            local top, bottom, sy = y0[y] * planes.row, y1[y] * planes.row, ys[y]
            for x = 0, w - 1 do
                local a, b, sx = x0[x], x1[x], xs[x]
                local upper = plane[top + a] + (plane[top + b] - plane[top + a]) * sx
                local lower = plane[bottom + a] + (plane[bottom + b] - plane[bottom + a]) * sx
                cells[y * w + x] = upper + (lower - upper) * sy
            end
        end
        soften(cells, spare, w, h)
        grid[c] = cells
    end
    return grid
end

-- The enlarged copy brings light letters and shapes from the middle of the cover
-- next to edges that are darker, so its bars looked paler than the cover. Keep the
-- color of the cover's own edge there (`edge`, the grid of its outermost pixels) and
-- of the copy only how it changes from the edge outward, less of what is lighter.
local LIGHTER, DARKER = 0.2, 0.5
local function anchor(canvas, grid, edge, side, last, seam)
    local w, h = grid.w, grid.h
    seam = max(0, min((side and w or h) - 1, floor(seam / grid.q + MARGIN)))
    for c = 0, canvas.channels - 1 do
        local copy, own = grid[c], edge[c]
        for y = 0, h - 1 do
            for x = 0, w - 1 do
                local at, along = y * w + x, side and x or y
                if last and along > seam or not last and along < seam then
                    local change = copy[at] - copy[side and y * w + seam or seam * w + x]
                    own[at] = max(0, min(255, own[at] + change * (change > 0 and LIGHTER or DARKER)))
                end
            end
        end
    end
    return edge
end

-- A grid of one color.
local function flatGrid(canvas, color)
    local grid = { w = 2, h = 2 }
    for c = 0, canvas.channels - 1 do
        grid[c] = ffi.new("float[4]")
        for i = 0, 3 do grid[c][i] = type(color) == "table" and color[c] or color end
    end
    return grid
end

-- The share of a normal distribution below z (within 0.002).
local function below(z)
    local half = 0.5 * math.sqrt(1 - exp(-2 * z * z / math.pi))
    return z < 0 and 0.5 - half or 0.5 + half
end

-- What each pixel along one side of a bar needs: its cell in the grid, how far
-- the fade has come (0 at the cover and in the `under` pixels below it, 1 at the
-- screen's edge) and how much of the shadow of `length` pixels from `from`,
-- blurred by `blur`, falls there.
local function steps(start, count, grid, fades, last, under, blur, from, length)
    local list = { cell = ffi.new("int[?]", count), share = ffi.new("float[?]", count),
        fade = ffi.new("float[?]", count), dark = ffi.new("float[?]", count) }
    for i = 0, count - 1 do
        if grid.q then
            local at = (i + 0.5) / grid.q + MARGIN - 0.5
            list.cell[i] = floor(at)
            list.share[i] = at - floor(at)
        end
        if fades then
            local bar = count - under
            list.fade[i] = bar > 1 and max(0, (last and i or count - 1 - i) - under) / (bar - 1) or 1
        end
        if blur then
            local at = start + i + 0.5 - from
            list.dark[i] = below(at / blur) - below((at - length) / blur)
        end
    end
    return list
end

local function paintBar(canvas, bar, grid, recipe, across, down, strength)
    local px, bytes = ffi.cast("uint8_t*", canvas.bb.data), canvas.bytes
    local stride, w = tonumber(canvas.bb.stride), grid.w
    local keep, target = recipe.keep or 1, recipe.fade or 0
    local cell, share, fade_x, dark_x = across.cell, across.share, across.fade, across.dark
    for y = 0, bar.h - 1 do
        local line = (bar.y + y) * stride + bar.x * bytes
        local top, sy, fade_y, dark_y = down.cell[y] * w, down.share[y], down.fade[y], strength * down.dark[y]
        for c = 0, canvas.channels - 1 do
            local plane = grid[c]
            for x = 0, bar.w - 1 do
                local at, sx = top + cell[x], share[x]
                local upper = plane[at] + (plane[at + 1] - plane[at]) * sx
                local lower = plane[at + w] + (plane[at + w + 1] - plane[at + w]) * sx
                local fade = fade_x[x] + fade_y
                local value = (upper + (lower - upper) * sy) * keep * (1 - fade) + target * fade
                px[line + x * bytes + c] = value * (1 - dark_y * dark_x[x]) + 0.5
            end
        end
        if bytes == 4 then
            for x = 0, bar.w - 1 do px[line + x * 4 + 3] = 0xFF end
        end
    end
end

-- Mix the cover's outer `depth` pixels with the fill already painted there: all
-- fill at the edge, all cover at the inner end.
local function mixEdge(own, canvas, cover, box, side, last, depth)
    local w, h = side and depth or box.w, side and box.h or depth
    local x, y = side and last and box.w - depth or 0, not side and last and box.h - depth or 0
    local from, from_stride = pixels(own, canvas, cover, x, y, w, h)
    local to, stride = ffi.cast("uint8_t*", canvas.bb.data), tonumber(canvas.bb.stride)
    local bytes, share = canvas.bytes, ffi.new("float[?]", depth)
    for i = 0, depth - 1 do
        local t = ((last and depth - 1 - i or i) + 0.5) / depth
        share[i] = t * t * (3 - 2 * t)
    end
    for row = 0, h - 1 do
        local line, own_line = (box.y + y + row) * stride + (box.x + x) * bytes, row * from_stride
        for column = 0, w - 1 do
            local part = share[side and column or row]
            for at = column * bytes, column * bytes + canvas.channels - 1 do
                local behind = to[line + at]
                to[line + at] = behind + (from[own_line + at] - behind) * part + 0.5
            end
        end
    end
end

-- The whole W × H picture of a cover that leaves space: fill, shadow, cover.
-- `blend` is the percentage of the cover that runs into the fill on each side.
-- `painted`, if there is one, is a finished W × H picture to use as the fill.
local FEATHER = 16 -- where the cover runs into a painted fill, on a screen 1264 wide
local function compose(own, source, W, H, fill, shadow, blend, softness, painted)
    local w, h = source:getWidth(), source:getHeight()
    local box = place(w, h, W, H)
    local k = min(W, H) / 1264
    local color = source:isRGB()
    local canvas = { type = color and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8,
        bytes = color and 4 or 1, channels = color and 3 or 1 }
    canvas.bb = own(Blitbuffer.new(W, H, canvas.type))
    local side = box.w < W
    local bars = side and {
        { x = 0, y = 0, w = box.x, h = H },
        { x = box.x + box.w, y = 0, w = W - box.x - box.w, h = H, last = true },
    } or {
        { x = 0, y = 0, w = W, h = box.y },
        { x = 0, y = box.y + box.h, w = W, h = H - box.y - box.h, last = true },
    }
    local recipe = recipes[fill]
    local under = recipe.from and not shadow and floor((side and box.w or box.h) * blend / 100 + 0.5) or 0
    if painted then under = max(1, floor(FEATHER * k + 0.5)) end
    for _i, bar in ipairs(bars) do
        local at, size = side and "x" or "y", side and "w" or "h"
        if bar[size] > 0 then
            if bar.last then bar[at] = bar[at] - under end
            bar[size], bar.under = bar[size] + under, under
        end
    end
    local planes, edges, q, behind
    if painted then
        canvas.bb:blitFrom(painted, 0, 0, 0, 0, W, H)
    elseif recipe.from then
        q = recipe.soften * softness / 100 * k / CELLS
        behind = box
        if recipe.from == "cover" then
            local scale = max(W / w, H / h) * ENLARGE
            behind = { x = (W - w * scale) / 2, y = (H - h * scale) / 2, w = w * scale, h = h * scale }
        end
        -- The cap only bounds memory for an extremely long, thin cover.
        planes = smallCover(own, canvas, source, max(1, min(512, floor(behind.w / q + 0.5))),
            max(1, min(512, floor(behind.h / q + 0.5))), side, recipe.from == "edge")
        if recipe.from == "cover" then
            edges = smallCover(own, canvas, source, max(1, min(512, floor(box.w / q + 0.5))),
                max(1, min(512, floor(box.h / q + 0.5))), side, true)
        end
    end
    for _i, bar in ipairs(bars) do
        if bar.w > 0 and bar.h > 0 and not painted then
            local grid
            if planes then
                grid = softGrid(canvas, planes, bar, behind, side, q, recipe.from)
                if edges then
                    grid = anchor(canvas, grid, softGrid(canvas, edges, bar, box, side, q, "edge"), side, bar.last,
                        bar.last and under or (side and bar.w or bar.h) - under)
                end
            elseif recipe.average then
                local cw = side and max(1, floor(w * EDGE_STRIP + 0.5)) or w
                local ch = side and h or max(1, floor(h * EDGE_STRIP + 0.5))
                grid = flatGrid(canvas, averageColor(own, canvas, source, bar.last and w - cw or 0,
                    bar.last and h - ch or 0, cw, ch))
            else
                grid = flatGrid(canvas, recipe.flat)
            end
            local blur = shadow and SHADOW.soften * k
            local across = steps(bar.x, bar.w, grid, recipe.fade and side, bar.last, side and under or 0, blur, box.x, box.w)
            local down = steps(bar.y, bar.h, grid, recipe.fade and not side, bar.last, side and 0 or under, blur,
                box.y + SHADOW.drop * k, box.h)
            paintBar(canvas, bar, grid, recipe, across, down, shadow and SHADOW.strength or 0)
        end
    end
    local cover = scaledPart(own, source, 0, 0, w, h, box.w, box.h)
    -- A side without a bar has nothing to run into and keeps its pixels.
    local first, last = bars[1].under or 0, bars[2].under or 0
    local dx, dy = side and first or 0, side and 0 or first
    canvas.bb:blitFrom(cover, box.x + dx, box.y + dy, dx, dy, box.w - (side and first + last or 0),
        box.h - (side and 0 or first + last))
    for _i, bar in ipairs(bars) do
        if (bar.under or 0) > 0 then mixEdge(own, canvas, cover, box, side, bar.last, under) end
    end
    return canvas.bb
end

-- The cropping choice for a book, or for the last one when none is given.
local function modeFor(ui, file)
    local mode = Crop.mode()
    if mode ~= "always" and Crop.forced(bookSettings(ui, file)) then mode = "always" end
    -- AI sides are for the space around the whole cover, so Match Home leaves it.
    if mode == "home" and Crop.fill() == "ai" then mode = "never" end
    return mode
end
Crop.modeFor = modeFor

-- What AI sides start from: how the whole cover sits on the screen (W, H and its
-- box), or nothing when it leaves no space.
function Crop.frame(source)
    local w, h = source:getWidth(), source:getHeight()
    local W, H = min(Screen:getWidth(), Screen:getHeight()), max(Screen:getWidth(), Screen:getHeight())
    if min(w, h) <= 0 then return end
    local turned = w >= h and G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit")
    if turned then W, H = H, W end
    if fit(w, h, W, H, "never", turned) == "bars" then return W, H, place(w, h, W, H) end
end

-- That cover between Stretched edges.
function Crop.guide(source, W, H)
    return scoped(function(own) return compose(own, source, W, H, "stretch", false, 0, 100) end)
end

-- The picture for a cover, or nothing when KOReader's own is the same. The
-- cropping choice is always made for the screen. A preview gives its own
-- portrait size and gets the same picture composed at that size. `ahead`: this is
-- not sleep. Sleep reads the painted picture only when no kept one is ready, as just after
-- opening a book, and an error there must not cost it the cover.
local Sides
local function picture(own, ui, source, view_w, view_h, file, ahead)
    local mode = modeFor(ui, file)
    local w, h = source:getWidth(), source:getHeight()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    if min(w, h, sw, sh) <= 0 then return end
    local W, H = min(sw, sh), max(sw, sh)
    local width, height = view_w or W, view_h or H
    local turned = w >= h and G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit")
    if turned then
        -- Leave the actual turn and its direction to KOReader's ImageWidget.
        W, H, width, height = H, W, height, width
    end
    local kind, part = fit(w, h, W, H, mode, turned)
    if kind == "crop" then
        return scaledPart(own, source, part.x, part.y, part.w, part.h, width, height)
    elseif kind == "bars" then
        local ai = Crop.fill() == "ai"
        local painted, whole
        if ai and ahead then
            painted, whole = Sides.picture(ui, file, width, height)
            -- Kept, the fill in its place would hide a picture that sleep may well read.
            if painted == false and not view_w then return nil, true end
        elseif ai then
            local ok, found, redrawn = pcall(Sides.picture, ui, file, width, height)
            if ok then painted, whole = found, redrawn
            else logger.warn("Sleep screen: could not read the AI picture", found) end
        end
        if painted and whole then
            -- The redrawn cover is the whole picture: no real cover on top.
            own(painted)
            local bb = own(Blitbuffer.new(width, height, painted:isRGB() and Blitbuffer.TYPE_BBRGB32 or Blitbuffer.TYPE_BB8))
            bb:blitFrom(painted, 0, 0, 0, 0, width, height)
            return bb
        end
        return compose(own, source, width, height, Crop.fill(), Crop.shadow() and not ai, Crop.blend(), Crop.blur(),
            painted and own(painted))
    elseif view_w then
        return scaledPart(own, source, 0, 0, w, h, width, height)
    end
end

-- ── Pictures kept for the next sleep ────────────────────────────────────
-- Raise this when a change above draws any picture differently: the kept ones are
-- then made again. tests/reading/sleep-covers.lua fails until that is decided.
Crop.VERSION = 2

-- Every choice that changes a picture, as text: for a book, whose cover is known by
-- `cover`, or the general ones.
function Crop.choices(ui, file, cover)
    local W, H = Screen:getWidth(), Screen:getHeight()
    local values = { Crop.VERSION, min(W, H), max(W, H), file and modeFor(ui, file) or Crop.mode(), Crop.limit(),
        Crop.choice(), Crop.shadow(), Crop.canBlend() and Crop.blend() or 0,
        Crop.canBlur() and Crop.blur() or 100, Crop.fill() == "ai" and Sides.stamp(file, cover) or "-" }
    for _i, name in ipairs{ "screensaver_stretch_images", "screensaver_stretch_limit_percentage",
            "screensaver_rotate_auto_for_best_fit", "legacy_image_scaling" } do
        values[#values + 1] = tostring(G_reader_settings:readSetting(name))
    end
    for i, value in ipairs(values) do values[i] = tostring(value) end
    return table.concat(values, " ")
end

-- The Sleep screen picture of a book from its cover, at the exact size of the
-- screen, as a new bitmap. Nothing when KOReader turns a cover itself that fills
-- the screen as it is, or leaves a line of the screen free beside it. Also returns
-- true when the book has an AI picture that can't be read now: nothing is kept then.
function Crop.compose(ui, file, source)
    local unread
    local bb = scoped(function(own)
        local made
        made, unread = picture(own, ui, source, nil, nil, file, true)
        if unread then return end
        if made or G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit") then return made end
        local W, H = min(Screen:getWidth(), Screen:getHeight()), max(Screen:getWidth(), Screen:getHeight())
        local w, h = source:getWidth(), source:getHeight()
        if min(w, h) <= 0 then return end
        if G_reader_settings:isFalse("screensaver_stretch_images") then
            -- KOReader's best fit, rounded as its ImageWidget rounds it.
            local scale = min(W / w, H / h)
            if floor(w * scale) ~= W or floor(h * scale) ~= H then return end
        end
        return scaledPart(own, source, 0, 0, w, h, W, H)
    end)
    return bb, unread
end

local Saved
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local loaded, load_error = pcall(function() Saved = dofile(directory .. "FernSleepCovers.lua")(Crop) end)
if not loaded then logger.warn("Sleep screen: covers are not prepared ahead:", load_error) end

-- AI sides share the rules and the cover's identity with the prepared covers.
if Saved and require("libs/libkoreader-lfs").attributes(directory .. "FernAiSides.lua", "mode") == "file" then
    loaded, load_error = pcall(function() Sides = dofile(directory .. "FernAiSides.lua")(Crop, Saved) end)
    if loaded then
        recipes.ai, recipes.aiwhole = recipes.blur, recipes.blur
        Crop.FILLS[#Crop.FILLS + 1] = { "ai", _("AI sides") }
        Crop.FILLS[#Crop.FILLS + 1] = { "aiwhole", _("AI whole cover") }
        Crop.ai = Sides
    else
        logger.warn("Sleep screen: AI sides are not available:", load_error)
    end
end

local setup = SleepScreen.setup

-- KOReader's own setup, with the kept picture of the book it asks for in place of
-- the cover. KOReader still decides whether a book cover shows, and which.
local function setupSaved(self, ...)
    local ui = require("apps/reader/readerui").instance or require("apps/filemanager/filemanager").instance
    local info = ui and ui.bookinfo
    if not info then return setup(self, ...) end
    local kept
    local own = rawget(info, "getCoverImage")
    function info:getCoverImage(document, file, ...)
        info.getCoverImage = own
        local ok, found = pcall(Saved.find, ui, file)
        kept = ok and found or nil
        if kept then return kept end
        return self:getCoverImage(document, file, ...)
    end
    setup(self, ...)
    info.getCoverImage = own
    return kept
end

-- The cover the Sleep screen would show now, chosen by KOReader itself with
-- its own exclusions. The caller frees it. Without one: "off" when the Sleep
-- screen is not set to a book cover, else "none".
function Crop.source()
    if G_reader_settings:readSetting("screensaver_type") ~= "cover" then return nil, "off" end
    local probe = setmetatable({}, { __index = SleepScreen })
    -- When the cover is excluded or missing, stock setup picks a fallback
    -- picture. Only sleep should advance that sequence.
    local key = "screensaver_cycle_index"
    local index = G_reader_settings:readSetting(key)
    local ok, err = pcall(setup, probe)
    if G_reader_settings:readSetting(key) ~= index then G_reader_settings:saveSetting(key, index) end
    if not ok then error(err, 0) end
    if probe.screensaver_type == "cover" and probe.image then return probe.image end
    return nil, "none"
end

-- The Sleep screen picture for that cover at a portrait size, as a new bitmap:
-- the code that makes the real one, plus the turn KOReader gives it.
function Crop.picture(source, width, height)
    local ui = require("apps/reader/readerui").instance or require("apps/filemanager/filemanager").instance
    return scoped(function(own)
        local made = picture(own, ui, source, width, height, nil, true)
        if not G_reader_settings:isTrue("screensaver_rotate_auto_for_best_fit") then return made end
        local angle = Screen:getRotationMode() == 3 and 180 or 0
        if source:getWidth() >= source:getHeight() then
            angle = angle + (G_reader_settings:isTrue("imageviewer_rotation_landscape_invert") and -90 or 90)
        end
        return angle == 0 and made or own(made:rotatedCopy(angle))
    end)
end

function SleepScreen:setup(event, ...)
    -- On the way to sleep: first end a picture being made, then look for the one
    -- that is ready. Neither writes, lists or draws anything.
    if Saved then pcall(Saved.sleep) end
    if Sides then pcall(Sides.sleep) end
    local kept
    if Saved and not event and G_reader_settings:readSetting("screensaver_type") == "cover" then
        kept = setupSaved(self, event, ...)
    else
        setup(self, event, ...)
    end
    if kept and self.image == kept then return end
    -- A custom wallpaper also becomes "cover" during setup. Check both
    -- the user's choice and the result, excluding fallback images and shutdown.
    if event or not self.ui or not self.image or self.screensaver_type ~= "cover"
            or G_reader_settings:readSetting("screensaver_type") ~= "cover" then return end
    local ok, made = pcall(scoped, function(own) return picture(own, self.ui, self.image) end)
    if not ok then
        logger.warn("Sleep screen: could not prepare the book cover", made)
    elseif made then
        self.image:free()
        self.image = made
    end
end

package.loaded.fern_sleep_crop = Crop
