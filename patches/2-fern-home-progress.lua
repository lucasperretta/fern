--[[
Fern Home reading progress (R70): optional marks on Home's book covers that
show how far a book has been read. Two settings, both off by default, under
Settings › Library › Reading progress:
- Bar: Off, Under the cover (A) or Inside the cover (B). The bars carry no
  numbers.
  A: an 8 px bar touching the cover's bottom edge, the cover's full width,
     square ends; the read part in the fill color, the rest in the track color.
  B: a 10 px pill 16 px inside the cover's bottom and sides, fully rounded:
     outside in, a 1 px soft dark edge, an 8 px frosted track (white over the
     cover) and a 6 px fill set 1 px inside the track.
- Percentage: a 24 px pill in the cover's bottom-left corner (16 px in) with
  "47%" in white bold, or a white check mark once the book is finished. With
  bar B it sits 6 px above the bar, on the bar's left edge.

A's unread part is a light track (the fill mixed 90 % toward white) with a
1 px edge in the fill color on its outside (bottom, sides, the rounded
corners), so the bar reads on Home's wooden shelf, on paper and at night.
Its top row is a 1 px white seam that parts the bar from the cover, so the
fill never melts into a cover of its own color. Under a rounded cover (Home's
corner rounding, the folder's tiles) A fills the corners the rounding cleared
in the bar's colors, the seam following the corner, and rounds its own bottom
corners: cover and bar read as one card.

Only books that have been opened get marks. The progress is what Home already
knows: the book list's cached book info (the sidecar's percent and status).
A paint never reads a book's metadata: a book the cache doesn't know yet is
read after the paint, a few per UI tick, and its tile repaints once read.
Remote Storyteller books, folders and tiles while selecting books get no
marks inside the cover (bar A stays, since it sits outside the selection
check). With bar A on, Home keeps at least the bar's height under every row.

Sizes are for the 1264 x 1680 Kobo with Home's 5 x 4 or 4 x 3 covers. They
scale with the screen like the download badge, and shrink with a cover
narrower than 212 px (the 5 x 4 cover), as in the floating Home folder.
Colors live in M.palette. The fill follows the Fern accent the way the
download badge does (Tile.badgeFill, night palette included); the fixed
green is the fallback, and the saved value fern_home_progress_colors =
"green" (no menu row) keeps it. A's track is the fill mixed toward white.
Night mode paints each layer as its complement, as the badge does, so the
marks look the same by day and at night. Grayscale paints the luma.

Painting adds no refresh: the marks are drawn in the same paint as the cover.
Bar A reaches under its tile, so the tile's refresh region (the late-cover
refresh's item.refresh_dimen, the folder's Grid:screenTile) grows to cover
the bar's old and new place. Delete this file to remove the marks and their
settings.
]]
local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local _ = require("gettext")
local Screen = Device.screen

local floor, max, min, sqrt = math.floor, math.max, math.min, math.sqrt
local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local M = {}
M.BAR_SETTING = "fern_home_progress_bar"         -- "off" (default) | "under" | "inside"
M.BUBBLE_SETTING = "fern_home_progress_bubble"   -- true | false (default)
M.COLORS_SETTING = "fern_home_progress_colors"   -- "palette" (default) | "green" (the fixed greens)

-- ── Colors: the one place to change them ────────────────────────────────
M.palette = {
    fill = { 0x17, 0x63, 0x43 },        -- the download badge's Sage fill: the fallback and "green"
    seam = { 255, 255, 255 },           -- A: the 1 px line at the cover's edge
    under_track = 0.90,                 -- A: its track, the fill mixed 90 % toward white
                                        --    (its outer 1 px edge is the fill)
    edge = { 0, 0, 0 }, edge_alpha = 0.60,          -- B: the 1 px soft dark edge
    frost = { 255, 255, 255 }, frost_alpha = 0.78,  -- B: the frosted track over the cover
    halo = { 255, 255, 255 }, halo_alpha = 0.90,    -- percentage: the 1 px halo
    ink = { 255, 255, 255 },                         -- percentage: text and check mark
}

-- ── Sizes in px on the 1264 x 1680 Kobo ─────────────────────────────────
M.size = {
    under = 8,                                   -- A's height
    margin = 16, edge = 1, inset = 1, core = 6,  -- B: 16 px in; 1 + 1 + 6 + 1 + 1 = 10 px tall
    bubble = 24, halo = 1, text = 15, pad = 9, gap = 6, check = 12, stroke = 2.2,
}
M.DESIGN_COVER_W = 212 -- the 5 x 4 Home cover; narrower covers scale the marks down
M.READ_BATCH = 4        -- books read per UI tick after a paint
M.MASK_LIMIT = 256      -- antialiased masks kept, least recently used dropped first

-- ── Settings ────────────────────────────────────────────────────────────
local function setting(key)
    return G_reader_settings and G_reader_settings:readSetting(key)
end

function M.barStyle()
    local value = setting(M.BAR_SETTING)
    if value == "under" or value == "inside" then return value end
    return "off"
end

function M.bubbleOn() return setting(M.BUBBLE_SETTING) == true end

function M.active() return M.barStyle() ~= "off" or M.bubbleOn() end

-- ── Colors in use ───────────────────────────────────────────────────────
local tile_module
local function tile()
    if tile_module == nil then
        tile_module = false
        local load = loadfile(patch_dir .. "storyteller-home/StorytellerHomeTile.lua")
        local ok, module = pcall(function() return load and load() end)
        if ok and type(module) == "table" and module.badgeFill then tile_module = module end
    end
    return tile_module or nil
end
M._setTile = function(module) tile_module = module end -- tests

local function accent()
    local Theme = package.loaded.kobo_theme
    if Theme and Theme.resolved then
        local ok, resolved = pcall(Theme.resolved)
        if ok and type(resolved) == "table" and type(resolved.accent) == "table" then return resolved.accent end
    end
end

-- A color mixed `k` of the way toward white.
function M.mix(c, k)
    return { floor(c[1] + (255 - c[1]) * k + 0.5), floor(c[2] + (255 - c[2]) * k + 0.5),
        floor(c[3] + (255 - c[3]) * k + 0.5) }
end

-- The fill: the Fern accent pushed dark as the download badge's fill; the
-- fixed green with "green" or without the theme.
function M.colors()
    if setting(M.COLORS_SETTING) ~= "green" then
        local t, a = tile(), accent()
        if t and a then return t.badgeFill(a) end
    end
    return M.palette.fill
end

-- Bar A's track: near white, so the unread part reads on the shelf's wood
-- and on dark covers; the fill-colored edge outlines it on paper and on
-- light covers.
function M.underTrack(fill)
    return M.mix(fill, M.palette.under_track)
end

-- ── Progress ────────────────────────────────────────────────────────────
local function bookList()
    local ok, BookList = pcall(require, "ui/widget/booklist")
    if ok and type(BookList) == "table" then return BookList end
end

-- What Home knows about a book: nil for a book never opened, else the part
-- read (0..1) and whether it is finished (status "complete" or 100 %).
function M.progressFrom(info)
    if type(info) ~= "table" or not info.been_opened then return end
    local part = max(0, min(1, tonumber(info.percent_finished) or 0))
    local done = info.status == "complete" or part >= 1
    if done then part = 1 end
    return { part = part, done = done }
end

-- Reads the book's info (the sidecar when the cache lacks it): never in a paint.
function M.progressOf(path, getBookInfo)
    if type(path) ~= "string" or path == "" then return end
    if not getBookInfo then
        local BookList = bookList()
        getBookInfo = BookList and BookList.getBookInfo
    end
    if not getBookInfo then return end
    local ok, info = pcall(getBookInfo, path)
    if not ok then return end
    return M.progressFrom(info)
end

-- The book list's cached info for a path, or nil when it would take a read
-- (stock BookList.hasBookInfoCache: known unopened, or opened with a status).
function M.cachedInfo(path)
    local BookList = bookList()
    local cache = BookList and BookList.book_info_cache
    local info = type(cache) == "table" and cache[path]
    if type(info) ~= "table" then return end
    if BookList.hasBookInfoCache then
        if not BookList.hasBookInfoCache(path) then return end
    elseif not (info.been_opened == false or info.status ~= nil) then
        return
    end
    return info
end

-- Books to read after the paint: a few per UI tick, then the tiles whose
-- book turned out opened repaint, once, together.
local reads = { list = {}, by_path = {}, repaints = {}, scheduled = false }
local function uimanager()
    local ok, UIManager = pcall(require, "ui/uimanager")
    if ok and type(UIManager) == "table" then return UIManager end
end
local scheduleReads
local function readBatch()
    reads.scheduled = false
    local n = 0
    while n < M.READ_BATCH and reads.list[1] do
        local job = table.remove(reads.list, 1)
        reads.by_path[job.path] = nil
        if M.progressOf(job.path) then
            for _, repaint in pairs(job.repaints) do reads.repaints[#reads.repaints + 1] = repaint end
        end
        n = n + 1
    end
    if reads.list[1] then return scheduleReads() end
    local repaints = reads.repaints
    reads.repaints = {}
    for _, repaint in ipairs(repaints) do
        local ok, err = pcall(repaint)
        if not ok then M._warn(err) end
    end
end
scheduleReads = function()
    if reads.scheduled then return end
    local UIManager = uimanager()
    if not (UIManager and UIManager.nextTick) then return end
    reads.scheduled = true
    UIManager:nextTick(readBatch)
end
-- Queue a read; `key` (the tile) keeps one repaint per tile.
function M.queueRead(path, key, repaint)
    local job = reads.by_path[path]
    if not job then
        job = { path = path, repaints = {} }
        reads.by_path[path] = job
        reads.list[#reads.list + 1] = job
    end
    if key and repaint then job.repaints[key] = repaint end
    scheduleReads()
end

-- The label the percentage shows: "47%", never "100%" before the book is
-- done. The 1e-9 keeps 0.29 * 100 (28.999…) from showing as 28 %.
function M.label(progress)
    if progress.done then return nil end
    return ("%d%%"):format(min(99, floor(progress.part * 100 + 1e-9)))
end

-- ── Layout ──────────────────────────────────────────────────────────────
function M.unit(bounds)
    local screen = Screen:scaleBySize(1000) / 2107 -- 1 on 1264 x 1680
    return min(screen, bounds.w / M.DESIGN_COVER_W)
end

local function px(n, u, least) return max(least or 1, floor(n * u + 0.5)) end

-- A's height under a cover `w` px wide.
function M.underHeight(w)
    return px(M.size.under, M.unit({ w = w }), 3)
end

-- A: under the cover. `room` is the free height below the cover; with less
-- room than the bar it takes what there is, or sits on the cover's bottom
-- edge. `radius` is the cover's corner rounding (0: square); `r` the radius
-- the bar works with, capped as the rounding caps it.
function M.underLayout(bounds, part, room, radius)
    local h = M.underHeight(bounds.w)
    local y = bounds.y + bounds.h
    local r = 0
    if room and room < h then
        if room >= 3 then h = room else y = y - h end
    end
    if radius and radius > 0 and y == bounds.y + bounds.h then
        r = max(0, min(radius, floor(min(bounds.w, bounds.h) / 2)))
    end
    local fill = floor(bounds.w * part + 0.5)
    if part > 0 then fill = max(1, fill) end
    return { x = bounds.x, y = y, w = bounds.w, h = h, r = r, fill = min(bounds.w, fill) }
end

-- The pixels around a cover's rounded corner the rounding clears, per row
-- counted from the cover's bottom (2-clean-library-grid.lua roundCover and
-- the floating folder's roundCorners use this same rule).
local function inset(r, row)
    local dy = r - row - 0.5
    return floor(r - sqrt(r * r - dy * dy) + 0.5)
end

-- Bar A's pixels in its box: `r` rows of the cover's bottom (the corners the
-- rounding cleared) then the bar's `h` rows, its bottom corners rounded.
-- class[j][i]: 1 the seam (next to the cover), 2 the edge (next to what lies
-- outside the bar: below it, beside it, past its rounded corners), 3 the
-- body; nil is left alone (the cover, or outside the bar's rounded corners).
-- Distances are 4-neighbour steps from the cover, which goes on above the
-- box.
local SEAM, EDGE, BODY = 1, 2, 3
M.SEAM, M.EDGE, M.BODY = SEAM, EDGE, BODY
function M.underClasses(w, h, r)
    local rows, rb = r + h, min(r, h)
    local painted, dist, queue = {}, {}, {}
    for j = 0, rows - 1 do
        painted[j], dist[j] = {}, {}
        local k
        if j < r then k = inset(r, r - 1 - j)
        else
            local q = rows - 1 - j
            k = q < rb and inset(rb, q) or 0
        end
        for i = 0, w - 1 do
            local outside = i < k or i >= w - k
            if j < r then
                if outside then painted[j][i] = true
                else
                    dist[j][i] = 0
                    queue[#queue + 1] = j * w + i
                end
            elseif not outside then
                painted[j][i] = true
            end
        end
    end
    for i = 0, w - 1 do
        if dist[0][i] == nil then
            dist[0][i] = 1
            queue[#queue + 1] = i
        end
    end
    local head = 1
    while queue[head] do
        local n = queue[head]
        head = head + 1
        local j, i = floor(n / w), n % w
        local d = dist[j][i] + 1
        local function visit(jj, ii)
            if jj >= 0 and jj < rows and ii >= 0 and ii < w and dist[jj][ii] == nil then
                dist[jj][ii] = d
                queue[#queue + 1] = jj * w + ii
            end
        end
        visit(j - 1, i); visit(j + 1, i); visit(j, i - 1); visit(j, i + 1)
    end
    -- Outside the bar: past its sides or bottom, or a bar row's pixel the
    -- rounded corner leaves out (corner rows' unpainted pixels are cover).
    local function outside(j, i)
        if i < 0 or i >= w or j >= rows then return true end
        return j >= r and not painted[j][i]
    end
    local class = {}
    for j = 0, rows - 1 do
        class[j] = {}
        for i = 0, w - 1 do
            if painted[j][i] then
                if dist[j][i] == 1 then class[j][i] = SEAM
                elseif outside(j + 1, i) or outside(j, i - 1) or outside(j, i + 1) then class[j][i] = EDGE
                else class[j][i] = BODY end
            end
        end
    end
    return class
end

-- B: inside the cover, or nil on a cover too small for it.
function M.insideLayout(bounds, part)
    local s, u = M.size, M.unit(bounds)
    local margin = px(s.margin, u, 2)
    local edge, inset, core = s.edge, s.inset, px(s.core, u, 2)
    local h = 2 * (edge + inset) + core
    local w = bounds.w - 2 * margin
    if w < 4 * h or bounds.h < 2 * margin + 4 * h then return end
    local inner = w - 2 * (edge + inset)
    local fill = 0
    if part > 0 then fill = min(inner, max(core, floor(inner * part + 0.5))) end
    return { x = bounds.x + margin, y = bounds.y + bounds.h - margin - h, w = w, h = h,
        edge = edge, inset = inset, core = core, inner = inner, fill = fill }
end

-- The percentage pill for content `content_w` px wide (text or check), above
-- bar B when given. Nil when it would not fit the cover.
function M.bubbleLayout(bounds, content_w, bar)
    local s, u = M.size, M.unit(bounds)
    local h = px(s.bubble, u, 12)
    local pad = px(s.pad, u, 4)
    local margin = px(s.margin, u, 2)
    local w = content_w + 2 * pad
    local x = bar and bar.x or bounds.x + margin
    local bottom = bar and (bar.y - px(s.gap, u, 2)) or (bounds.y + bounds.h - margin)
    if x + w > bounds.x + bounds.w - margin or bottom - h < bounds.y + margin then return end
    return { x = x, y = bottom - h, w = w, h = h, pad = pad, halo = s.halo, u = u }
end

-- ── Antialiased masks ───────────────────────────────────────────────────
-- Coverage (0..1) at the centre of pixel (i, j) of a pill filling the box.
local function pill(i, j, bx, by, bw, bh)
    if bw <= 0 or bh <= 0 then return 0 end
    local r = bh / 2
    local x, y = i + 0.5, j + 0.5
    local cx = max(bx + r, min(bx + max(r, bw - r), x))
    local dx, dy = x - cx, y - (by + r)
    return max(0, min(1, 0.5 - (sqrt(dx * dx + dy * dy) - r)))
end
M.pillCoverage = pill

local function segment(px_, py, ax, ay, bx, by)
    local dx, dy = bx - ax, by - ay
    local t = max(0, min(1, ((px_ - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    local x, y = ax + dx * t - px_, ay + dy * t - py
    return sqrt(x * x + y * y)
end

-- Masks by key, least recently used dropped once M.MASK_LIMIT are kept.
local masks, mask_count, mask_clock = {}, 0, 0
local function mask(key, w, h, coverage)
    mask_clock = mask_clock + 1
    local kept = masks[key]
    if kept then
        kept.used = mask_clock
        return kept.bb
    end
    if mask_count >= M.MASK_LIMIT then
        local oldest_key, oldest
        for k, v in pairs(masks) do
            if not oldest or v.used < oldest.used then oldest_key, oldest = k, v end
        end
        oldest.bb:free()
        masks[oldest_key], mask_count = nil, mask_count - 1
    end
    local m = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8)
    m:fill(Blitbuffer.Color8(0))
    for j = 0, h - 1 do
        for i = 0, w - 1 do
            local a = coverage(i, j)
            if a > 0 then m:setPixel(i, j, Blitbuffer.Color8(floor(a * 255 + 0.5))) end
        end
    end
    masks[key], mask_count = { bb = m, used = mask_clock }, mask_count + 1
    return m
end
M._mask = mask
function M.clearMasks()
    for _, kept in pairs(masks) do kept.bb:free() end
    masks, mask_count = {}, 0
end

-- ── Painting ────────────────────────────────────────────────────────────
local function luma(c)
    return floor(0.299 * c[1] + 0.587 * c[2] + 0.114 * c[3] + 0.5)
end

-- Night mode inverts what is painted and covers are painted pre-inverted:
-- each layer is painted as its complement, as the download badge does.
local function painter(bb)
    local color = Screen.isColorEnabled and Screen:isColorEnabled()
    local night = Screen.night_mode
    local function tone(c)
        if night then return { 255 - c[1], 255 - c[2], 255 - c[3] } end
        return c
    end
    return {
        -- The mask's (ox, oy, w, h) part at (x, y), in one color.
        blit = function(m, x, y, w, h, c, ox, oy)
            if w <= 0 or h <= 0 then return end
            c = tone(c)
            if color then
                bb:colorblitFromRGB32(m, x, y, ox or 0, oy or 0, w, h, Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF))
            else
                bb:colorblitFrom(m, x, y, ox or 0, oy or 0, w, h, Blitbuffer.Color8(luma(c)))
            end
        end,
        rect = function(x, y, w, h, c)
            if w <= 0 or h <= 0 then return end
            c = tone(c)
            if color then
                bb:paintRectRGB32(x, y, w, h, Blitbuffer.ColorRGB32(c[1], c[2], c[3], 0xFF))
            else
                bb:paintRect(x, y, w, h, Blitbuffer.Color8(luma(c)))
            end
        end,
        ink = function() return Blitbuffer.Color8(luma(tone(M.palette.ink))) end,
    }
end

-- A: the seam, the edge in the fill color, then the body, the read columns
-- in the fill and the rest in the light track. Masks start `l.r` rows above
-- the bar, on the cover's rounded corners.
function M.paintUnder(paint, l, fill)
    local p = M.palette
    local top, rows = l.y - l.r, l.r + l.h
    local key = l.w .. "x" .. l.h .. ":" .. l.r
    local class
    local function shape(want)
        return function(i, j)
            class = class or M.underClasses(l.w, l.h, l.r)
            return class[j][i] == want and 1 or 0
        end
    end
    paint.blit(mask("seam:" .. key, l.w, rows, shape(SEAM)), l.x, top, l.w, rows, p.seam)
    paint.blit(mask("edge:" .. key, l.w, rows, shape(EDGE)), l.x, top, l.w, rows, fill)
    local body = mask("body:" .. key, l.w, rows, shape(BODY))
    paint.blit(body, l.x, top, l.fill, rows, fill, 0, 0)
    paint.blit(body, l.x + l.fill, top, l.w - l.fill, rows, M.underTrack(fill), l.fill, 0)
end

function M.paintInside(paint, l, fill)
    local p = M.palette
    local key = l.w .. "x" .. l.h .. ":" .. l.core
    local e, t = l.edge, l.edge + l.inset
    paint.blit(mask("edge:" .. key, l.w, l.h, function(i, j)
        return p.edge_alpha * max(0, pill(i, j, 0, 0, l.w, l.h) - pill(i, j, e, e, l.w - 2 * e, l.h - 2 * e))
    end), l.x, l.y, l.w, l.h, p.edge)
    paint.blit(mask("frost:" .. key, l.w, l.h, function(i, j)
        return p.frost_alpha * pill(i, j, e, e, l.w - 2 * e, l.h - 2 * e)
    end), l.x, l.y, l.w, l.h, p.frost)
    if l.fill > 0 then
        paint.blit(mask("fill:" .. key .. ":" .. l.fill, l.w, l.h, function(i, j)
            return pill(i, j, t, t, l.fill, l.core)
        end), l.x, l.y, l.w, l.h, fill)
    end
end

local faces = {}
local function face(size)
    if faces[size] == nil then
        local Font = require("ui/font")
        local scale = Screen:scaleBySize(100) / 100
        local f = Font:getFace("cfont", max(4, floor(size / scale + 0.5)))
        local bold = true
        if f and Font.getAdjustedFace then f, bold = Font:getAdjustedFace(f, true) end
        faces[size] = f and { face = f, bold = bold } or false
    end
    return faces[size] or nil
end

-- The percentage's text: its face, width and the height of a digit.
local function measure(text, size)
    local f = face(size)
    if not f then return end
    local RenderText = require("ui/rendertext")
    local w = RenderText:sizeUtf8Text(0, Screen:getWidth(), f.face, text, true, f.bold).x
    local glyph = RenderText:getGlyph(f.face, 48, f.bold) -- "0"
    return f, math.ceil(w), glyph and glyph.t or floor(size * 0.72)
end

function M.paintBubble(paint, bounds, progress, bar, bb, fill)
    local s, p = M.size, M.palette
    local u = M.unit(bounds)
    local text = M.label(progress)
    local f, text_w, digit_h
    if text then
        f, text_w, digit_h = measure(text, px(s.text, u, 8))
        if not f then return end
    end
    local l = M.bubbleLayout(bounds, text and text_w or px(s.check, u, 6), bar)
    if not l then return end
    local key = l.w .. "x" .. l.h
    paint.blit(mask("halo:" .. key, l.w, l.h, function(i, j)
        return p.halo_alpha * pill(i, j, 0, 0, l.w, l.h)
    end), l.x, l.y, l.w, l.h, p.halo)
    paint.blit(mask("bubble:" .. key, l.w, l.h, function(i, j)
        return pill(i, j, l.halo, l.halo, l.w - 2 * l.halo, l.h - 2 * l.halo)
    end), l.x, l.y, l.w, l.h, fill or (M.colors()))
    if text then
        local RenderText = require("ui/rendertext")
        local baseline = l.y + floor((l.h + digit_h) / 2 + 0.5)
        RenderText:renderUtf8Text(bb, l.x + l.pad, baseline, f.face, text, true, f.bold, paint.ink())
        l.text = text
    else
        -- The check mark: three points on a 12 px grid, centered on the pill.
        local k = l.u
        local ox, oy = l.pad, l.h / 2 - 6.5 * k
        local ax, ay, bx, by, cx, cy = ox + 0.5 * k, oy + 6.5 * k, ox + 4.5 * k, oy + 10.5 * k, ox + 11.5 * k, oy + 2.5 * k
        local half = max(1.5, s.stroke * k) / 2
        paint.blit(mask("check:" .. key, l.w, l.h, function(i, j)
            local x, y = i + 0.5, j + 0.5
            local d = min(segment(x, y, ax, ay, bx, by), segment(x, y, bx, by, cx, cy)) - half
            return max(0, min(1, 0.5 - d))
        end), l.x, l.y, l.w, l.h, p.ink)
        l.check = true
    end
    return l
end

-- Paint the marks the settings ask for on one cover. `bounds` is the cover's
-- painted rectangle, `progress` from M.progressOf. Options: `room` (free
-- height under the cover), `selecting` (no marks inside the cover), `radius`
-- (the cover's corner rounding).
-- Returns what was painted, for tests: { under =, inside =, bubble = }.
function M.paint(bb, bounds, progress, opts)
    opts = opts or {}
    if not (progress and bounds and bounds.x and bounds.y and bounds.w and bounds.h) then return end
    if bounds.w < 8 or bounds.h < 8 then return end
    local style, bubble = M.barStyle(), M.bubbleOn()
    if style == "off" and not bubble then return end
    local fill = M.colors()
    local paint = painter(bb)
    local drawn = {}
    if style == "under" then
        drawn.under = M.underLayout(bounds, progress.part, opts.room, opts.radius)
        M.paintUnder(paint, drawn.under, fill)
    elseif style == "inside" and not opts.selecting then
        drawn.inside = M.insideLayout(bounds, progress.part)
        if drawn.inside then M.paintInside(paint, drawn.inside, fill) end
    end
    if bubble and not opts.selecting then
        drawn.bubble = M.paintBubble(paint, bounds, progress, drawn.inside, bb, fill)
    end
    return drawn
end

-- ── Home tiles ──────────────────────────────────────────────────────────
local function homePath()
    local chrome = package.loaded.kobo_reader_chrome
    if chrome and chrome.homePath then return chrome.homePath() end
    local ok, util = pcall(require, "apps/filemanager/filemanagerutil")
    return ok and util.getHomeFolder() or nil
end

function M.isHomeGrid(menu)
    if not (menu and menu.name == "filemanager" and menu.display_mode_type == "mosaic"
            and menu._do_cover_images and menu.path) then
        return false
    end
    local home = homePath()
    return home ~= nil and menu.path:gsub("/+$", "") == home:gsub("/+$", "")
end

-- Home's corner rounding as 2-clean-library-grid.lua reads it
-- (library_grid_radius, its landscape value in landscape; 4 by default).
function M.homeRadius()
    local value = setting("library_grid_radius")
    if Screen:getWidth() > Screen:getHeight() then
        local landscape = setting("library_grid_radius_landscape")
        if landscape ~= nil then value = landscape end
    end
    return Screen:scaleBySize(tonumber(value) or 4)
end

-- The grid patch rounds a cover only when it is an image (not a text cover).
local function roundedCover(frame)
    if not (frame and frame[1]) then return false end
    local ok, ImageWidget = pcall(require, "ui/widget/imagewidget")
    return ok and ImageWidget ~= nil and getmetatable(frame[1]) == ImageWidget
end

local function union(...)
    local x0, y0, x1, y1
    for i = 1, select("#", ...) do
        local r = select(i, ...)
        if type(r) == "table" and r.x and r.y and r.w and r.h then
            x0, y0 = min(x0 or r.x, r.x), min(y0 or r.y, r.y)
            x1, y1 = max(x1 or r.x + r.w, r.x + r.w), max(y1 or r.y + r.h, r.y + r.h)
        end
    end
    if x0 then return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 } end
end
M._union = union

local function geom(r)
    if not r then return end
    local ok, Geom = pcall(require, "ui/geometry")
    if ok and type(Geom) == "table" and Geom.new then return Geom:new(r) end
    return r
end

-- Where bar A will sit under a cover (nil when bar A is off).
function M.barRect(bounds)
    if M.barStyle() ~= "under" or not (bounds and bounds.w) then return end
    return { x = bounds.x, y = bounds.y + bounds.h, w = bounds.w, h = M.underHeight(bounds.w) }
end

-- A tile's progress: kept with the tile once known (false: no marks). A paint
-- uses only the book list's cache; a miss is read after the paint and
-- `repaint(tile)` gives the repaint to run when the book turns out opened.
function M.tileProgress(tile_item, path, repaint)
    local kept = tile_item._fern_progress
    if kept ~= nil then return kept or nil end
    local info = M.cachedInfo(path)
    if info then
        kept = M.progressFrom(info) or false
        tile_item._fern_progress = kept
        return kept or nil
    end
    if type(path) == "string" and path ~= "" then
        M.queueRead(path, tile_item, repaint and repaint(tile_item))
    end
end

function M._warn(err)
    if M._warned then return end
    M._warned = true
    local ok, logger = pcall(require, "logger")
    if ok then logger.warn("Home reading progress:", err) end
end
local warnOnce = M._warn

local function coverFrame(item)
    local container = item._underline_container and item._underline_container[1]
    return item._storyteller_frame or (container and container[1])
end

local function tileRect(item)
    local container = item[1]
    if container and container.dimen and container.dimen.x then return container.dimen end
    return item.dimen
end

-- The region a Home tile's repaint shows: the tile, and bar A's place.
function M.tileRegion(item)
    local frame = coverFrame(item)
    return geom(union(tileRect(item), frame and M.barRect(frame.dimen), item._fern_bar))
end

-- After a read, repaint the tile if Home still shows its page.
local function homeRepaint(item)
    local menu = item.menu
    local page, path = menu and menu.page, menu and menu.path
    return function()
        if not (menu and menu.page == page and menu.path == path and M.isHomeGrid(menu)) then return end
        local UIManager, parent = uimanager(), menu.show_parent
        if not (UIManager and parent) then return end
        UIManager:setDirty(parent, function() return "ui", M.tileRegion(item), parent.dithered end)
    end
end

function M.paintItem(item, bb)
    local entry = item.entry
    if item.is_directory or not entry or not entry.is_file then return end
    -- A remote Storyteller book has no local progress.
    if entry.storyteller_book and not entry.storyteller_local then return end
    local frame = coverFrame(item)
    local bounds = frame and frame.dimen
    if not (bounds and bounds.x and bounds.y) then return end
    local menu = item.menu
    local progress = M.tileProgress(item, entry.path or item.filepath, homeRepaint)
    if not progress then return end
    local room = menu and (menu._library_row_gap or menu.item_margin) or 0
    if item.dimen and item.dimen.y and item.dimen.h then
        room = room + max(0, item.dimen.y + item.dimen.h - (bounds.y + bounds.h))
    end
    local selecting = menu and menu.ui and menu.ui.selected_files ~= nil
    local radius = roundedCover(frame) and M.homeRadius() or 0
    local drawn = M.paint(bb, bounds, progress, { room = room, selecting = selecting, radius = radius })
    if drawn and drawn.under then
        -- Bar A reaches under the tile: a late cover's refresh (covermenu's
        -- item.refresh_dimen) must also cover where the bar was before.
        local u = drawn.under
        local bar = { x = u.x, y = u.y, w = u.w, h = u.h }
        item.refresh_dimen = geom(union(tileRect(item), item._fern_bar, bar))
        item._fern_bar = bar
    end
    return drawn
end

function M.hookItem(Item)
    if not Item or Item._fern_progress_hooked then return end
    Item._fern_progress_hooked = true
    local paintTo = Item.paintTo
    function Item:paintTo(bb, x, y)
        local result = paintTo(self, bb, x, y)
        if M.active() and M.isHomeGrid(self.menu) then
            local ok, err = pcall(M.paintItem, self, bb)
            if not ok then warnOnce(err) end
        end
        return result
    end
end

-- ── Room under every row ────────────────────────────────────────────────
-- With bar A on, Home keeps at least the bar's height between rows (a zero
-- cover spacing would put the bar on the next row's covers). The grid patch
-- (2-clean-library-grid.lua _recalculateDimen) lays out the rows; this takes
-- the row gap up to the bar and redoes its row height and top the same way:
-- 12 px clearance above and below, the shelf's bottom ledge under the rows.
function M.reserveRoom(chooser)
    local gap = chooser._library_row_gap
    if gap == nil or not chooser.item_width or not chooser.item_height or not chooser.inner_dimen then return end
    local need = M.underHeight(chooser.item_width)
    if gap >= need then return end
    local rows = max(1, chooser.nb_rows or 1)
    local height = chooser.inner_dimen.h - (chooser.others_height or 0)
    local clearance = Screen:scaleBySize(12)
    local bottom = chooser._library_shelf_ledge_height or 0
    chooser._library_row_gap = need
    local fit = floor((height - 2 * clearance - (rows - 1) * need - bottom) / rows)
    chooser.item_height = max(1, min(chooser.item_height, fit))
    if chooser.item_dimen then chooser.item_dimen.h = chooser.item_height end
    chooser._library_grid_top = max(0, floor((height - rows * chooser.item_height - (rows - 1) * need - bottom) / 2))
end

function M.hookRecalc(mosaic)
    if not mosaic or mosaic._fern_progress_recalc or type(mosaic._recalculateDimen) ~= "function" then return end
    mosaic._fern_progress_recalc = true
    local recalc = mosaic._recalculateDimen
    local function wrapped(self, ...)
        local a, b = recalc(self, ...)
        if M.barStyle() == "under" and M.isHomeGrid(self) then
            local ok, err = pcall(M.reserveRoom, self)
            if not ok then warnOnce(err) end
        end
        return a, b
    end
    mosaic._recalculateDimen = wrapped
    -- The plugin copies its methods into FileChooser (as the grid patch notes).
    local ok, FileChooser = pcall(require, "ui/widget/filechooser")
    if ok and type(FileChooser) == "table" and FileChooser._recalculateDimen == recalc then
        FileChooser._recalculateDimen = wrapped
    end
end

-- ── The floating Home folder (2-fern-library-folder.lua) ────────────────
local function folderRepaint(grid)
    local page, panel = grid.page, grid.panel
    return function(item)
        return function()
            if not (panel and panel.visible ~= false and grid.page == page) then return end
            local UIManager = uimanager()
            if not UIManager then return end
            UIManager:setDirty(panel, function()
                return "ui", geom(union(item._fern_bounds, M.barRect(item._fern_bounds), item._fern_bar)),
                    grid.has_cover or nil
            end)
        end
    end
end

function M.paintFolder(grid, bb)
    local first, last = grid:pageItems()
    local room = floor((grid.grid.row_gap or 0) * (grid.s or 1))
    local selecting = grid.manager and grid.manager.selected_files ~= nil
    local repaint
    for index = first, last do
        local item = grid.items[index]
        if item and item.is_file and item._fern_bounds then
            repaint = repaint or folderRepaint(grid)
            local progress = M.tileProgress(item, item.path, repaint)
            if progress then
                local drawn = M.paint(bb, item._fern_bounds, progress,
                    { room = room, selecting = selecting, radius = grid.radius })
                local u = drawn and drawn.under
                item._fern_bar = u and { x = u.x, y = u.y, w = u.w, h = u.h } or nil
            end
        end
    end
end

function M.hookGrid(Grid)
    if not Grid or Grid._fern_progress_hooked or not Grid.paintTo then return end
    Grid._fern_progress_hooked = true
    local paintTo = Grid.paintTo
    function Grid:paintTo(bb, x, y)
        local result = paintTo(self, bb, x, y)
        if M.active() then
            local ok, err = pcall(M.paintFolder, self, bb)
            if not ok then warnOnce(err) end
        end
        return result
    end
    -- A late cover refreshes its tile alone: with bar A, the bar under it too.
    local screenTile = Grid.screenTile
    if screenTile then
        function Grid:screenTile(index)
            local r = screenTile(self, index)
            if r and r.w and r.h and M.barStyle() == "under" then r.h = r.h + M.underHeight(r.w) end
            return r
        end
    end
end

-- ── Settings › Library › Reading progress ───────────────────────────────
function M.menu(ui)
    local function refresh()
        local chooser = ui and ui.file_chooser
        if chooser and chooser.updateItems then chooser:updateItems() end
    end
    local labels = { off = _("Off"), under = _("Under the cover"), inside = _("Inside the cover") }
    local function bar(key)
        return {
            text = labels[key],
            radio = true,
            checked_func = function() return M.barStyle() == key end,
            callback = function()
                G_reader_settings:saveSetting(M.BAR_SETTING, key)
                refresh()
            end,
        }
    end
    return {
        text = _("Reading progress"),
        sub_item_table = {
            {
                text = _("Bar"),
                mandatory_func = function() return labels[M.barStyle()] end,
                sub_item_table = { bar("off"), bar("under"), bar("inside") },
            },
            {
                text = _("Percentage"),
                checked_func = M.bubbleOn,
                callback = function()
                    G_reader_settings:saveSetting(M.BUBBLE_SETTING, not M.bubbleOn())
                    refresh()
                end,
            },
        },
    }
end

-- ── Hooks ───────────────────────────────────────────────────────────────
local function upvalue(fn, name, depth)
    if type(fn) ~= "function" then return end
    local i, nested = 1, {}
    while true do
        local key, value = debug.getupvalue(fn, i)
        if not key then break end
        if key == name then return value end
        if type(value) == "function" then nested[#nested + 1] = value end
        i = i + 1
    end
    if depth > 0 then
        for _, f in ipairs(nested) do
            local found = upvalue(f, name, depth - 1)
            if found then return found end
        end
    end
end
M._upvalue = upvalue

function M.install(plugin)
    local ok_mosaic, mosaic = pcall(require, "mosaicmenu")
    if ok_mosaic and mosaic then
        M.hookItem(upvalue(mosaic._updateItemsBuildUI, "MosaicMenuItem", 3))
        M.hookRecalc(mosaic)
    end
    local folder = package.loaded.fern_library_folder
    if folder and folder.open then M.hookGrid(upvalue(folder.open, "Grid", 1)) end
    if plugin and plugin.addToMainMenu and not plugin._fern_progress_menu then
        plugin._fern_progress_menu = true
        local addToMainMenu = plugin.addToMainMenu
        function plugin:addToMainMenu(menu_items)
            addToMainMenu(self, menu_items)
            if self.ui and self.ui.file_chooser then menu_items.library_reading_progress = M.menu(self.ui) end
        end
    end
end

package.loaded.fern_home_progress = M
local ok_patch, userpatch = pcall(require, "userpatch")
if ok_patch and userpatch and userpatch.registerPatchPluginFunc then
    userpatch.registerPatchPluginFunc("coverbrowser", M.install)
end
return M
