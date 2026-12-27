local Blitbuffer = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local Screen = require("device").screen

local Tile = {}
local icons = {}

-- ── Kept covers (R69) ──────────────────────────────────────────────────
-- Reading a cover and fitting it to its book is most of a Home page turn's own
-- work. The finished covers of the pages already shown are kept, in place of
-- the ones they are made from, so turning back to one of them scales nothing.
-- A kept bitmap is the exact one a turn makes: its key holds what shapes it
-- (2-clean-library-grid.lua, coverLook) and its stamp changes with its source.
-- Only covers that decoded are kept, so a failed decode shows the stock
-- fallback that once and is tried again next time. Nothing is prepared ahead
-- of time. At most three pages' worth is kept: room is made before each cover
-- is read, oldest page first, and when free memory is low only the page on
-- screen is kept.
local kept = {} -- key -> { bb, stamp, used, finish }
local retired = {} -- bitmaps a tile on screen may still show: freed at the next page
local page = 0 -- counts Home page builds; a tile built in this one is on screen
local limit = 36 -- kept covers: three pages, set at each page build
local LOW_MEMORY_MB = 96

local function fileStamp(file)
    local attr = require("libs/libkoreader-lfs").attributes(file)
    if attr and attr.mode == "file" then return attr.size .. ":" .. tostring(attr.modification) end
end

local function forget(key)
    local entry = kept[key]
    if not entry then return end
    kept[key] = nil
    if entry.used == page then retired[#retired + 1] = entry.bb else entry.bb:free() end
end

-- Let go of earlier pages' covers, oldest first, until at most max are kept.
-- False when the page on screen alone holds more.
local function trim(max)
    while true do
        local count, oldest_key, oldest = 0, nil, nil
        for key, entry in pairs(kept) do
            count = count + 1
            if entry.used ~= page and (not oldest or entry.used < oldest) then oldest_key, oldest = key, entry.used end
        end
        if count <= max then return true end
        if not oldest_key then return false end
        forget(oldest_key)
    end
end

-- Free memory, in MB, as KOReader reports it (nil when unknown).
local function freeMB()
    local ok, util = pcall(require, "util")
    local free = ok and util.calcFreeMem and util.calcFreeMem()
    return free and free / 1048576
end

-- Before a cover is read: room for its bitmap, or false when it is not to be kept.
function Tile.reserve()
    if (freeMB() or math.huge) < LOW_MEMORY_MB then
        trim(0)
        return false
    end
    return trim(limit - 1)
end

-- The cover kept for this key, unless its source has changed since.
function Tile.find(key, stamp)
    local entry = kept[key]
    if entry and entry.stamp == stamp then
        entry.used = page
        return entry
    end
    forget(key)
end

-- Keep a finished cover. source is { key, stamp }; finish is what the grid
-- needs to show the bitmap again. The caller must no longer free the bitmap.
function Tile.keep(source, bb, finish)
    forget(source.key)
    kept[source.key] = { bb = bb, stamp = source.stamp, used = page, finish = finish }
end

-- Decode one cover exactly as a tile always has. The second result is true
-- when the artwork decoded, false when the widget fell back to its stock
-- checkerboard (or when that can't be told).
local function decode(ImageWidget, file, w, h)
    local artwork = ImageWidget:new{ file = file, width = w, height = h, scale_factor = 0, file_do_cache = false }
    local found, RenderImage = pcall(require, "ui/renderimage")
    local checkerboard = found and type(RenderImage) == "table" and RenderImage.renderCheckerboard
    local fell_back = not checkerboard
    if checkerboard then
        RenderImage.renderCheckerboard = function(...)
            fell_back = true
            return checkerboard(...)
        end
    end
    local ok = pcall(artwork._render, artwork)
    if checkerboard then RenderImage.renderCheckerboard = checkerboard end
    if not ok then
        artwork:free()
        return
    end
    return artwork, not fell_back
end

local function coverTarget(width, height)
    return math.max(1, math.min(width, math.floor(height * 2 / 3))), height
end

-- The tile's artwork: the kept cover when its file is unchanged, else a decode.
-- _fern_finished marks the first, _fern_source a decode the grid may keep.
local function coverArtwork(file, w, h, look)
    local ImageWidget = require("ui/widget/imagewidget")
    local key, stamp = file .. "|" .. (look or ""), fileStamp(file)
    local entry = look and Tile.find(key, stamp)
    if entry then
        local artwork = ImageWidget:new{ file = file, image = entry.bb, image_disposable = false }
        artwork:_render()
        artwork._fern_finished = entry.finish
        return artwork
    end
    -- Not a readable file: the widget reports it as it always has, and nothing is kept.
    local keep = look and stamp ~= nil and Tile.reserve()
    local artwork, decoded = decode(ImageWidget, file, w, h)
    if artwork and decoded and keep then artwork._fern_source = { key = key, stamp = stamp } end
    return artwork
end

-- A Home page build begins: the previous page's tiles are gone.
function Tile.beginPage(perpage)
    page = page + 1
    for i = #retired, 1, -1 do
        retired[i]:free()
        retired[i] = nil
    end
    if type(perpage) == "number" and perpage > 0 then limit = 3 * perpage end
    trim(limit)
end

-- Home closes (or is rebuilt): give the memory back. Bitmaps a tile on screen
-- may still show are left to the garbage collector with their tiles.
function Tile.release()
    for key, entry in pairs(kept) do
        kept[key] = nil
        if entry.used ~= page then entry.bb:free() end
    end
    retired = {}
end

-- For the host tests: the kept bitmaps.
function Tile._kept() return kept, retired end

-- look: what shapes the finished cover, or nil to keep nothing.
function Tile.update(item, controller, FakeCover, look)
    local book = item.entry.storyteller_cover_book or item.entry.storyteller_book
    if not book then return false end
    local target_w = coverTarget(item.width, item.height)
    local size = Geom:new{w = item.width, h = item.height}
    local cover_file = controller:watchCover(book)
    local artwork = cover_file and coverArtwork(cover_file, target_w, item.height, look)
    if artwork then
        -- Use the artwork's actual dimensions rather than the fit box.
        artwork.width, artwork.height = artwork:getCurrentWidth(), artwork:getCurrentHeight()
        artwork._offset_x, artwork._offset_y = 0, 0
    end
    if not artwork and (item.entry.storyteller_cover_book or item.entry.storyteller_local) then return false end
    artwork = artwork or FakeCover:new{
        width = target_w, height = item.height, bordersize = 0,
        filename = book.title, filename_add = book.author ~= "" and ("\n" .. book.author) or "",
        initial_sizedec = 4,
    }
    local CenterContainer = require("ui/widget/container/centercontainer")
    local FrameContainer = require("ui/widget/container/framecontainer")
    local cover = artwork:getSize()
    local frame = FrameContainer:new{
        width = cover.w, height = cover.h, padding = 0, margin = 0, bordersize = 0,
        dim = item.entry.dim, artwork,
    }
    local container = CenterContainer:new{dimen = size, frame}
    local underline = item._underline_container
    if underline[1] then underline[1]:free() end
    underline[1] = container
    item._storyteller_frame = frame
    item.bookinfo_found = true
    item.is_directory = false
    item.menu._has_cover_images = artwork.file ~= nil or item.menu._has_cover_images
    return true
end

-- ── Cover ribbons ──────────────────────────────────────────────────────
-- The download badge and Reading progress share the paper, shadow and ink.
local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt
local SAGE = { 0x3c, 0x62, 0x52 }
Tile.RIBBON_MASK_LIMIT = 256

local palette = {
    paper = { 0xff, 0xf8, 0xde },
    ink = { 0x1b, 0x1a, 0x22 },
    edge = { 0x40, 0x32, 0x23 },
    fold = { 0xa3, 0x94, 0x70 },
    light = { 0xff, 0xfe, 0xf9 },
    shadow = { 0x10, 0x0d, 0x08 },
}

local function hls(c)
    local r, g, b = c[1] / 255, c[2] / 255, c[3] / 255
    local hi, lo = max(r, g, b), min(r, g, b)
    local l = (hi + lo) / 2
    if hi == lo then return 0, l, 0 end
    local d = hi - lo
    local s = l <= 0.5 and d / (hi + lo) or d / (2 - hi - lo)
    local h
    if hi == r then h = (g - b) / d elseif hi == g then h = 2 + (b - r) / d else h = 4 + (r - g) / d end
    return (h / 6) % 1, l, s
end

local function rgb(h, l, s)
    if s == 0 then return { floor(l * 255 + 0.5), floor(l * 255 + 0.5), floor(l * 255 + 0.5) } end
    local m2 = l <= 0.5 and l * (1 + s) or l + s - l * s
    local m1 = 2 * l - m2
    local function v(hue)
        hue = hue % 1
        local x
        if hue < 1 / 6 then x = m1 + (m2 - m1) * hue * 6
        elseif hue < 0.5 then x = m2
        elseif hue < 2 / 3 then x = m1 + (m2 - m1) * (2 / 3 - hue) * 6
        else x = m1 end
        return floor(x * 255 + 0.5)
    end
    return { v(h + 1 / 3), v(h), v(h - 1 / 3) }
end

-- Deepen the Fern accent for the ribbon ink and book loading bar.
-- The position sheet also uses this color for its progress.
function Tile.badgeFill(accent)
    local h, l, s = hls(accent or SAGE)
    if s == 0 then return rgb(0, min(l, 0.24), 0) end
    return rgb(h, min(l, 0.24), max(s, 0.62))
end

-- The Fern accent in use (the night palette at night), else Sage.
local function accent()
    local Theme = package.loaded.kobo_theme
    if Theme and Theme.resolved then
        local ok, resolved = pcall(Theme.resolved)
        if ok and type(resolved) == "table" and type(resolved.accent) == "table" then return resolved.accent end
    end
    return SAGE
end

function Tile.ribbonFill()
    return Tile.badgeFill(accent())
end

local function ribbonInk(fill)
    local ink = {}
    for i = 1, 3 do ink[i] = floor(fill[i] * 0.45 + palette.ink[i] * 0.55 + 0.5) end
    return ink
end

-- The ribbon is 62 × 75 with a 14 px right inset at the reference size.
-- Keep the size independent of the label and the cover. Only shrink when
-- the 90 × 90 drawing area (including the shadow) would overflow.
local function layout(bounds, radius)
    local size = min(floor(Screen:scaleBySize(1000) * 90 / 2107 + 0.5), bounds.w, bounds.h)
    if size < 36 then return end
    -- Move the ribbon away from a rounded corner. Leave it centered if
    -- the cover is too narrow for the usual top-right placement.
    local r = min(radius or 0, floor(min(bounds.w, bounds.h) / 2))
    local shift = min(floor((bounds.w - size) / 2), max(0, r - floor(size / 10)))
    return { x = bounds.x + bounds.w - size - shift, y = bounds.y, w = size, h = size }, r
end

local function clamp(a) return max(0, min(1, a)) end

local function segment(px_, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local t = max(0, min(1, ((px_ - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    local x, y = ax + dx * t - px_, ay + dy * t - py
    return sqrt(x * x + y * y)
end

-- Both user patches load this module. Keep one bounded set of masks for their ribbons.
local cache = package.loaded.fern_cover_ribbon_masks or { masks = {}, count = 0, clock = 0 }
package.loaded.fern_cover_ribbon_masks = cache
local function cachedMask(key, w, h, draw, clip)
    cache.clock = cache.clock + 1
    local kept = cache.masks[key]
    if kept then
        kept.used = cache.clock
        return kept.bb
    end
    if cache.count >= Tile.RIBBON_MASK_LIMIT then
        local oldest_key, oldest
        for k, v in pairs(cache.masks) do
            if not oldest or v.used < oldest.used then oldest_key, oldest = k, v end
        end
        oldest.bb:free()
        cache.masks[oldest_key], cache.count = nil, cache.count - 1
    end
    local m = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    m:fill(Blitbuffer.Color8(0))
    draw(m)
    if clip then clip(m) end
    cache.masks[key], cache.count = { bb = m, used = cache.clock }, cache.count + 1
    return m
end
local function mask(key, w, h, coverage, clip)
    return cachedMask(key, w, h, function(m)
        for j = 0, h - 1 do
            for i = 0, w - 1 do
                local a = coverage(i, j)
                if a > 0 then m:setPixel(i, j, Blitbuffer.Color8(floor(a * 255 + 0.5))) end
            end
        end
    end, clip)
end
Tile._ribbonMask = mask
function Tile.clearRibbonMasks()
    for _, kept in pairs(cache.masks) do kept.bb:free() end
    cache.masks, cache.count = {}, 0
end

-- ── Painting ────────────────────────────────────────────────────────────
local function luma(c)
    return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)
end

-- Covers retain their colors in Night mode. Paint each layer as its complement
-- so the ribbon retains its colors, too.
local function painter(bb, box)
    local color = Screen.isColorEnabled and Screen:isColorEnabled()
    return function(m, c)
        if Screen.night_mode then c = { 255 - c[1], 255 - c[2], 255 - c[3] } end
        if color then
            bb:colorblitFromRGB32(m, box.x, box.y, 0, 0, box.w, box.h, Blitbuffer.ColorRGB32(c[1], c[2], c[3], 255))
        else
            bb:colorblitFrom(m, box.x, box.y, 0, 0, box.w, box.h, Blitbuffer.Color8(luma(c)))
        end
    end
end

-- Render the text into a mask so it uses the same ink as the seal.
-- Check actual advances for narrow covers and custom display scaling.
local function labelMask(text, size, u, key, clip, offset)
    return cachedMask(text .. key, size, size, function(m)
        local Font = require("ui/font")
        local RenderText = require("ui/rendertext")
        local scale = Screen:scaleBySize(100) / 100
        local first, second = text:match("^([^\n]+)\n([^\n]+)$")
        first = first or text
        local base_size = second and 16 or 24
        for n = max(1, floor(base_size * u / scale + 0.5)), 1, -1 do
            local face, bold = Font:getFace("cfont", n), true
            if not face then return end
            if Font.getAdjustedFace then face, bold = Font:getAdjustedFace(face, true) end
            local width = RenderText:sizeUtf8Text(0, Screen:getWidth(), face, first, true, bold).x
            local second_width = second and RenderText:sizeUtf8Text(0, Screen:getWidth(), face, second, true, bold).x or 0
            if max(width, second_width) <= 55 * u then
                local function draw(line, span, baseline)
                    RenderText:renderUtf8Text(m, floor((size - span) / 2 + 0.5), floor(baseline * u + 0.5) + (offset or 0),
                        face, line, true, bold, Blitbuffer.Color8(255))
                end
                draw(first, width, second and 30 or 41)
                if second then draw(second, second_width, 47) end
                return
            end
        end
    end, clip)
end

-- Signed distance to the nearest edge, positive inside the swallowtail.
local function ribbon(x, y)
    local a = math.abs(x)
    return min(31 - a, y, (62 + a * 13 / 31 - y) * 0.922)
end

-- The download symbols share the same down arrow.
local function downloadArrow(x, y)
    return min(segment(x, y, 0, 20, 0, 38),
        segment(x, y, -7, 31, 0, 38), segment(x, y, 0, 38, 7, 31))
end

-- Reflect each sector onto one edge of the twelve-point seal.
local sector = math.pi / 12
local slope = (22 - 19 * math.cos(sector)) / (19 * math.sin(sector))
local normal = sqrt(1 + slope * slope)
local function seal(x, y)
    y = y - 32
    local angle = math.abs((math.atan2(y, x) + sector) % (2 * sector) - sector)
    return (22 - sqrt(x * x + y * y) * (math.cos(angle) + slope * math.sin(angle))) / normal
end

function Tile.paintRibbon(bb, bounds, mark, fill, options)
    if not (bounds and bounds.x and bounds.y and bounds.w and bounds.h) then return end
    local box, radius = layout(bounds, options and options.radius)
    if not box then return end
    local lift = radius == 0 and options and options.hardcover_rise
        and min(box.y, options.hardcover_rise, floor(Screen:scaleBySize(1000) * 3 / 2107 + 0.5)) or 0
    box.y = box.y - lift
    local size, u = box.w, box.w / 90
    local paint, p, ink = painter(bb, box), palette, ribbonInk(fill)
    -- For narrow or short covers, trim the masks to the same circular
    -- cutouts as the cover grid. Ordinary square covers reuse the masks.
    local right = bounds.x + bounds.w - box.x - size
    local left = box.x - bounds.x
    local clip, key = nil, ":" .. size
    if radius > right and floor(radius - sqrt(radius - 0.25) + 0.5) > right then
        local square_bottom_right = options and options.square_bottom_right
        key = table.concat({ key, radius, min(left, radius), right, min(bounds.h, size + radius),
            square_bottom_right and "square" or "round" }, ":")
        clip = function(m)
            local clear = Blitbuffer.Color8(0)
            for j = 0, size - 1 do
                local d = max(0, radius - min(j, bounds.h - j - 1) - 0.5)
                local cut = floor(radius - sqrt(radius * radius - d * d) + 0.5)
                for i = 0, cut - left - 1 do m:setPixel(i, j, clear) end
                if not square_bottom_right or j < radius then
                    for i = size - cut + right, size - 1 do m:setPixel(i, j, clear) end
                end
            end
        end
    end
    local function layer(name, color, coverage)
        paint(mask(name .. key, size, size, function(i, j)
            return coverage((i + 0.5) / u - 45, (j + 0.5) / u)
        end, clip), color)
    end
    layer("shadow", p.shadow, function(x, y)
        local t = clamp(0.5 + ribbon(x - 3, y - 5) / 14)
        return 0.65 * t * t * (3 - 2 * t)
    end)
    layer("paper", p.paper, function(x, y) return clamp(0.5 + ribbon(x, y) * u) end)
    layer("edge", p.edge, function(x, y)
        return 0.53 * clamp(0.5 + (0.75 - math.abs(ribbon(x, y))) * u)
    end)
    layer("fold", p.fold, function(x, y)
        local shade = max(0.4 * (1 - y / 5.67), 0.13 * clamp((y - 12.6) / 50.4))
        return shade * clamp(0.5 + ribbon(x, y) * u)
    end)
    local light_end, light_alpha = 12.6, 0.66
    if lift > 0 then light_end, light_alpha = 14.5, 0.78 end
    layer(lift > 0 and "light-raised" or "light", p.light, function(x, y)
        local highlight = y < 5.67 and y / 5.67 or (light_end - y) / (light_end - 5.67)
        return light_alpha * clamp(highlight) * clamp(0.5 + ribbon(x, y) * u)
    end)
    if mark == "finished" then
        layer("seal", ink, function(x, y) return clamp(0.5 + seal(x, y) * u) end)
        layer("check", p.paper, function(x, y)
            local d = min(segment(x, y, -10, 32, -3, 39), segment(x, y, -3, 39, 11, 24))
            return clamp(0.5 + (2.5 - d) * u)
        end)
        box.check = true
    elseif mark == "available" then
        layer("download-to-tray", ink, function(x, y)
            local d = min(downloadArrow(x, y),
                segment(x, y, -10, 40, -10, 44), segment(x, y, -10, 44, 10, 44),
                segment(x, y, 10, 44, 10, 40))
            return clamp(0.5 + (1.7 - d) * u)
        end)
    elseif mark == "queued" then
        layer("download-arrow", ink, function(x, y)
            return clamp(0.5 + (1.7 - downloadArrow(x, y)) * u)
        end)
        layer("queue-dots", ink, function(x, y)
            local dx, dy = min(math.abs(x), math.abs(x - 8), math.abs(x + 8)), y - 47
            return clamp(0.5 + (1.9 - sqrt(dx * dx + dy * dy)) * u)
        end)
    else
        box.text = mark
        local offset
        if options and options.download then
            layer("transfer-arrow", ink, function(x, y)
                return clamp(0.5 + (1.7 - downloadArrow(x, y + 6)) * u)
            end)
            -- Reading progress can show the same number centered on another cover.
            key = "download" .. key
            offset = floor(14.5 * u + 0.5)
        end
        paint(labelMask(mark, size, u, key, clip, offset), ink)
    end
    return box
end

-- A size-only label means the total is unknown, so keep the queued symbol.
local function downloadMark(progress)
    if not progress then return "available" end
    local percent = type(progress) == "string" and tonumber(progress:match("^(%d+)%%$"))
    return percent and ("%d%%"):format(min(100, percent)) or "queued"
end

function Tile.paintBadge(item, controller, bb)
    local frame = item._storyteller_frame
    local bounds = frame and frame.dimen
    if not bounds or not bounds.x or not bounds.y or not item.entry.storyteller_book or item.entry.storyteller_local then
        return
    end
    local uuid = item.entry.storyteller_uuid
    local options = { download = true, hardcover_rise = item._fern_ribbon_rise }
    local box = Tile.paintRibbon(bb, bounds, downloadMark(controller:downloadBadge(uuid)), Tile.ribbonFill(), options)
    -- Progress and cancellation redraw this region, including the shadow.
    if box then controller:recordBadge(uuid, Geom:new{ x = box.x, y = box.y, w = box.w, h = box.h }) end
end

function Tile.paintSelection(item, bb)
    local container = item._underline_container[1]
    local frame = item._storyteller_frame or (container and container[1])
    local bounds = frame and frame.dimen or item.dimen
    if not bounds or not bounds.x or not bounds.y then return end
    local size = math.max(1, math.floor(math.min(Screen:scaleBySize(22), bounds.w / 3, bounds.h / 3)))
    local padding = math.max(2, Screen:scaleBySize(3))
    local x, y = bounds.x + bounds.w - size - padding, bounds.y + bounds.h - size - padding
    bb:paintRoundedRect(x, y, size, size, Blitbuffer.COLOR_WHITE, math.floor(size / 4))
    bb:paintBorder(x, y, size, size, 1, Blitbuffer.COLOR_BLACK, math.floor(size / 4))
    local key = "selection" .. size
    if not icons[key] then
        local IconWidget = require("ui/widget/iconwidget")
        icons[key] = IconWidget:new{icon = "lucide-fine/check", width = size, height = size, alpha = true}
    end
    icons[key]:paintTo(bb, x, y)
end

return Tile
