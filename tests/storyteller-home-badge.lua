-- LuaJIT tests/storyteller-home-badge.lua <patches directory>
-- run-host: {patches}
-- Home download ribbons use the Reading progress painter for their paper,
-- shadow and percentages. Record the masks and the refresh box.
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
function screen:getWidth() return 1264 end
function screen:getHeight() return 1680 end
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(px) return math.ceil(px * 1264 / 600) end
mods["device"] = { screen = screen }
mods["gettext"] = setmetatable({}, { __call = function(_, text) return text end })

-- Masks keep their pixels; the target records each colored blit.
local created = 0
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
    function m:free() end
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


local text_draws = {}
mods["ui/font"] = { getFace = function(_, name, size) return { name = name, size = size } end }
mods["ui/rendertext"] = {
    sizeUtf8Text = function(_, x, width, face, text) return { x = 8 * #text } end,
    renderUtf8Text = function(_, bb, x, baseline, face, text)
        text_draws[#text_draws + 1] = { text = text, x = x, y = baseline }
        for col = x, x + 8 * #text - 1 do bb:setPixel(col, baseline - 1, BB.Color8(255)) end
    end,
}
local entry = { storyteller_book = {}, storyteller_uuid = "remote" }
local bounds = { x = 42, y = 144, w = 212, h = 318 }
local item = { entry = entry, _storyteller_frame = { dimen = bounds } }
local function paint(label, current_item)
    local bb = target()
    local region
    local controller = {
        downloadBadge = function(_, uuid)
            eq(uuid, "remote", "read this book's download")
            return label
        end,
        recordBadge = function(_, uuid, box)
            eq(uuid, "remote", "track this book's repaint")
            region = box
        end,
    }
    Tile.paintBadge(current_item or item, controller, bb)
    return bb.blits, region
end
local function coord(box)
    return ("%d/%d/%d/%d"):format(box.x, box.y, box.w, box.h)
end
local function rgb(c) return { c.r, c.g, c.b } end

-- The tile works before the Reading progress user patch has loaded.
eq(mods.fern_home_progress, nil, "Reading progress user patch absent")
local available, region = paint()
local queued, queue_region = paint(true)
local unknown, unknown_region = paint("12M")
local downloading, downloading_region = paint("42%")
eq(#available, 6, "available: ribbon and download-to-tray symbol")
eq(#queued, 7, "queued: ribbon, arrow and dots")
eq(#unknown, 7, "unknown total: queued symbol")
eq(#downloading, 6, "downloading: ribbon and percentage")
eq(coord(region), "164/144/90/90", "refresh box covers the full ribbon")
eq(coord(queue_region), coord(region), "queue refresh box")
eq(coord(unknown_region), coord(region), "unknown total refresh box")
eq(coord(downloading_region), coord(region), "percentage refresh box")
eq(#text_draws, 1, "only downloading paints text")
eq(text_draws[1].text, "42%", "download uses the reported percentage")
eq(text_draws[1].x, 33, "download percentage is horizontally centered")
eq(text_draws[1].y, 41, "download percentage baseline")

item._fern_ribbon_rise = 12
local raised, raised_region = paint()
eq(coord(raised_region), "164/141/90/90", "Hardcover download ribbon lifts 3 px into the page edge")
eq(raised[2].mask, available[2].mask, "Hardcover keeps the paper shape")
check(raised[5].mask ~= available[5].mask, "Hardcover gives the ribbon the brighter highlight")
item._fern_ribbon_rise = nil

for i = 1, 5 do
    eq(available[i].mask, queued[i].mask, "paper and shadow masks reused when queued")
    eq(available[i].mask, downloading[i].mask, "paper and shadow masks reused while downloading")
    eq(hex(rgb(available[i].rgb)), hex(rgb(downloading[i].rgb)), "paper and shadow colors stay the same")
end
local shadow, paper = available[1].mask, available[2].mask
eq(paper:get(13, 20), 0, "paper begins inside the box")
eq(paper:get(76, 20), 0, "paper has a 14 px right inset")
eq(paper:get(75, 20), 255, "paper reaches the last column before the right inset")
eq(paper:get(44, 66), 0, "paper notch clears the middle")
eq(paper:get(72, 66), 255, "paper notch stays lower at the sides")
check(shadow:get(80, 30) > 0 and paper:get(80, 30) == 0, "refresh box includes shadow beyond the paper")
eq(hex(rgb(available[2].rgb)), "#fff8de", "ivory paper")
for _, blits in ipairs{ available, queued, downloading } do
    for _, layer in ipairs(blits) do eq(coord(layer), coord(region), "all layers paint inside the refresh box") end
end

eq(available[6].mask:get(44, 26), 255, "available has a down arrow")
eq(available[6].mask:get(44, 44), 255, "available has a tray under the arrow")
eq(queued[6].mask:get(44, 26), 255, "queued has a down arrow")
eq(queued[6].mask:get(44, 44), 0, "queued has space below the arrow")
for _, x in ipairs{ 36, 44, 52 } do eq(queued[7].mask:get(x, 46), 255, "queued has a dot") end
eq(queued[7].mask:get(40, 46), 0, "queued dots have a gap")
eq(unknown[6].mask, queued[6].mask, "unknown total reuses the queued arrow")
eq(unknown[7].mask, queued[7].mask, "unknown total reuses the queued dots")
for _, label in ipairs{ "0%", "99%", "100%" } do
    paint(label)
    eq(text_draws[#text_draws].text, label, "reported percentage " .. label)
end
local built = created
paint("42%")
eq(created, built, "a repeated percentage uses its cached mask")

-- Same Reading progress label, paint region, palette and layers.
local Progress = dofile(patches .. "2-fern-home-progress.lua")
local read = target()
local reading_region = Progress.paint(read, bounds, { part = 0.42, done = false })
eq(coord(reading_region), coord(region), "Reading progress and downloads share the refresh bounds")
eq(#read.blits, #downloading, "reading and download percentages have the same layers")
for i, layer in ipairs(read.blits) do
    local expected = downloading[i]
    eq(hex(rgb(layer.rgb)), hex(rgb(expected.rgb)), "reading and download colors match for layer " .. i)
    eq(layer.mask, expected.mask, "reading and download share the mask for layer " .. i)
end
store[Progress.SETTING] = false
eq(Progress.paint(target(), bounds, { part = 0.42, done = false }), nil, "Reading progress switch still works")
eq(#paint("42%"), 6, "download ribbon still paints with Reading progress off")

-- Grayscale and Night keep the same masks and complement the colors.
screen.color = false
local gray = paint("42%")
eq(gray[2].gray.gray, 247, "grayscale uses ivory luma")
check(gray[6].gray.gray < 100, "grayscale ink stays dark")
screen.night_mode = true
local night_gray = paint("42%")
eq(night_gray[2].gray.gray, 255 - gray[2].gray.gray, "Night complements the grayscale paper")
screen.color = true
local night = paint("42%")
eq(hex(rgb(night[2].rgb)), "#000721", "Night complements the ivory paper")
eq(night[6].mask, downloading[6].mask, "Night reuses the centered text mask")
screen.night_mode = false
Theme.set("palette", "berry")
local berry = paint("42%")
eq(hex(rgb(berry[2].rgb)), "#fff8de", "the palette keeps the paper ivory")
check(hex(rgb(berry[6].rgb)) ~= hex(rgb(downloading[6].rgb)), "the ink follows the palette")

-- The region stays on the cover at smaller sizes.
local function smallCover(w, h)
    local cover = { x = 3, y = 9, w = w, h = h }
    local blits, box = paint(true, { entry = entry, _storyteller_frame = { dimen = cover } })
    if math.min(w, h) >= 36 then
        check(box.x >= cover.x and box.y >= cover.y and box.x + box.w <= cover.x + w
            and box.y + box.h <= cover.y + h, "ribbon stays on a " .. w .. " x " .. h .. " cover")
        eq(blits[2].mask:get(box.w - 1, 0), 0, "paper leaves the outer corner clear")
    else
        eq(box, nil, "a tiny cover needs no badge refresh")
        eq(#blits, 0, "a tiny cover has no download ribbon")
    end
end
store.library_grid_radius = 18
smallCover(280, 430)
smallCover(70, 120)
smallCover(90, 40)
smallCover(35, 100)

entry.storyteller_local = true
local local_blits, local_region = paint("99%")
eq(#local_blits, 0, "a downloaded book has no download ribbon")
eq(local_region, nil, "a downloaded book records no download refresh")
eq(#paint(false, { entry = entry }), 0, "a tile without a cover frame is ignored")
print(("%d checks, %d failed"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
