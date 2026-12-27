-- run-host:
-- covers: patches/2-sleep-screen-crop.lua patches/FernSleepCovers.lua patches/FernAiSides.lua
-- tier: everyday
-- The book cover on the Sleep screen (2-sleep-screen-crop.lua): Cropping, Always crop this book, what fills
-- the space around the cover, Blend sides, Blur, Cover shadow and the picture for a preview, with stock's own selection of the
-- Sleep screen image and its own scaling, on real pixel buffers. Anything but a book's cover stays stock's.
-- Most pictures are made for a screen a quarter as wide and high as the Libra Colour's: blur, shadow and fade
-- are shares of the screen, so the picture is the same with a sixteenth of the pixels. The crop limit and a
-- few soft pictures are also checked at the Libra Colour's own size.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local k = T.koreader{ settings = {
    screensaver_type = "cover", screensaver_show_message = false, lastfile = "a.epub",
    library_grid_crop_tolerance_landscape = 0, legacy_image_scaling = true,
} }
T.use("widgets")
T.module("ui/network/networklistener", {})
local ffi, BB, prefs = require("ffi"), require("ffi/blitbuffer"), k.settings
local floor = math.floor
local warnings = {}
require("logger").warn = function(...) warnings[#warnings + 1] = table.concat({ tostring((...)), tostring((select(2, ...))) }, " ") end
require("libs/libkoreader-lfs").attributes = function() return "file" end
T.module("document/documentregistry", { isImageFile = function() return false end })
local LuaSettings = require("luasettings")
local books = { ["a.epub"] = LuaSettings:wrap({}), ["b.epub"] = LuaSettings:wrap({}) }
T.module("ui/widget/booklist", {
    hasBookBeenOpened = function(path) return books[path] ~= nil end,
    getDocSettings = function(path) return books[path] end,
})
local source -- the cover the book gives
local info = { getCoverImage = function() return source end }
local reader = { bookinfo = info, document = { file = "a.epub" }, doc_settings = books["a.epub"] }
local Reader = T.module("apps/reader/readerui", { instance = reader })
T.module("apps/filemanager/filemanager", { instance = { bookinfo = info } })
-- Real scaling, which the widgets' stand-in for pictures leaves out.
package.loaded["ui/renderimage"] = nil
local RenderImage = require("ui/renderimage")
local W, H, LIBRA_W, LIBRA_H = 316, 420, 1264, 1680
local sw, sh, rotation = LIBRA_W, LIBRA_H, 0
function k.screen.getWidth() return sw end
function k.screen.getHeight() return sh end
function k.screen.getRotationMode() return rotation end

local SleepScreen = require("ui/screensaver")
k.ui.manager.event_hook = require("ui/hook_container"):new()
T.patch("2-sleep-screen-crop")
local Crop = assert(package.loaded.fern_sleep_crop, "module published")
eq(Crop.mode(), "home", "a new install: Match Home")
eq(Crop.limit(), 12, "a new install: Home's limit of 12%")
check(not Crop.forced(reader.doc_settings), "a new install: no book is always cropped")
eq(Crop.fill(), "blur", "a new install: Blurred cover")
eq(Crop.shadow(), false, "a new install: no Cover shadow")
eq(Crop.blend() .. " " .. Crop.blur(), "10 100", "a new install: Blend sides 10%, Blur 100%")
for _, name in ipairs({ "fern_sleep_cover_crop", "library_grid_crop_tolerance", "fern_sleep_cover_fill", "fern_sleep_cover_shadow",
        "fern_sleep_cover_blend", "fern_sleep_cover_blur" }) do
    eq(prefs[name], nil, "reading the choices saves none: " .. name)
end

-- ── Pictures ────────────────────────────────────────────────────────────
-- A color cover from fn(x, y) → r, g, b.
local function paint(w, h, fn)
    local bb = BB.new(w, h, BB.TYPE_BBRGB32)
    local px = ffi.cast("uint8_t*", bb.data)
    for y = 0, h - 1 do
        for x = 0, w - 1 do
            local at = (y * w + x) * 4
            px[at], px[at + 1], px[at + 2] = fn(x, y)
            px[at + 3] = 255
        end
    end
    return bb
end
local function gray(w, h, level)
    local bb = BB.new(w, h, BB.TYPE_BB8)
    bb:fill(BB.Color8(level))
    return bb
end
-- The Sleep screen's picture for this cover.
local function asleep(bb, event)
    SleepScreen:cleanup()
    source = bb
    SleepScreen:setup(event)
    return SleepScreen.image
end
local function rgb(bb, x, y)
    local c = bb:getPixel(x, y):getColorRGB32()
    return c.r, c.g, c.b
end
-- One check: each of these pixels ({ x, y }) is the color wanted, give or take.
local function near(bb, spots, want, tolerance, message)
    if type(want) == "number" then want = { want, want, want } end
    for _, spot in ipairs(spots) do
        local got = { rgb(bb, spot[1], spot[2]) }
        for c = 1, 3 do
            if math.abs(got[c] - want[c]) > tolerance then
                return check(false, ("%s: at %d,%d channel %d is %d, not %.1f"):format(message, spot[1], spot[2], c, got[c], want[c]))
            end
        end
    end
    return check(#spots > 0, message)
end
local function same(a, b, message)
    return check(a:getWidth() == b:getWidth() and a:getHeight() == b:getHeight() and a:getType() == b:getType()
        and ffi.string(a.data, a.stride * a.h) == ffi.string(b.data, b.stride * b.h), message)
end
local function size(bb, w, h, message) return eq(bb:getWidth() .. " x " .. bb:getHeight(), w .. " x " .. h, message) end

-- What a w x h cover of gray 32 becomes: "crop", it fills the screen; "bars", it does not and White shows
-- around it; "stock", KOReader's own picture, untouched.
local function cover(case, w, h, expected, event, turned)
    case = ("%s (%d x %d)"):format(case, w, h)
    local result = assert(asleep(gray(w, h, 32), event), case .. ": no image")
    eq(result == source, expected == "stock", case .. ": KOReader's own picture")
    if expected ~= "stock" then
        local across, down = math.min(sw, sh), math.max(sw, sh)
        if turned then across, down = down, across end
        size(result, across, down, case .. ": the size of the screen")
        near(result, { { 0, 0 }, { across - 1, down - 1 } }, expected == "crop" and 32 or 255, 0, case .. ": its corners")
        near(result, { { across / 2, down / 2 } }, 32, 0, case .. ": the cover in its middle")
    end
    result:free()
end

-- ── Match Home, at the Libra Colour's size ──────────────────────────────
Crop.setFill("white")
cover("just under Home's limit", 1000, 1500, "crop")
cover("just over Home's limit", 1045, 1600, "bars")
prefs.library_grid_crop_tolerance = 14
cover("a higher limit", 1045, 1600, "crop")
sw, sh = W, H
cover("a higher limit, small screen", 261, 400, "crop")
prefs.library_grid_crop_tolerance = 0
cover("cropping off on Home", 250, 375, "bars")
local thin = asleep(gray(250, 332, 32)) -- less than a pixel from the screen's shape
near(thin, { { 0, 0 }, { W - 1, 0 } }, 255, 0, "cropping off on Home: not even a pixel is cropped")
near(thin, { { 0, 1 }, { W - 1, H - 1 } }, 32, 0, "cropping off on Home: the rest is the cover")
thin:free()
prefs.library_grid_crop_tolerance = -5
eq(Crop.limit(), 0, "a limit below 0% counts as 0%")
prefs.library_grid_crop_tolerance = 60
eq(Crop.limit(), 30, "a limit above 30% counts as 30%")
cover("a cover that would lose 40%", 312, 250, "bars")
prefs.library_grid_crop_tolerance = 12
sw, sh = H, W
cover("asleep in landscape: the Sleep screen is portrait", 250, 375, "crop")
sw, sh = W, H
cover("a square cover", 250, 250, "bars")
cover("a wide cover", 400, 261, "bars")
prefs.screensaver_rotate_auto_for_best_fit = true
cover("a wide cover, turned to fit", 375, 250, "crop", nil, true)
prefs.screensaver_rotate_auto_for_best_fit = false

-- ── Never, and Always crop this book ────────────────────────────────────
Crop.setMode("never")
cover("Never crop", 250, 375, "bars")
Crop.setForced(reader.doc_settings, true)
eq(Crop.mode(), "never", "Always crop this book leaves the general choice")
check(Crop.forced(books["a.epub"]), "Always crop this book is saved with the book")
cover("Always crop this book, open", 261, 400, "crop")
Reader.instance = nil
cover("Always crop this book, closed", 261, 400, "crop")
prefs.lastfile = "b.epub"
cover("another book", 261, 400, "bars")
prefs.lastfile, Reader.instance = "a.epub", reader
Crop.setForced(reader.doc_settings, false)
cover("Always crop this book, off again", 261, 400, "bars")

-- ── Always ──────────────────────────────────────────────────────────────
Crop.setMode("always")
cover("Always crop", 550, 225, "crop")
-- The part of the cover the screen shows is light, all around it is dark. The first two covers only lose
-- their edges: that part is copied, and owns its pixels after the full cover is released. The others are
-- scaled as well.
for _, case in ipairs({ { "exact size, wider", W + 20, H, W, H }, { "exact size, taller", W, H + 20, W, H },
        { "scaled, wide", 550, 225, 169, 225 }, { "scaled, tall", 225, 550, 225, 299 } }) do
    local name, w, h, kept_w, kept_h = unpack(case)
    local bb, spare = gray(w, h, 10), name:find("scaled") and 1 or 0
    bb:paintRect(floor((w - kept_w) / 2) - spare, floor((h - kept_h) / 2) - spare, kept_w + 2 * spare, kept_h + 2 * spare, BB.Color8(95))
    local image = asleep(bb)
    size(image, W, H, name .. ": fills the screen")
    near(image, { { 0, 0 }, { W - 1, 0 }, { 0, H - 1 }, { W - 1, H - 1 } }, 95, 0, name .. ": the center, to its corners")
    eq(bb:getAllocated(), 0, name .. ": the full cover's memory is released")
    eq(image:getAllocated(), 1, name .. ": the picture has memory of its own")
    image:free()
end

-- ── Not a book's cover: stock ───────────────────────────────────────────
cover("power off", 250, 375, "stock", "poweroff")
cover("restart", 250, 375, "stock", "reboot")
prefs.screensaver_type, prefs.screensaver_document_cover = "document_cover", "b.epub"
cover("a chosen cover as wallpaper", 250, 375, "stock")
prefs.screensaver_type = "cover"
Crop.setForced(reader.doc_settings, true)
reader.doc_settings:makeTrue("exclude_screensaver")
check(not asleep(nil), "a book kept off the Sleep screen: no cover")
eq(SleepScreen.screensaver_type, "random_image", "a book kept off the Sleep screen: stock's fallback")
reader.doc_settings:delSetting("exclude_screensaver")
check(not asleep(nil), "no cover: no image")
eq(SleepScreen.screensaver_type, "random_image", "no cover: stock's fallback")
eq(#warnings, 0, "no warning so far")
Crop.setForced(reader.doc_settings, false)

-- ── Around the cover ────────────────────────────────────────────────────
Crop.setMode("never")
local FILLS = { "black", "white", "color", "blur", "blurdim", "stretch", "mirror", "fadeblack", "fadewhite" }
eq(#Crop.FILLS, 11, "eleven fills")
eq(Crop.FILLS[10][1] .. " " .. Crop.FILLS[11][1], "ai aiwhole", "the last are the AI ones (tests/reading/ai-sides.lua)")
Crop.setBlend(0) -- the cover to its edges; Blend sides has its own part below
for number, fill in ipairs(FILLS) do eq((Crop.FILLS[number] or {})[1], fill, "fill " .. number .. " on offer") end

-- Both ways a cover leaves space, seen along the axis that has the bars: `gap` counts from the screen's edge
-- or the cover's, `along` runs beside the bar. The wide cover is the tall one turned, so both are held to the
-- same numbers. The cover is `box` pixels on the screen, with `bar` on each side.
local LENGTH, BREADTH = 200, 400
for _, case in ipairs({
    { name = "side bars", bar = 53, box = 210, screen = W, beside = H, x = true },
    { name = "bars above and below", bar = 131, box = 158, screen = H, beside = W },
}) do
    local bar, box, beside, last = case.bar, case.box, case.beside, case.screen - 1
    local function make(fn)
        if case.x then return paint(LENGTH, BREADTH, fn) end
        return paint(BREADTH, LENGTH, function(x, y) return fn(y, x) end)
    end
    local function at(gap, along) if case.x then return { gap, along } end return { along, gap } end
    -- Checks the same distance from the edge on the first side and on the last, each with its color.
    local function sides(image, gap, along, first, second, tolerance, message)
        near(image, { at(gap, along) }, first, tolerance, message .. ", first side")
        near(image, { at(last - gap, along) }, second, tolerance, message .. ", last side")
    end
    local function bars(image)
        local spots = {}
        for along = 0, beside - 1, 13 do
            for gap = 0, bar - 1 do spots[#spots + 1], spots[#spots + 2] = at(gap, along), at(last - gap, along) end
        end
        return spots
    end
    local function named(what) return case.name .. ", " .. what end
    -- The two outermost pixels have colors of their own, then come stripes of 15 pixels. The two sides
    -- differ, and everything changes halfway along.
    local function pattern(gap, along)
        local half = along < BREADTH / 2 and 0 or 60
        if gap < 2 then return 10, 190, 30 + half end
        if gap >= LENGTH - 2 then return 180, 20, 90 + half end
        if floor(gap / 15) % 2 == 1 then return 180, 100 + half, 110 end
        return 60, 100 + half, 200
    end

    -- With every fill, with and without a shadow, the cover itself is what KOReader's scaling gives.
    local original = make(pattern)
    local scaled = RenderImage:scaleBlitBuffer(original, case.x and box or W, case.x and H or box, false)
    for _, fill in ipairs(FILLS) do
        for _, shadow in ipairs({ false, true }) do
            Crop.setFill(fill)
            Crop.setShadow(shadow)
            local what = named(fill .. (shadow and " with a shadow" or ""))
            local image = asleep(original:copy())
            size(image, W, H, what .. ": the size of the screen")
            local shown, corner = BB.new(scaled:getWidth(), scaled:getHeight(), BB.TYPE_BBRGB32), at(bar, 0)
            shown:blitFrom(image, 0, 0, corner[1], corner[2], scaled:getWidth(), scaled:getHeight())
            same(shown, scaled, what .. ": the cover, to its edges")
            shown:free()
            image:free()
        end
    end
    scaled:free()
    Crop.setShadow(false)

    for fill, level in pairs({ black = 0, white = 255 }) do
        Crop.setFill(fill)
        local image = asleep(original:copy())
        near(image, bars(image), level, 0, named(fill) .. ": both bars")
        image:free()
    end

    -- Cover color: 3% of 200 is 6 pixels. What lies beyond must not count.
    Crop.setFill("color")
    local image = asleep(make(function(gap, along)
        if gap < 6 then return along < BREADTH / 2 and 40 or 80, 100, gap < 3 and 0 or 50 end
        if gap >= LENGTH - 6 then return 200, 10, 60 end
        return 255, 255, 255
    end))
    for _, along in ipairs({ 0, 175, beside - 1 }) do
        for _, gap in ipairs({ 0, bar - 1 }) do
            sides(image, gap, along, { 60, 100, 25 }, { 200, 10, 60 }, 1, named("Cover color"))
        end
    end
    image:free()

    -- Stretched edges: beyond the blur's reach (10 pixels) from the cover, and from the change halfway along,
    -- the outermost pixels are exact.
    Crop.setFill("stretch")
    image = asleep(original:copy())
    for share, more in pairs({ [0.25] = 0, [0.75] = 60 }) do
        sides(image, 0, floor(beside * share), { 10, 190, 30 + more }, { 180, 20, 90 + more }, 1, named("Stretched edges"))
    end
    image:free()

    -- Mirrored edges, darkened to 85%: the middle of a stripe lies as far outside the cover as it does inside.
    -- The blur's standard deviation is 2.5 pixels and a stripe is 12 or 16 wide, so the middle keeps its color
    -- but for about 2% of its neighbors: up to 3 of the 102 levels between them.
    Crop.setFill("mirror")
    image = asleep(original:copy())
    local function reflected(pixel) return bar - 1 - floor(pixel * box / LENGTH) end
    near(image, { at(reflected(22.5), floor(beside / 4)) }, { 153, 85, 93.5 }, 4, named("Mirrored edges, first side"))
    near(image, { at(last - reflected(42.5), floor(beside / 4)) }, { 51, 85, 170 }, 4, named("Mirrored edges, last side"))
    image:free()

    -- Both ends of each fade, and its middle.
    for fill, wants in pairs({ fadeblack = { 0, { 45, 70, 30 } }, fadewhite = { 255, { 172.5, 197.5, 157.5 } } }) do
        Crop.setFill(fill)
        image = asleep(make(function() return 90, 140, 60 end))
        sides(image, 0, 200, wants[1], wants[1], 2, named(fill) .. " at the screen's edge")
        sides(image, (bar - 1) / 2, 200, wants[2], wants[2], 2, named(fill) .. " halfway")
        sides(image, bar - 1, 200, { 90, 140, 60 }, { 90, 140, 60 }, 2, named(fill) .. " at the cover")
        image:free()
    end

    -- Blurred cover: fine stripes of 40 and 200 become one even tone near their mean, neither black nor
    -- stripes. Blurred, dimmed keeps 55% of it.
    for fill, light in pairs({ blur = 1, blurdim = 0.55 }) do
        Crop.setFill(fill)
        image = asleep(make(function(_, along)
            local value = floor(along / 2) % 2 == 0 and 40 or 200
            return value, value, value
        end))
        local low, high = 255, 0
        for gap = 0, bar - 1, 6 do
            for along = 100, 130 do
                for _, spot in ipairs({ at(gap, along), at(last - gap, along) }) do
                    local value = rgb(image, spot[1], spot[2])
                    low, high = math.min(low, value), math.max(high, value)
                end
            end
        end
        check(low > 80 * light and high < 160 * light, named(fill) .. ": an even tone, got " .. low .. " to " .. high)
        image:free()
        -- It is the enlarged cover, not one flat color: its colors still change along the bar and across the screen.
        image = asleep(make(function(gap, along) return along < BREADTH / 2 and 40 or 200, gap < LENGTH / 2 and 60 or 160, 0 end))
        for _, spot in ipairs({ { 25, 40 }, { beside - 25, 200 } }) do
            sides(image, 0, spot[1], { spot[2] * light, 60 * light, 0 }, { spot[2] * light, 160 * light, 0 }, 2, named(fill) .. ": the cover's colors")
        end
        image:free()
        -- Light letters in the middle do not turn the bars paler than the cover's own edge beside them.
        image = asleep(make(function(gap)
            local value = (gap < 60 or gap >= LENGTH - 60) and 40 or 230
            return value, value, value
        end))
        local plain = { 40 * light, 40 * light, 40 * light }
        sides(image, bar - 1, 200, plain, plain, 6, named(fill) .. ": the color of the cover's edge beside it")
        for gap = 0, bar - 1, 8 do
            local first, second = rgb(image, unpack(at(gap, 200))), rgb(image, unpack(at(last - gap, 200)))
            check(math.max(first, second) <= (40 + 0.2 * 190) * light + 2, named(fill) .. ": not paler than the cover further out")
        end
        image:free()
    end

    -- Cover shadow: invisible on Black, clear on White, and soft.
    Crop.setShadow(true)
    Crop.setFill("black")
    image = asleep(original:copy())
    near(image, bars(image), 0, 0, named("a shadow on Black: both bars stay black"))
    image:free()
    Crop.setFill("white")
    -- `scale`: how much finer the Libra Colour's screen is than the one in use.
    local function shadow(scale, width, what)
        local screen, middle, ends = case.screen * 4 / scale, 800 / scale, {}
        for side = 1, 2 do
            local before, smooth = 255, true
            for gap = width - 100 / scale, width - 1 do
                local spot = at(side == 1 and gap or screen - 1 - gap, middle)
                local value = rgb(image, spot[1], spot[2])
                if gap == width - 100 / scale then check(value >= 253, what .. ": none far from the cover, got " .. value) end
                -- At most 5 levels a pixel on the Libra Colour, so up to 20 where a pixel is four of its own.
                smooth = smooth and value <= before and before - value <= 5 * scale
                before = value
            end
            check(smooth, what .. ": it deepens smoothly toward the cover")
            -- On the small screen the last pixel's middle lies farther from the cover.
            check(before < (scale == 1 and 200 or 205), what .. ": clear beside the cover, got " .. before)
            ends[side] = before
        end
        if case.x then eq(ends[1], ends[2], what .. ": alike on both sides")
        else check(ends[2] < ends[1] - 10, what .. ": it falls downward, darker below than above") end
        near(image, { at(0, middle), at(screen - 1, middle) }, 255, 0, what .. ": White at the screen's edges")
    end
    image = asleep(original:copy())
    shadow(4, bar, named("shadow on White"))
    image:free()
    sw, sh = LIBRA_W, LIBRA_H
    image = asleep(gray(case.x and 800 or 1600, case.x and 1600 or 800, 32))
    size(image, 1264, 1680, "the Libra Colour's screen")
    shadow(1, case.x and 212 or 524, named("shadow on White, the Libra Colour's screen"))
    image:free()
    sw, sh = W, H
    original:free()
    Crop.setShadow(false)
end

-- ── Blend sides ─────────────────────────────────────────────────────────
-- A cover of one dark tone between fills that are lighter: over the chosen share of the cover it goes from the
-- fill to the cover, without a jump. Hard fills, and a cover with its shadow, keep the cover to its edges.
for _, turned in ipairs{ false, true } do
    local name, bar, box, last = turned and "bars above and below" or "side bars", turned and 131 or 53, turned and 158 or 210, turned and H - 1 or W - 1
    local function make() return turned and gray(400, 200, 60) or gray(200, 400, 60) end
    local function line(image, gap) if turned then return (rgb(image, 150, gap)) end return (rgb(image, gap, 200)) end
    Crop.setFill("fadewhite")
    for _, share in ipairs{ 5, 10, 20 } do
        Crop.setBlend(share)
        local image, depth, before = asleep(make()), floor(box * share / 100 + 0.5), 255
        eq(line(image, bar + depth), 60, name .. ", " .. share .. "%: the cover inside the blend")
        eq(line(image, last - bar - depth), 60, name .. ", " .. share .. "%: on the last side too")
        local even = true
        for gap = 0, bar + depth do
            local value = line(image, gap)
            even = even and value <= before + 1 and before - value < 12
            before = value
        end
        check(even, name .. ", " .. share .. "%: no jump from the screen's edge to the cover")
        image:free()
    end
    -- At the seam only the fill shows: a cover with a light rim loses it there, and keeps it without the blend.
    local function rim()
        local bb = make()
        if turned then bb:paintRect(0, 0, 400, 1, BB.Color8(250)) else bb:paintRect(0, 0, 1, 400, BB.Color8(250)) end
        return bb
    end
    Crop.setFill("mirror")
    local image = asleep(rim())
    local seam = line(image, bar)
    check(seam < 150, name .. ": the seam is the fill's, softer than the rim: " .. seam)
    image:free()
    for what, set in pairs{ ["0%"] = function() Crop.setBlend(0) end, ["Cover shadow"] = function() Crop.setBlend(20); Crop.setShadow(true) end,
            ["a hard fill"] = function() Crop.setBlend(20); Crop.setFill("black") end } do
        Crop.setFill("mirror")
        set()
        image = asleep(rim())
        check(line(image, bar) > 150, name .. ", " .. what .. ": the cover to its edges")
        image:free()
        eq(Crop.canBlend(), what == "0%", name .. ", " .. what .. ": whether Blend sides applies")
        Crop.setShadow(false)
    end
end
Crop.setBlend(400)
eq(Crop.blend(), 20, "no more than 20%")
Crop.setBlend(-3)
eq(Crop.blend(), 0, "no less than 0%")

-- ── Blur ────────────────────────────────────────────────────────────────
-- How far a hard change along the cover's edge spreads in the fill grows with the percentage.
Crop.setFill("stretch")
local spreads = {}
for _, value in ipairs{ 100, 200, 300 } do
    Crop.setBlur(value)
    local bb = gray(200, 400, 40)
    bb:paintRect(0, 200, 200, 200, BB.Color8(200))
    local image, soft = asleep(bb), 0
    for y = 0, H - 1 do
        local level = rgb(image, 5, y)
        if level > 48 and level < 192 then soft = soft + 1 end
    end
    spreads[#spreads + 1] = soft
    image:free()
end
check(math.abs(spreads[2] / spreads[1] - 2) < 0.5 and math.abs(spreads[3] / spreads[1] - 3) < 0.7,
    "twice and three times as soft: " .. table.concat(spreads, ", "))
Crop.setBlur(900)
eq(Crop.blur(), 300, "no more than 300%")
Crop.setBlur(20)
eq(Crop.blur(), 100, "no less than 100%")
for fill, soft in pairs{ black = false, white = false, color = false, blur = true, blurdim = true, stretch = true, mirror = true, fadeblack = true, fadewhite = true } do
    Crop.setFill(fill)
    eq(tostring(Crop.canBlur()) .. " " .. tostring(Crop.canBlend()), tostring(soft) .. " " .. tostring(soft), fill .. ": whether the sliders apply")
end

-- The softest fill and the sharpest on the Libra Colour's screen are the same pictures, four times as fine.
for _, fill in ipairs({ "blur", "mirror" }) do
    Crop.setFill(fill)
    local function make()
        local bb = gray(200, 400, 40)
        for y = 0, 399, 50 do bb:paintRect(y / 4, y, 100, 25, BB.Color8(210)) end
        return bb
    end
    local small = asleep(make())
    sw, sh = LIBRA_W, LIBRA_H
    local large, worst = asleep(make()), 0
    sw, sh = W, H
    for y = 2, H - 3, 9 do
        for x = 2, 50, 3 do
            for _, place in ipairs({ x, W - 1 - x }) do
                worst = math.max(worst, math.abs(rgb(small, place, y) - (rgb(large, place * 4 + 1, y * 4 + 1) + rgb(large, place * 4 + 2, y * 4 + 2)) / 2))
            end
        end
    end
    check(worst <= 4, fill .. ": the Libra Colour's screen shows the same picture, up to " .. worst .. " levels apart")
    small:free()
    large:free()
end

-- Black is what KOReader itself shows, pixel for pixel: its own widget for the picture, on its black background.
package.loaded["ui/widget/imagewidget"] = nil
local ImageWidget = require("ui/widget/imagewidget")
local function speckle(x, y) return (x * 7) % 256, (y * 5) % 256, (x + y) % 256 end
Crop.setFill("black")
for _, shape in ipairs({ { 250, 400 }, { 261, 400 }, { 175, 275 }, { 400, 261 } }) do
    local original, today = paint(shape[1], shape[2], speckle), BB.new(W, H, BB.TYPE_BBRGB32)
    today:paintRect(0, 0, W, H, BB.COLOR_BLACK)
    ImageWidget:new{ image = original, image_disposable = true, width = W, height = H, scale_factor = 0 }:paintTo(today, 0, 0)
    local image = asleep(paint(shape[1], shape[2], speckle))
    same(image, today, ("Black is KOReader's own picture at %d x %d"):format(shape[1], shape[2]))
    image:free()
    today:free()
end

-- A cover that fills the screen, cropped or by KOReader's own stretching, is the same for every fill and shadow.
local original, narrow = paint(250, 375, speckle), paint(250, 400, speckle)
local want = RenderImage:scaleBlitBuffer(original:viewport(0, 21, 250, 332), W, H, false)
for _, fill in ipairs(FILLS) do
    for _, shadow in ipairs({ false, true }) do
        local what = fill .. (shadow and " with a shadow" or "")
        Crop.setFill(fill)
        Crop.setShadow(shadow)
        Crop.setMode("home")
        local image = asleep(original:copy())
        same(image, want, what .. ": a cropped cover is the same")
        image:free()
        Crop.setMode("never")
        Crop.setFill(fill)
        Crop.setShadow(shadow)
        eq(Crop.mode(), "never", what .. ": choosing it keeps the cropping choice")
        cover(what .. ": the screen's own shape", 158, 210, "stock")
        prefs.screensaver_stretch_images = true
        cover(what .. ": stretched to the screen", 250, 400, "stock")
        prefs.screensaver_stretch_limit_percentage = 8
        check(asleep(narrow:copy()) ~= source, what .. ": past KOReader's stretch limit the fill shows")
        SleepScreen.image:free()
        prefs.screensaver_stretch_limit_percentage = 18
        cover(what .. ": within KOReader's stretch limit", 250, 400, "stock")
        prefs.screensaver_stretch_images, prefs.screensaver_stretch_limit_percentage = false, nil
        cover(what .. ": power off", 250, 400, "stock", "poweroff")
    end
end
want:free()
original:free()
narrow:free()
eq(prefs.screensaver_img_background, "black", "KOReader's own fill setting is never written")
prefs.fern_sleep_cover_fill = "unknown"
eq(Crop.fill(), "blur", "an unknown fill: Blurred cover")
Crop.setFill("another")
eq(prefs.fern_sleep_cover_fill, "unknown", "an unknown fill is not saved")

-- ── Orientation and rotation ────────────────────────────────────────────
Crop.setFill("stretch")
Crop.setShadow(true)
local upright = asleep(paint(150, 250, speckle))
sw, sh = H, W
local sideways = asleep(paint(150, 250, speckle))
sw, sh = W, H
same(upright, sideways, "the Sleep screen is composed in portrait from either orientation")
upright:free()
sideways:free()
prefs.screensaver_rotate_auto_for_best_fit = true
Crop.setShadow(false)
Crop.setFill("white")
local turned = asleep(gray(250, 250, 5))
size(turned, H, W, "KOReader turns this picture itself")
near(turned, { { 0, 150 }, { 51, 150 }, { 368, 150 }, { 419, 150 } }, 255, 0, "a turned picture: White on both sides")
near(turned, { { 52, 0 }, { 52, 315 }, { 367, 0 }, { 367, 315 } }, 5, 0, "a turned picture: the cover between them")
turned:free()
-- KOReader tests its stretch limit on the turned cover, and so does the fill.
prefs.screensaver_stretch_images, prefs.screensaver_stretch_limit_percentage = true, 40
cover("34% from the screen's shape once turned, 50% before", 500, 250, "stock")
prefs.screensaver_stretch_limit_percentage = 19
cover("21% from the screen's shape once turned, 17% before", 275, 250, "bars", nil, true)
prefs.screensaver_stretch_images, prefs.screensaver_stretch_limit_percentage = false, nil
prefs.screensaver_rotate_auto_for_best_fit = false

-- ── The preview: the same picture, composed small ───────────────────────
source = gray(250, 400, 5)
local picked = Crop.source()
eq(picked, source, "the preview takes the cover KOReader picks for sleep")
local small = Crop.picture(picked, 109, 145)
size(small, 109, 145, "the preview's own size")
near(small, { { 0, 75 }, { 108, 75 } }, 255, 0, "a preview: its fill")
near(small, { { 54, 75 } }, 5, 0, "a preview: its cover")
small:free()
local full, real = Crop.picture(picked, W, H), asleep(picked:copy())
same(full, real, "a preview of the whole screen is the Sleep screen's picture")
full:free()
real:free()
Crop.setMode("always")
small = Crop.picture(picked, 109, 145)
near(small, { { 0, 75 }, { 108, 75 } }, 5, 0, "a cropped preview")
small:free()
Crop.setMode("never")
picked:free()
source = gray(158, 210, 7)
small = Crop.picture(source, 109, 145)
size(small, 109, 145, "a cover of the screen's own shape: the preview's size")
check(small ~= source, "a cover of the screen's own shape: the preview is a new picture")
near(small, { { 0, 0 }, { 108, 144 } }, 7, 0, "a cover of the screen's own shape")
small:free()
source:free()
-- KOReader's turn: for a wide cover in both directions, and for any cover on a screen that is upside down.
prefs.screensaver_rotate_auto_for_best_fit = true
source = paint(400, 250, function(x) return x < 200 and 200 or 20, 0, 0 end)
Crop.setMode("always")
for _, case in ipairs({ { false, 0, 90 }, { true, 0, -90 }, { false, 3, 270 } }) do
    local what = ("a wide cover turned by %d degrees"):format(case[3])
    prefs.imageviewer_rotation_landscape_invert, rotation = case[1], case[2]
    small = Crop.picture(source, 109, 145)
    size(small, 109, 145, what)
    local wide = RenderImage:scaleBlitBuffer(source, 145, 109, false)
    local expected = wide:rotatedCopy(case[3])
    local left = case[3] == 90 and 142 or 3 -- the end where the cover's left half comes to lie
    eq(rgb(expected, 50, left), 200, what .. ": KOReader's own turn")
    near(small, { { 50, left } }, { 200, 0, 0 }, 0, what .. ": its left half")
    near(small, { { 50, 145 - left } }, { 20, 0, 0 }, 0, what .. ": its right half")
    small:free()
    wide:free()
    expected:free()
end
prefs.screensaver_rotate_auto_for_best_fit, rotation = false, 0
Crop.setMode("never")
source:free()
-- Hidden covers and other Sleep screen types have no preview.
source = gray(25, 40, 1)
reader.doc_settings:makeTrue("exclude_screensaver")
local none, why = Crop.source()
eq(none, nil, "a book kept off the Sleep screen: no preview")
eq(why, "none", "a book kept off the Sleep screen: no cover to show")
reader.doc_settings:delSetting("exclude_screensaver")
prefs.screensaver_type = "random_image"
none, why = Crop.source()
eq(none, nil, "another Sleep screen type: no preview")
eq(why, "off", "another Sleep screen type: not a book cover")
prefs.screensaver_type = "cover"
source:free()

-- ── Memory and errors ───────────────────────────────────────────────────
-- Counts what is allocated and released, also when making the picture fails anywhere.
collectgarbage("stop")
local allocated, released, live, gone, twice, budget = 0, 0, {}, {}, 0, nil
local newBitmap, free, plain = BB.new, gray(1, 1, 0).free, paint(75, 120, function() return 90, 90, 90 end)
local function key(pointer) return tostring(ffi.cast("void*", pointer)) end
local system = T.upvalue(free, "C")
T.upvalue(free, "C", setmetatable({ free = function(pointer)
    local name = key(pointer)
    if gone[name] then twice = twice + 1 return end
    if live[name] then live[name], gone[name], released = nil, true, released + 1 end
    system.free(pointer)
end }, { __index = system }))
function BB.new(w, h, kind, data, ...)
    if not data and budget then
        budget = budget - 1
        if budget < 0 then error("out of memory") end
    end
    local bb = newBitmap(w, h, kind, data, ...)
    if not data then
        local name = key(bb.data)
        live[name], gone[name], allocated = true, nil, allocated + 1
    end
    return bb
end
sw, sh = 79, 105 -- how many bitmaps are made does not depend on the screen
local function flat() -- made with BB.new, so that it is counted
    local bb = BB.new(75, 120, BB.TYPE_BBRGB32)
    bb:blitFrom(plain)
    return bb
end
Crop.setShadow(true)
for _, fill in ipairs(FILLS) do
    Crop.setFill(fill)
    local image = asleep(flat())
    eq(allocated - released, 1, fill .. ": only the picture is left")
    image:free()
    local bb = flat()
    local again = Crop.picture(bb, 109, 145)
    eq(allocated - released, 2, fill .. ": the preview leaves the cover alone")
    again:free()
    bb:free()
    -- Fail at each allocation in turn: KOReader's own picture, one warning, nothing left behind.
    local tries, failed = 0, nil
    repeat
        local own = flat()
        warnings, budget = {}, tries
        image = asleep(own)
        budget, failed = nil, image == own
        eq(#warnings, failed and 1 or 0, fill .. ": one warning per failure")
        eq(allocated - released, 1, fill .. ": nothing leaks when making the picture fails")
        image:free()
        tries = tries + 1
    until not failed or tries > 50
    check(not failed, fill .. ": the picture is made once nothing fails")
    check(tries > 2, fill .. ": the failures came up")
    collectgarbage("collect")
    collectgarbage("stop")
end
eq(released, allocated, "every bitmap is freed")
eq(next(live), nil, "no bitmap is left")
eq(twice, 0, "none is freed twice")
BB.new = newBitmap
T.upvalue(free, "C", system)
collectgarbage("restart")
sw, sh = W, H
Crop.setShadow(false)

-- ── A failing scaler ────────────────────────────────────────────────────
-- Stock turns its stretch setting off when the reader never chose; a failure leaves either choice alone.
RenderImage.scaleBlitBuffer = function() error("scale failed") end
for _, stretch in ipairs({ false, true }) do
    local what = "scaling failed, stretching " .. (stretch and "on" or "off")
    if stretch then
        prefs.screensaver_stretch_images, prefs.screensaver_stretch_limit_percentage = true, 8
    end
    warnings = {}
    Crop.setMode("home")
    cover(what .. ", cropped", 250, 375, "stock")
    eq(#warnings, 1, what .. ": one warning for the cropped cover")
    cover(what .. ", with a fill", 250, 400, "stock")
    eq(#warnings, 2, what .. ": one more for the cover with a fill")
    eq(prefs.screensaver_stretch_images, stretch, what .. ": the setting stays")
end
T.finish()
