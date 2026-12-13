-- LuaJIT tests/storyteller-home-badge.lua <patches directory>
-- run-host: {patches}
-- Host checks for the Home cover download badge (R67, Tile.paintBadge in
-- patches/storyteller-home/StorytellerHomeTile.lua): its size cap on the
-- cover, the fill taken from the Fern accent, the states (idle, queued,
-- progress, and no badge once the book is local), color, grayscale and night
-- painting, the layer shapes and the mask cache. The blitter is a recording
-- stub: the real pixels are rendered by tests/menu-render/scene-home-badge.lua.
local patches = assert(arg[1], "usage: luajit tests/storyteller-home-badge.lua patches")
if patches:sub(-1) ~= "/" then patches = patches .. "/" end
local mods = package.loaded

local failures, checks = 0, 0
local function check(ok, message)
    checks = checks + 1
    if not ok then
        failures = failures + 1
        print("FAIL " .. tostring(message))
    end
end
local function eq(a, b, message)
    check(a == b, ("%s: got %s, want %s"):format(message, tostring(a), tostring(b)))
end
local function hex(c)
    return ("#%02x%02x%02x"):format(c[1], c[2], c[3])
end

-- ── Stubs ───────────────────────────────────────────────────────────────
local store = {}
G_reader_settings = {
    readSetting = function(_, key, default)
        if store[key] == nil then return default end
        return store[key]
    end,
    saveSetting = function(_, key, value) store[key] = value end,
    delSetting = function(_, key) store[key] = nil end,
    isTrue = function(_, key) return store[key] == true end,
    nilOrTrue = function(_, key) return store[key] ~= false end,
    has = function(_, key) return store[key] ~= nil end,
}

-- A 1264 x 1680 screen: scaleBySize as ffi/framebuffer.lua computes it.
local screen = { night_mode = false, color = true }
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(px) return math.ceil(px * 1264 / 600) end
mods["device"] = { screen = screen }
mods["gettext"] = setmetatable({}, { __call = function(_, text) return text end })

-- Masks keep their pixels; the target records each colored blit.
local created, freed = 0, 0
local BB = { TYPE_BB8 = 1, TYPE_BBRGB32 = 5 }
function BB.Color8(v) return { gray = v } end
function BB.ColorRGB32(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function BB.new(w, h, kind)
    created = created + 1
    local m = { w = w, h = h, kind = kind, px = {} }
    function m:fill(c) self.base = c.gray end
    function m:setPixel(x, y, c)
        assert(x >= 0 and y >= 0 and x < self.w and y < self.h, "mask pixel inside the mask")
        self.px[y * self.w + x] = c.gray
    end
    function m:get(x, y) return self.px[y * self.w + x] or self.base end
    function m:free() freed = freed + 1; self.freed = true end
    return m
end
mods["ffi/blitbuffer"] = BB
local function target()
    local t = { blits = {} }
    function t:colorblitFromRGB32(m, x, y, ox, oy, w, h, c)
        self.blits[#self.blits + 1] = { mask = m, x = x, y = y, w = w, h = h, rgb = c }
    end
    function t:colorblitFrom(m, x, y, ox, oy, w, h, c)
        self.blits[#self.blits + 1] = { mask = m, x = x, y = y, w = w, h = h, gray = c }
    end
    return t
end
local Geom = {}
function Geom:new(o) return o end
mods["ui/geometry"] = Geom
local function widget() return {} end
for _, name in ipairs{ "ui/widget/container/centercontainer", "ui/widget/container/framecontainer",
        "ui/widget/imagewidget", "ui/widget/iconwidget" } do
    mods[name] = { new = widget }
end

local Theme = dofile(patches .. "KoboTheme.lua")
local Tile = dofile(patches .. "storyteller-home/StorytellerHomeTile.lua")

-- ── Size: a share of the cover, like v1 ─────────────────────────────────
local dense = Tile.badgeLayout({ x = 42, y = 144, w = 212, h = 318 })
eq(dense.size, 44, "5 x 4 Home (212 x 318): 44 px badge")
eq(dense.outer .. "/" .. dense.halo .. "/" .. dense.fill, "22/2/19", "outer radius / white halo / fill radius")
eq(dense.rim, 20, "the 1 px dark rim sits between the halo and the fill")
check(dense.size / 212 > 0.19 and dense.size / 212 < 0.21, "about 20 % of the 5 x 4 cover's width")
eq(dense.x + dense.size, 42 + 212 - 7, "7 px from the cover's right edge")
eq(dense.y, 144 + 7, "7 px from the cover's top edge")
local default = Tile.badgeLayout({ x = 0, y = 0, w = 286, h = 429 })
eq(default.size, 44, "code-default 4 x 3 cover: the same 44 px badge")
for w = 20, 600 do
    local h = math.floor(w * 3 / 2)
    local layout = Tile.badgeLayout({ x = 0, y = 0, w = w, h = h })
    if layout then
        check(layout.size <= 0.21 * w + 0.001, "badge no wider than 21 % of a cover " .. w .. " px wide")
        check(layout.size <= 44, "badge never above 44 px: " .. w)
        check(layout.x >= 0 and layout.y >= 0 and layout.x + layout.size <= w and layout.y + layout.size <= h,
            "badge inside the cover: " .. w)
        check(layout.fill >= 3, "a fill left inside the rims: " .. w)
    else
        check(w < 58, "only covers under 58 px go without a badge: " .. w)
    end
end
local landscape = Tile.badgeLayout({ x = 0, y = 0, w = 400, h = 120 })
eq(landscape.size, 24, "a wide, short cover caps by its height")
eq(Tile.badgeLayout({ x = 0, y = 0, w = 150, h = 225 }).halo, 1, "a small badge keeps a 1 px halo")

-- ── Fill: the Fern accent pushed dark ───────────────────────────────────
local function hls(c)
    local r, g, b = c[1] / 255, c[2] / 255, c[3] / 255
    local hi, lo = math.max(r, g, b), math.min(r, g, b)
    local l, s, h = (hi + lo) / 2, 0, 0
    if hi ~= lo then
        local d = hi - lo
        s = l <= 0.5 and d / (hi + lo) or d / (2 - hi - lo)
        if hi == r then h = (g - b) / d elseif hi == g then h = 2 + (b - r) / d else h = 4 + (r - g) / d end
        h = (h / 6) % 1
    end
    return h, l, s
end
eq(hex(Tile.badgeFill({ 0x3c, 0x62, 0x52 })), "#176343", "Sage gives designer A's #176343")
eq(hex(Tile.badgeFill({ 0x37, 0x65, 0x8a })), "#174163", "Sky gives #174163")
eq(hex(Tile.badgeFill({ 0x8c, 0x2c, 0x58 })), "#63173a", "Berry gives #63173a")
eq(hex(Tile.badgeFill({ 0x8a, 0x66, 0x1a })), "#674c13", "Ochre gives #674c13")
eq(hex(Tile.badgeFill(nil)), "#176343", "no theme: Sage")
eq(hex(Tile.badgeFill({ 128, 128, 128 })), "#3d3d3d", "a gray accent stays gray, darkened")
local low_white, max_luma, low_name = math.huge, 0
for _, id in ipairs(Theme.order) do
    for _, level in ipairs(Theme.levels) do
        for _, boost in ipairs({ false, true }) do
            local accent = Theme.tokens(id, level.id).accent
            if boost then accent = Theme.rounded(Theme.mix(accent, Theme.INK, 0.35)) end
            local fill = Tile.badgeFill(accent)
            local h0, _, s0 = hls(accent)
            local h1, l1, s1 = hls(fill)
            local name = id .. "/" .. level.id .. (boost and "/contrast" or "")
            check(l1 <= 0.245 and s1 >= 0.6, name .. ": lightness <= 0.24 and saturation >= 0.62")
            if s0 > 0.05 then
                local dh = math.abs(h1 - h0)
                check(math.min(dh, 1 - dh) < 0.02, name .. ": the accent's hue is kept")
            end
            local white = Theme.contrast(Theme.WHITE, fill)
            if white < low_white then low_white, low_name = white, name end
            max_luma = math.max(max_luma, Theme.luma(fill))
        end
    end
end
check(low_white >= 5.5, "white on every fill at least 5.5:1, got " .. low_white)
check(max_luma <= 95, "without color every fill is a dark gray (luma <= 95), got " .. max_luma)
print(("fills: white contrast >= %.2f:1 (lowest %s), gray luma <= %d"):format(low_white, low_name, max_luma))
local track = Tile.badgeTrack({ 0x17, 0x63, 0x43 })
eq(hex(track), "#6f9e8a", "track: the fill mixed 38 % toward white")

-- ── States ──────────────────────────────────────────────────────────────
eq(Tile.badgeState(nil), "idle", "no download: idle")
eq(Tile.badgeState(true), "queued", "started, no byte count yet: queued")
eq(Tile.badgeState("12M"), "queued", "unknown total: the queued ring")
local state, percent = Tile.badgeState("40%")
eq(state .. percent, "progress40", "a percentage: progress")
eq(select(2, Tile.badgeState("0%")), 0, "0 %: progress with an empty track")
eq(select(2, Tile.badgeState("140%")), 100, "a percentage is capped at 100")

-- ── Layer shapes ────────────────────────────────────────────────────────
local function cov(layer, i, j, done) return Tile.badgeCoverage(dense, layer, i, j, done) end
eq(cov("halo", 0, 0), 0, "the square's corner is outside the badge")
eq(cov("halo", 22, 1), 1, "the halo reaches the top edge")
eq(cov("halo", 22, 0) > 0, true, "the halo's antialiased edge")
eq(cov("rim", 22, 1), 0, "the rim starts inside the 2 px halo")
check(cov("rim", 22, 2) > 0.95, "the 1 px rim")
eq(cov("fill", 22, 2) < 1, true, "the fill starts inside the rim")
eq(cov("fill", 22, 4), 1, "the fill")
eq(cov("arrow", 21, 21) + cov("arrow", 22, 21) > 1, true, "the arrow's shaft at the centre")
check(cov("arrow", 22, 22 - 19) == 0, "the arrow stays clear of the rim")
-- Clockwise from 12 o'clock: at 40 % the right side is done and the left is not.
local band_x, band_y = 22 + 16 - 1, 22          -- 3 o'clock, on the track's centre line
eq(cov("arc", band_x, band_y, 0.4), 1, "40 %: the arc covers 3 o'clock")
eq(cov("arc", 43 - band_x, band_y, 0.4), 0, "40 %: the arc leaves 9 o'clock")
eq(cov("arc", 43 - band_x, band_y, 1), 1, "100 %: the arc closes")
eq(cov("arc", 21, 3 + 3, 0), 0, "0 %: no arc")
eq(cov("track", 43 - band_x, band_y), 1, "the track runs all the way round")
local arrow_on_track, arrow_on_dots = false, false
local arc_pixels, track_pixels = 0, 0
for j = 0, 43 do
    for i = 0, 43 do
        if cov("arrow", i, j) > 0 and cov("track", i, j) > 0 then arrow_on_track = true end
        if cov("arrow", i, j) > 0 and cov("dots", i, j) > 0 then arrow_on_dots = true end
        if cov("arc", i, j, 0.4) >= 0.5 then arc_pixels = arc_pixels + 1 end
        if cov("track", i, j) >= 0.5 then track_pixels = track_pixels + 1 end
        check(cov("track", i, j) == 0 or cov("fill", i, j) == 1, "the track stays inside the fill")
    end
end
check(not arrow_on_track and not arrow_on_dots, "the arrow never touches the track or the dots")
check(arc_pixels > track_pixels * 0.37 and arc_pixels < track_pixels * 0.47,
    ("the 40 %% arc covers about 40 %% of the track (%d of %d)"):format(arc_pixels, track_pixels))
-- The track is about 4 px thick (designer C's weight) on the 19 px fill.
local thick = 0
for i = 0, 21 do if cov("track", i, 22) >= 0.5 then thick = thick + 1 end end
eq(thick, 4, "a 4 px progress track")
-- Twelve separate dots.
local seen, blobs = {}, 0
for j = 0, 43 do
    for i = 0, 43 do
        if cov("dots", i, j) >= 0.5 and not seen[j * 44 + i] then
            blobs = blobs + 1
            local queue = { { i, j } }
            seen[j * 44 + i] = true
            while #queue > 0 do
                local p = table.remove(queue)
                for _, d in ipairs({ { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, -1 }, { 1, -1 }, { -1, 1 } }) do
                    local x, y = p[1] + d[1], p[2] + d[2]
                    if x >= 0 and y >= 0 and x < 44 and y < 44 and not seen[y * 44 + x] and cov("dots", x, y) >= 0.5 then
                        seen[y * 44 + x] = true
                        queue[#queue + 1] = { x, y }
                    end
                end
            end
        end
    end
end
eq(blobs, 12, "the queued ring: 12 separate dots")

-- ── Painting ────────────────────────────────────────────────────────────
local progress = nil
local recorded
local controller = {
    downloadBadge = function(_, uuid) assert(uuid == "u1"); return progress end,
    recordBadge = function(_, uuid, box) recorded = { uuid = uuid, box = box } end,
}
local book = { title = "Fixture", author = "" }
local item = { entry = { storyteller_book = book, storyteller_uuid = "u1" },
    _storyteller_frame = { dimen = { x = 42, y = 144, w = 212, h = 318 } } }

local function paint()
    recorded = nil
    local bb = target()
    Tile.paintBadge(item, controller, bb)
    return bb.blits
end
local function colors(blits)
    local out = {}
    for _, b in ipairs(blits) do
        out[#out + 1] = b.rgb and hex({ b.rgb.r, b.rgb.g, b.rgb.b }) or ("g" .. b.gray.gray)
    end
    return table.concat(out, " ")
end
local function masked(blits, layer, ...)
    for _, b in ipairs(blits) do
        local m = b.mask
        local hits, want = 0, 0
        for j = 0, m.h - 1 do
            for i = 0, m.w - 1 do
                local expect = math.floor(Tile.badgeCoverage(dense, layer, i, j, ...) * 255 + 0.5)
                if expect > 0 then want = want + 1 end
                if (m:get(i, j) or 0) == expect and expect > 0 then hits = hits + 1 end
            end
        end
        if want > 0 and hits == want then return b end
    end
end

-- Idle, in color, Sage at Strong (the default).
local blits = paint()
local fill = hex(Tile.badgeFill(Theme.resolved().accent))
eq(colors(blits), "#ffffff #000000 " .. fill .. " #ffffff", "idle: halo, rim, fill, arrow")
eq(fill, "#176343", "the default theme's fill")
for _, b in ipairs(blits) do
    check(b.x == dense.x and b.y == dense.y and b.w == 44 and b.h == 44, "each layer painted in the badge square")
end
check(masked(blits, "halo") == blits[1] and masked(blits, "rim") == blits[2] and masked(blits, "fill") == blits[3]
    and masked(blits, "arrow") == blits[4], "idle: the layers' masks")
eq(recorded and recorded.uuid, "u1", "the badge box is recorded for progress repaints")
check(recorded.box.x == dense.x and recorded.box.y == dense.y and recorded.box.w == 44 and recorded.box.h == 44,
    "the repaint box is the 44 x 44 badge square only")

-- Queued: the dot ring under the arrow; no hourglass, no text.
progress = true
blits = paint()
eq(colors(blits), "#ffffff #000000 #176343 #ffffff #ffffff", "queued: halo, rim, fill, dots, arrow")
check(masked(blits, "dots") == blits[4], "queued: the dot ring")
progress = "12M"
eq(colors(paint()), "#ffffff #000000 #176343 #ffffff #ffffff", "unknown total: the same dot ring")

-- Progress: the lighter track and the white arc.
progress = "40%"
blits = paint()
eq(colors(blits), "#ffffff #000000 #176343 #6f9e8a #ffffff #ffffff", "40 %: halo, rim, fill, track, arc, arrow")
check(masked(blits, "track") == blits[4] and masked(blits, "arc", 0.4) == blits[5], "40 %: track and arc masks")
progress = "0%"
eq(colors(paint()), "#ffffff #000000 #176343 #6f9e8a #ffffff", "0 %: the empty track, no arc")

-- Grayscale: the same layers as gray levels; the fill is a dark disc.
screen.color = false
progress = "40%"
blits = paint()
eq(colors(blits), "g255 g0 g73 g142 g255 g255", "grayscale 40 %: white, black, dark fill, light track")
screen.color = true

-- Night: every layer pre-inverted, so the inverting screen shows the day badge.
screen.night_mode = true
Theme.invalidate()
progress = nil
eq(colors(paint()), "#000000 #ffffff #e89cbc #000000", "night: halo, rim, fill and arrow as complements")
screen.color = false
eq(colors(paint()), "g0 g255 g182 g0", "night, grayscale: complements")
screen.color, screen.night_mode = true, false
Theme.invalidate()

-- The fill follows the user's Fern accent.
Theme.set("palette", "berry")
eq(colors(paint()):match("^%S+ %S+ (%S+)"), hex(Tile.badgeFill(Theme.resolved().accent)), "Berry: the fill follows")
check(colors(paint()):match("^%S+ %S+ (%S+)") ~= "#176343", "Berry is not Sage")
Theme.set("palette", "sky")
Theme.set("night_palette", "ochre")
screen.night_mode = true
Theme.invalidate()
local ochre = Tile.badgeFill(Theme.tokens("ochre", Theme.get("intensity")).accent)
eq(colors(paint()):match("^%S+ %S+ (%S+)"), hex({ 255 - ochre[1], 255 - ochre[2], 255 - ochre[3] }),
    "night: the night palette's accent")
screen.night_mode = false
Theme.reset()
Theme.invalidate()

-- No badge: a local book, a missing frame, an unplaced frame, a tiny cover.
item.entry.storyteller_local = true
eq(#paint(), 0, "a local book: no badge (the normal repaint clears it)")
check(recorded == nil, "a local book records no repaint box")
item.entry.storyteller_local = nil
local frame = item._storyteller_frame
item._storyteller_frame = nil
eq(#paint(), 0, "no frame: no badge")
item._storyteller_frame = { dimen = { w = 212, h = 318 } }
eq(#paint(), 0, "a frame not yet placed: no badge")
item._storyteller_frame = { dimen = { x = 0, y = 0, w = 40, h = 60 } }
eq(#paint(), 0, "a 40 px cover: no badge")
item._storyteller_frame = frame

-- ── Mask cache ──────────────────────────────────────────────────────────
progress = "41%"
paint()
local before = created
paint()
eq(created, before, "repainting the same state creates no mask")
progress = "42%"
local freed_before = freed
paint()
eq(created, before + 1, "a new percent builds one arc mask")
eq(freed, freed_before + 1, "and frees the previous one")

print(("%d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
