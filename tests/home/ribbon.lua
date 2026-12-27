-- run-host:
-- covers: patches/2-fern-home-progress.lua patches/KoboTheme.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- tier: everyday
-- The ivory ribbon on Home covers, as a download badge and as Reading progress: its shape, symbols, labels and
-- colors, where it sits on covers of every size, and the masks both keep for the next paint.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local k = T.koreader()
local R = T.use("ribbons")
local Tile, at, place, color = R.Tile, R.at, R.place, R.color
local Theme = T.module("kobo_theme", dofile(T.repo .. "/patches/KoboTheme.lua"))
Theme.set("palette", "sage")

-- ── The download badge ──────────────────────────────────────────────────
local entry = { storyteller_book = {}, storyteller_uuid = "remote" }
local bounds = { x = 42, y = 144, w = 212, h = 318 } -- a cover of Home's 5 × 4 grid
local item = { entry = entry, _storyteller_frame = { dimen = bounds } }
local function badge(label, tile)
    local canvas, region = R.canvas(), nil
    Tile.paintBadge(tile or item, {
        downloadBadge = function(_, uuid) T.eq(uuid, "remote", "the badge asks for its own book's download"); return label end,
        recordBadge = function(_, uuid, box) T.eq(uuid, "remote", "and is known by it"); region = box end,
    }, canvas)
    return canvas.layers, region
end
T.eq(package.loaded.fern_home_progress, nil, "download badges need no Reading progress")
local available, region = badge()
local queued, queued_region = badge(true)
local unknown, unknown_region = badge("12M")
local downloading, downloading_region = badge("42%")
T.eq(place(region), "164/144/90/90", "the badge is redrawn as a whole, shadow included")
T.eq(place(queued_region), place(region), "in the same place while the book waits")
T.eq(place(unknown_region), place(region), "while its size is not known")
T.eq(place(downloading_region), place(region), "and while it downloads")
T.eq(#available, 6, "available: the ribbon and one symbol")
T.check(at(available[6].mask, 44, 26) == 255 and at(available[6].mask, 44, 44) == 255, "an arrow into a tray")
T.eq(#queued, 7, "queued: the ribbon and two symbols")
T.check(at(queued[6].mask, 44, 26) == 255 and at(queued[6].mask, 44, 44) == 0, "the same arrow without a tray")
for _, x in ipairs({ 36, 44, 52 }) do T.eq(at(queued[7].mask, x, 46), 255, "over three dots") end
T.eq(at(queued[7].mask, 40, 46), 0, "with gaps between them")
T.check(#unknown == 7 and unknown[6].mask == queued[6].mask and unknown[7].mask == queued[7].mask,
    "a download of unknown size keeps the queued symbols")
T.eq(#downloading, 7, "downloading: the ribbon, arrow and percentage")
T.check(#R.texts == 1 and R.texts[1].text == "42%", "the only text")
T.check(R.texts[1].x == 33 and R.texts[1].baseline == 56, "centered below the arrow")
T.check(R.texts[1].adjusted, "in the font's own bold, where it has one")
for i = 1, 5 do
    T.check(available[i].mask == queued[i].mask and available[i].mask == downloading[i].mask, "every badge has the same paper and shadow")
    T.eq(color(available[i]), color(downloading[i]), "in the same colors")
end
for _, layers in ipairs({ available, queued, downloading }) do
    for _, layer in ipairs(layers) do T.eq(place(layer), place(region), "nothing is painted outside the region") end
end
for _, label in ipairs({ "0%", "99%", "100%" }) do
    badge(label)
    T.eq(R.texts[#R.texts].text, label, "a reported percentage is shown as it is")
end
local built = R.built
badge("42%")
T.eq(R.built, built, "a percentage seen before builds nothing")

-- With Hardcover on, the ribbon rises over the edge of the pages.
item._fern_ribbon_rise = 12
local raised, raised_region = badge()
T.eq(place(raised_region), "164/141/90/90", "the ribbon rises 3 px with Hardcover on")
T.eq(raised[2].mask, available[2].mask, "its paper keeps the shape")
T.check(raised[5].mask ~= available[5].mask, "with a brighter highlight")
item._fern_ribbon_rise = nil

-- ── The shape ───────────────────────────────────────────────────────────
local shadow, paper = available[1].mask, available[2].mask
T.check(at(paper, 13, 30) == 0 and at(paper, 14, 30) == 255, "the paper starts 14 px in")
T.check(at(paper, 75, 30) == 255 and at(paper, 76, 30) == 0, "and ends 14 px before the edge")
T.check(at(paper, 44, 66) == 0 and at(paper, 20, 66) == 255 and at(paper, 72, 66) == 255, "its end is notched")
T.check(at(shadow, 79, 40) > at(shadow, 82, 40) and at(shadow, 82, 40) > 0, "the shadow is soft and wider than the paper")
T.check(at(shadow, 80, 30) > 0 and at(paper, 80, 30) == 0, "all along its right side")
-- Above the notch every row is whole: it rises once and falls once, with no gap between.
local broken = {}
for name, mask in pairs({ shadow = shadow, paper = paper }) do
    for row = 6, 55 do
        local falling, before = false, 0
        for column = 0, 89 do
            local level = at(mask, column, row)
            if level < before then falling = true elseif level > before and falling then broken[name .. " row " .. row] = true end
            before = level
        end
    end
end
T.eq(next(broken), nil, "neither has a hole")
T.check(at(available[4].mask, 45, 0) > at(available[4].mask, 45, 6), "the fold is darkest at the top")
T.check(at(available[5].mask, 45, 5) > at(available[5].mask, 45, 14), "with a highlight under it")
T.eq(color(available[2]), "#fff8de", "the paper is ivory")

-- ── Reading progress ────────────────────────────────────────────────────
local Progress = R.Progress
local settings = k.settings
settings[Progress.SETTING] = true
local function read(progress, cover, options)
    local canvas = R.canvas()
    local box = Progress.paint(canvas, cover or bounds, progress, options)
    return canvas.layers, box
end
local half = { part = 0.5, done = false }
local reading, box = read({ part = 0.42, done = false })
T.eq(place(box), place(region), "Reading progress sits where a download badge does")
T.check(#reading == 6 and box.text == "42%" and R.texts[#R.texts].bold, "with bold digits and no arrow")
T.check(reading[6].mask ~= downloading[7].mask and color(reading[6]) == color(downloading[7]),
    "the same ink with a different baseline")
for i = 1, 5 do
    local layer = reading[i]
    T.check(layer.mask == downloading[i].mask and color(layer) == color(downloading[i]), "layer " .. i .. " is the badge's own")
end
T.eq(color(reading[6]), "#193b31", "the ink is dark green with the Sage palette")
R.texts = {}
local done, finished = read({ part = 1, done = true })
T.check(finished.check and not finished.text and #R.texts == 0, "a finished book has a seal and no label")
T.eq(finished.w, box.w, "on a ribbon of the same size")
T.check(color(done[6]) == "#193b31" and color(done[7]) == "#fff8de", "a dark seal with an ivory check")
T.check(at(done[6].mask, 65, 32) > 200 and at(done[6].mask, 64, 37) < 30, "its outline is scalloped")
T.check(at(done[7].mask, 35, 32) == 255 and at(done[7].mask, 42, 39) == 255 and at(done[7].mask, 56, 24) == 255, "the check has two strokes")
T.check(at(done[7].mask, 42, 40) == 255 and at(done[7].mask, 42, 42) == 0, "heavy ones")
local _, unread = read({ part = 0, done = false })
T.eq(unread.text, "TO\nREAD", "a book not begun says so")
T.check(R.texts[1].text == "TO" and R.texts[1].baseline == 30 and R.texts[2].text == "READ" and R.texts[2].baseline == 47, "in two lines")
for part, label in pairs({ [0] = "TO\nREAD", [0.004] = "0%", [0.29] = "29%", [0.4799] = "47%", [0.57] = "57%", [0.58] = "58%", [0.999] = "99%" }) do
    T.eq(Progress.label({ part = part, done = false }), label, "the label at " .. part)
end
T.eq(Progress.label({ part = 1, done = true }), nil, "no label for a finished book")
settings[Progress.SETTING] = false
T.eq(#read(half), 0, "without Reading progress no ribbon")
T.eq(#badge("42%"), 7, "and the download badges stay")
settings[Progress.SETTING] = true

-- ── Colors ──────────────────────────────────────────────────────────────
-- Night mode inverts the screen and covers keep their colors, so each layer is painted as its complement.
k.screen.night_mode = true
local night = badge("42%")
T.eq(color(night[2]), "#000721", "Night mode complements the paper")
T.eq(color(night[6]), "#e6c4ce", "and the ink")
T.eq(night[6].mask, downloading[6].mask, "with the same masks")
settings.color_rendering = false
T.eq(color(badge("42%")[2]), 255 - 247, "also on a grayscale screen")
k.screen.night_mode = false
local gray = badge("42%")
T.check(color(gray[2]) == 247 and color(gray[6]) == 48, "grayscale takes the luma of the paper and the ink")
settings.color_rendering = nil
Theme.set("palette", "berry")
local berry = color(badge("42%")[6])
T.check(berry ~= "#193b31" and color(badge("42%")[2]) == "#fff8de", "the ink follows the palette, the paper stays ivory")
done = read({ part = 1, done = true })
T.check(color(done[6]) == berry and color(done[7]) == "#fff8de", "and the seal with it")
settings.fern_home_progress_colors = "green"
T.eq(color(read(half)[6]), berry, "Reading progress too: a fixed green saved long ago does nothing")
settings.fern_home_progress_colors = nil
Theme.set("palette", "sage")

-- ── Covers of other sizes ───────────────────────────────────────────────
settings.library_grid_radius = 18
for _, size in ipairs({ { 280, 430 }, { 70, 120 }, { 90, 40 }, { 35, 100 } }) do
    local w, h = size[1], size[2]
    local cover = { x = 3, y = 9, w = w, h = h }
    local layers, spot = badge(true, { entry = entry, _storyteller_frame = { dimen = cover } })
    if math.min(w, h) < 36 then
        T.check(#layers == 0 and not spot, "a tiny cover has no badge")
    else
        T.check(spot.x >= 3 and spot.y >= 9 and spot.x + spot.w <= 3 + w and spot.y + spot.h <= 9 + h,
            ("the badge stays on a cover of %d × %d"):format(w, h))
        T.eq(at(layers[2].mask, spot.w - 1, 0), 0, "and leaves its corner clear")
    end
end
local _, large = read({ part = 0.09 }, { x = 1, y = 2, w = 310, h = 445 })
T.eq(large.w, box.w, "a larger cover has a ribbon of the same size")
local _, short = read(half, { x = 0, y = 0, w = 120, h = 60 })
T.eq(short.h, 60, "a short cover holds the shadow too")
T.eq(#read(half, { x = 0, y = 0, w = 30, h = 45 }), 0, "and a tiny one has none")
local advance = R.advance
function R.advance(_, face) return face.size * 2.1 end
read({ part = 0.88 }, { x = 0, y = 0, w = 36, h = 64 })
T.check(R.texts[#R.texts].text == "88%" and R.texts[#R.texts].x >= 7, "wide digits shrink to fit the narrowest ribbon")
R.advance = advance
for _, size in ipairs({ { 78, 142 }, { 130, 57 }, { 44, 44 } }) do
    local cover = { x = 7, y = 11, w = size[1], h = size[2] }
    local radius = math.min(18, math.floor(math.min(cover.w, cover.h) / 2))
    local layers = read(half, cover, { radius = 18 })
    local outside = 0
    for _, layer in ipairs(layers) do
        for row = 0, layer.h - 1 do
            local dy = math.max(0, radius - math.min(row, cover.h - 1 - row) - 0.5)
            local cut = math.floor(radius - math.sqrt(radius * radius - dy * dy) + 0.5)
            for column = 0, layer.w - 1 do
                local x = layer.x + column - cover.x
                if x < cut or x >= cover.w - cut then outside = outside + at(layer.mask, column, row) end
            end
        end
    end
    T.check(#layers > 0 and outside == 0, ("the ribbon stays inside the rounded corners of %d × %d"):format(size[1], size[2]))
end
settings.library_grid_radius = nil

-- ── Covers with no badge ────────────────────────────────────────────────
entry.storyteller_local = true
local layers, spot = badge("99%")
T.check(#layers == 0 and not spot, "a book on the Kobo has no download badge")
entry.storyteller_local = nil
T.eq(#badge(false, { entry = entry }), 0, "nor has a tile whose cover is not placed yet")

-- ── The kept masks ──────────────────────────────────────────────────────
local function page()
    for i = 1, 20 do read({ part = i / 23, done = false }, { x = 0, y = 0, w = 150 + i * 3, h = 318 }) end
end
page()
built = R.built
page()
T.eq(R.built, built, "a page painted again builds nothing")
T.eq(Tile.RIBBON_MASK_LIMIT, 256, "256 masks are kept")
Tile.clearRibbonMasks()
built = R.built
local function mask(name) return Tile._ribbonMask(name, 2, 2, function() return 1 end) end
local first = mask("first")
local second = mask("second")
for i = 3, 256 do mask("mask " .. i) end
mask("first") -- used again: now the newest
mask("one more")
T.check(first:getAllocated() ~= 0 and second:getAllocated() == 0, "one more frees the one not used for longest")
T.eq(R.built - built, 257, "and builds only itself")
Tile.clearRibbonMasks()
T.eq(first:getAllocated(), 0, "clearing frees them all")
T.eq(R.outside, 0, "no mask was written outside its size")
T.finish()
