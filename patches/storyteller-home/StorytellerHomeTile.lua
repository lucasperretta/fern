local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local IconWidget = require("ui/widget/iconwidget")
local ImageWidget = require("ui/widget/imagewidget")
local Screen = require("device").screen

local Tile = {}
local icons = {}

-- ── Kept covers (R69) ──────────────────────────────────────────────────
-- Decoding a server cover and fitting it to its tile is most of a Home page
-- turn's own work. The fitted bitmaps of the pages already shown are kept, so
-- turning back to one of them decodes nothing. A kept bitmap is the exact one
-- a decode makes at turn time (same file, size and scaler); only covers that
-- decoded are kept, so a failed decode shows the stock fallback that once and
-- is tried again next time. Nothing is decoded ahead of time. At most three
-- pages' worth is kept: room is made before each decode, oldest page first,
-- and when free memory is low only the page on screen is kept.
local decoded = {} -- key -> { bb, stamp, used }
local retired = {} -- bitmaps a tile on screen may still show: freed at the next page
local page = 0 -- counts Home page builds; a tile built in this one is on screen
local limit = 36 -- kept covers: three pages, set at each page build
local LOW_MEMORY_MB = 96

local function coverKey(file, w, h)
    -- The legacy setting picks the scaler, so it is part of the bitmap.
    local settings = G_reader_settings
    local legacy = settings and settings.isTrue and settings:isTrue("legacy_image_scaling")
    return file .. "|" .. w .. "x" .. h .. (legacy and "|n" or "")
end

local function fileStamp(file)
    local attr = require("libs/libkoreader-lfs").attributes(file)
    if attr and attr.mode == "file" then return attr.size .. ":" .. tostring(attr.modification) end
end

local function forget(key)
    local entry = decoded[key]
    if not entry then return end
    decoded[key] = nil
    if entry.used == page then retired[#retired + 1] = entry.bb else entry.bb:free() end
end

-- Let go of earlier pages' covers, oldest first, until at most max are kept.
-- False when the page on screen alone holds more.
local function trim(max)
    while true do
        local count, oldest_key, oldest = 0, nil, nil
        for key, entry in pairs(decoded) do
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

-- Before a decode: room for its bitmap, or false when it is not to be kept.
local function reserve()
    if (freeMB() or math.huge) < LOW_MEMORY_MB then
        trim(0)
        return false
    end
    return trim(limit - 1)
end

-- Decode one cover exactly as a tile always has. The second result is true
-- when the artwork decoded, false when the widget fell back to its stock
-- checkerboard (or when that can't be told).
local function decode(file, w, h)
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

-- The tile's artwork: the kept bitmap when its file is unchanged, else a decode.
local function coverArtwork(file, w, h)
    local key, stamp = coverKey(file, w, h), fileStamp(file)
    local entry = decoded[key]
    if entry and entry.stamp == stamp then
        local artwork = ImageWidget:new{
            file = file, image = entry.bb, image_disposable = false,
            width = w, height = h, scale_factor = 1,
        }
        artwork:_render()
        entry.used = page
        return artwork
    end
    forget(key)
    -- Not a readable file: the widget reports it as it always has, and nothing is kept.
    local keep = stamp ~= nil and reserve()
    local artwork, decoded_ok = decode(file, w, h)
    if artwork and decoded_ok and keep then
        artwork._bb_disposable = false
        decoded[key] = { bb = artwork._bb, stamp = stamp, used = page }
    end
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
    for key, entry in pairs(decoded) do
        decoded[key] = nil
        if entry.used ~= page then entry.bb:free() end
    end
    retired = {}
end

-- For the host tests: the kept bitmaps.
function Tile._decoded() return decoded, retired end

function Tile.update(item, controller, FakeCover)
    local book = item.entry.storyteller_cover_book or item.entry.storyteller_book
    if not book then return false end
    local target_w = coverTarget(item.width, item.height)
    local size = Geom:new{w = item.width, h = item.height}
    local cover_file = controller:watchCover(book)
    local artwork = cover_file and coverArtwork(cover_file, target_w, item.height)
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

-- ── Download badge (R67) ───────────────────────────────────────────────
-- A remote book's cover carries a small accent dot in its top-right corner:
-- a white halo, a 1 px dark rim, a fill in the Fern accent pushed dark and a
-- white arrow. While a download waits for its first byte count, or its size
-- is unknown, a ring of white dots surrounds the arrow; with a percentage a
-- white arc fills a lighter track. A finished book becomes a local file and
-- the normal repaint draws it without a badge. The whole cover stays the tap
-- target: the badge box only bounds the progress repaint.
--
-- Every layer is an antialiased 8-bit mask, cached per size, and painted in
-- one color with the blitter. Lengths are in units of the fill radius as
-- designed at 19 px (the 5 x 4 Home on a 1264 x 1680 screen).
local floor, sqrt, max, min = math.floor, math.sqrt, math.max, math.min
local WHITE, BLACK = { 255, 255, 255 }, { 0, 0, 0 }
local SAGE = { 0x3c, 0x62, 0x52 }
local DOTS = 12
local masks, arcs = {}, {}

local function luma(c)
    return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)
end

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

-- The badge fill for an accent triple: saturation raised to at least 0.62 and
-- lightness lowered to at most 0.24 (HLS), so it still reads as the accent on
-- Kaleido, white on it stays above 6:1 and without color it is a dark gray.
function Tile.badgeFill(accent)
    local h, l, s = hls(accent or SAGE)
    if s == 0 then return rgb(0, min(l, 0.24), 0) end
    return rgb(h, min(l, 0.24), max(s, 0.62))
end

-- The track the progress arc fills: the fill mixed 38 % toward white.
function Tile.badgeTrack(fill)
    local out = {}
    for i = 1, 3 do out[i] = floor(fill[i] + (255 - fill[i]) * 0.38 + 0.5) end
    return out
end

-- The badge square for a cover, or nil on a cover too small for one. Its
-- outer radius is scaleBySize(9) + 3 (22 px on 1264 x 1680), capped at 10.5 %
-- of the cover's shorter side: about a fifth of a 5 x 4 Home cover's width.
function Tile.badgeLayout(bounds)
    local limit = min(bounds.w, bounds.h)
    if limit < 20 then return end
    local outer = min(Screen:scaleBySize(9) + 3, floor(limit * 0.105))
    if outer < 6 then return end
    local halo = outer >= 16 and 2 or 1
    local inset = max(2, min(Screen:scaleBySize(3), floor(outer / 3)))
    local size = 2 * outer
    return {
        x = bounds.x + bounds.w - inset - size, y = bounds.y + inset, size = size,
        outer = outer, halo = halo, rim = outer - halo, fill = outer - halo - 1,
    }
end

-- Distance from (px, py) to the segment (ax, ay)-(bx, by).
local function segment(px, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local t = ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)
    t = max(0, min(1, t))
    local x, y = ax + dx * t - px, ay + dy * t - py
    return sqrt(x * x + y * y)
end

-- The arc's angle at (dx, dy) from the centre, clockwise from 12 o'clock, 0..1.
local function turn(dx, dy)
    return (math.atan2(dx, -dy) / (2 * math.pi)) % 1
end

-- Coverage (0..1) of one badge layer at the centre of pixel (i, j) of the
-- badge square. Layers: halo, rim, fill (discs), arrow, dots, track, arc
-- (arc takes the fraction done, 0..1).
function Tile.badgeCoverage(layout, layer, i, j, done)
    local c = layout.size / 2
    local dx, dy = i + 0.5 - c, j + 0.5 - c
    local k = layout.fill / 19
    local d
    if layer == "halo" then
        d = sqrt(dx * dx + dy * dy) - layout.outer
    elseif layer == "rim" then
        d = sqrt(dx * dx + dy * dy) - layout.rim
    elseif layer == "fill" then
        d = sqrt(dx * dx + dy * dy) - layout.fill
    elseif layer == "arrow" then
        local half, arm, w = 7.5 * k, 5.5 * k, max(1.5, 3.2 * k) / 2
        d = min(segment(dx, dy, 0, -half, 0, half),
            segment(dx, dy, -arm, half - arm, 0, half), segment(dx, dy, arm, half - arm, 0, half)) - w
    elseif layer == "dots" then
        local ring, dot = layout.fill - 4 * k, max(1, 1.25 * k)
        d = math.huge
        for n = 0, DOTS - 1 do
            local a = n * 2 * math.pi / DOTS
            local x, y = dx - math.sin(a) * ring, dy + math.cos(a) * ring
            d = min(d, sqrt(x * x + y * y) - dot)
        end
    elseif layer == "track" or layer == "arc" then
        local centre, w = layout.fill - 3 * k, max(1.5, 4 * k) / 2
        local dist = sqrt(dx * dx + dy * dy)
        d = math.abs(dist - centre) - w
        if layer == "arc" then
            if done <= 0 then return 0 end
            if done < 1 and turn(dx, dy) > done then
                -- Outside the sweep: only the round caps at both ends.
                local a = done * 2 * math.pi
                local sx, sy = dx, dy + centre
                local ex, ey = dx - math.sin(a) * centre, dy + math.cos(a) * centre
                d = min(sqrt(sx * sx + sy * sy), sqrt(ex * ex + ey * ey)) - w
            end
        end
    end
    return max(0, min(1, 0.5 - d))
end

local function mask(layout, layer, done)
    local size = layout.size
    local m = Blitbuffer.new(size, size, Blitbuffer.TYPE_BB8)
    m:fill(Blitbuffer.Color8(0))
    for j = 0, size - 1 do
        for i = 0, size - 1 do
            local a = Tile.badgeCoverage(layout, layer, i, j, done)
            if a > 0 then m:setPixel(i, j, Blitbuffer.Color8(floor(a * 255 + 0.5))) end
        end
    end
    return m
end

local function layerMask(layout, layer)
    local key = layer .. ":" .. layout.outer .. ":" .. layout.halo
    if not masks[key] then masks[key] = mask(layout, layer) end
    return masks[key]
end

-- The arc changes with each percent: only the latest one per size is kept.
local function arcMask(layout, percent)
    local key = layout.outer .. ":" .. layout.halo
    local cached = arcs[key]
    if cached and cached.percent == percent then return cached.mask end
    if cached then cached.mask:free() end
    cached = { percent = percent, mask = mask(layout, "arc", percent / 100) }
    arcs[key] = cached
    return cached.mask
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

-- What the badge shows for the controller's download state: idle (no
-- download), queued (started, or a size-only label such as "12M") or the
-- percentage done.
function Tile.badgeState(progress)
    if not progress then return "idle" end
    local percent = type(progress) == "string" and tonumber(progress:match("^(%d+)%%$"))
    if percent then return "progress", max(0, min(100, percent)) end
    return "queued"
end

function Tile.paintBadge(item, controller, bb)
    local frame = item._storyteller_frame
    if not frame or not item.entry.storyteller_book or item.entry.storyteller_local then return end
    local bounds = frame.dimen
    if not bounds or not bounds.x or not bounds.y then return end
    local layout = Tile.badgeLayout(bounds)
    if not layout then return end
    local uuid = item.entry.storyteller_uuid
    local state, percent = Tile.badgeState(controller:downloadBadge(uuid))
    local fill = Tile.badgeFill(accent())
    local color = Screen.isColorEnabled and Screen:isColorEnabled()
    -- Night mode inverts what is painted, and the cover under the badge is
    -- painted pre-inverted to keep its colors. The badge is too: each layer
    -- in its complement, so it looks the same by day and at night.
    local night = Screen.night_mode
    local x, y, size = layout.x, layout.y, layout.size
    local function paint(m, c)
        if night then c = { 255 - c[1], 255 - c[2], 255 - c[3] } end
        if color then
            bb:colorblitFromRGB32(m, x, y, 0, 0, size, size, Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF))
        else
            bb:colorblitFrom(m, x, y, 0, 0, size, size, Blitbuffer.Color8(luma(c)))
        end
    end
    paint(layerMask(layout, "halo"), WHITE)
    paint(layerMask(layout, "rim"), BLACK)
    paint(layerMask(layout, "fill"), fill)
    if state == "progress" then
        paint(layerMask(layout, "track"), Tile.badgeTrack(fill))
        if percent > 0 then paint(arcMask(layout, percent), WHITE) end
    elseif state == "queued" then
        paint(layerMask(layout, "dots"), WHITE)
    end
    paint(layerMask(layout, "arrow"), WHITE)
    controller:recordBadge(uuid, Geom:new{x = x, y = y, w = size, h = size})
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
        icons[key] = IconWidget:new{icon = "lucide-fine/check", width = size, height = size, alpha = true}
    end
    icons[key]:paintTo(bb, x, y)
end

return Tile
