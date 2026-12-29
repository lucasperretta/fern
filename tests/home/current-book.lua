-- run-host:
-- covers: patches/2-fern-home-progress.lua patches/FernCurrentBook.lua patches/KoboTheme.lua
-- covers: patches/storyteller-home/StorytellerHomeTile.lua
-- covers: patches/FernRoundedCorners.lua patches/FernHardcover.lua
-- tier: everyday
-- Show current book, pixel by pixel: the card in the main shade of its cover, the cover at its right, the title,
-- author and listening time in inks that can be read on it, in color, in gray and in Night mode. Stock paints
-- the pixels; a character is 0.56 of the font size wide. No file is read while the card is painted.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local scale, color = 1264 / 600, true
local k = T.koreader({ scale = function(n) return math.ceil(n * scale) end, settings = { use_xtext = false } })
local screen, settings = k.screen, k.settings
screen.isColorEnabled = function() return color end
local BB = require("ffi/blitbuffer")
local TITLE_FACE = "noto/NotoSerif-BoldItalic.ttf"

local function unexpected() error("a book is read during a paint") end
T.module("bookinfomanager", { getBookInfo = unexpected })
T.module("ui/widget/booklist", { getBookInfo = unexpected })
package.loaded.kobo_book_info = { get = unexpected, cached = unexpected }
T.module("kobo_reader_chrome", { homePath = function() return "/library" end })
T.use("registry")
local scales = 0
T.module("ui/renderimage", { renderImageFile = unexpected, scaleBlitBuffer = function(_, source, w, h, dispose)
    check(dispose == false, "the cover stays with Cover browser")
    scales = scales + 1
    if source:getWidth() == w and source:getHeight() == h then return source end
    return source:scale(w, h)
end })
local text
local function characters(s) return select(2, s:gsub("[^\128-\191]", "")) end
T.module("ui/font", {
    getFace = function(_, name, n)
        local size = screen:scaleBySize(n)
        return { name = name, size = size, ftsize = { getHeightAndAscender = function() return 1.36 * size, size end } }
    end,
    getAdjustedFace = function(_, face, bold) return face, bold end,
})
T.module("ui/rendertext", {
    sizeUtf8Text = function(_, _, _, face, s) return { x = characters(s) * face.size * 0.56 } end,
    truncateTextByWidth = function(_, s, face, width)
        local left = math.max(0, math.floor(width / (face.size * 0.56)) - 1)
        for i in s:gmatch("()[^\128-\191]") do
            if left == 0 then return s:sub(1, i - 1) .. "…" end
            left = left - 1
        end
        return s
    end,
    getGlyph = function() return { t = 11 } end,
    renderUtf8Text = function(_, target, x, y, face, value, _, _, ink, width)
        if value == "37%" then return check(target:getType() == BB.TYPE_BB8 and x > 0 and y < target:getHeight(), "the ribbon's label is a mask") end
        target:paintRect(x, y - 2, 2, 2, ink)
        text[#text + 1] = { x = x, y = y, value = value, ink = ink.a, w = width, face = face }
    end,
})
for _, name in ipairs({ "ui/widget/iconwidget", "ui/widget/imagewidget" }) do T.module(name, {}) end
local Theme = T.module("kobo_theme", dofile(T.repo .. "/patches/KoboTheme.lua"))
local Progress = T.patch("2-fern-home-progress")
local Current = dofile(T.repo .. "/patches/FernCurrentBook.lua")

local bounds, ribbon, ribbons, front -- where the cover is, the ribbon, how often it was asked for, Hardcover's cover
local paintCurrentBook = Progress.paintCurrentBook
function Progress.paintCurrentBook(item, bb, cover)
    ribbons, bounds = ribbons + 1, cover
    if item.menu._fern_hardcover then
        check(front and front.done and cover.x == front.x and cover.y == front.y and cover.w == front.w and cover.h == front.h,
            "the ribbon is on the front of the book, after its binding")
    end
    ribbon = paintCurrentBook(item, bb, cover)
end

local function artwork(w, h, r, g, b) -- one color, white along the top and black along the foot
    local image = BB.new(w, h, BB.TYPE_BBRGB32)
    image:paintRectRGB32(0, 0, w, h, BB.ColorRGB32(r, g, b, 255))
    image:paintRect(0, 0, w, 10, BB.COLOR_WHITE)
    image:paintRect(0, h - 10, w, 10, BB.COLOR_BLACK)
    return image
end
local source = artwork(320, 480, 24, 60, 90)
local art = { _bb = source }
local frame = { art }
local underline, range = { { frame }, dimen = {} }, {}
local item = { underline, _underline_container = underline, dimen = range, width = 1160, height = 402,
    menu = { name = "filemanager", path = "/library", display_mode_type = "mosaic", _do_cover_images = true },
    entry = { is_file = true, text = "file.epub", storyteller_sort = { title = "Test book", author = "Writer" } },
    _fern_progress = { part = 0.37 } }
local X, Y = 52, 160

-- Paints the card and checks what holds for every card. Texts have to be where they are in `layout`, another
-- card's texts. Returns the shade of the card, and brightnesses around the card and the cover.
local function draw(where, layout)
    local w, h, night = item.width, item.height, screen.night_mode
    local bb = BB.new(w + X + 40, h + Y + 40, color and BB.TYPE_BBRGB32 or BB.TYPE_BB8)
    bb:fill(BB.Color8(116))
    ribbons, bounds, ribbon, text = 0, nil, nil, {}
    check(Current.paint(item, bb, X, Y) and item._fern_current_painted, where .. ": painted")
    local b = bounds
    check(ribbons == 1 and frame.dimen.x == b.x and frame.dimen.y == b.y, where .. ": the frame is where the cover is")
    check(item.dimen == range and range.x == X and range.y == Y and range.w == w and range.h == h
        and underline.dimen.x == X and underline.dimen.y == Y and underline.dimen.w == w and underline.dimen.h == h, where .. ": a tap finds the whole card")
    check(b.x > X + w / 2 and b.x + b.w <= X + w and b.y >= Y and b.y + b.h <= Y + h, where .. ": the cover is in the right half")
    local source_w, source_h = art._bb:getWidth(), art._bb:getHeight()
    check(math.abs(b.w * source_h - b.h * source_w) <= math.max(source_w, source_h), where .. ": the cover keeps its shape")
    check(bb:getPixel(X + w + 35, Y + math.floor(h / 2)):getR() == 116, where .. ": nothing beside the card")
    check((item.menu._fern_hardcover or bb:getPixel(b.x, b.y):getR() == (night and 0 or 255))
        and bb:getPixel(b.x + b.w - 1, b.y + b.h - 1):getR() == (night and 255 or 0),
        where .. ": the whole cover shows, from its first row to its last")
    local function shown(x, y) -- as the eye sees it: Night mode inverts the screen
        local pixel = bb:getPixel(x, y)
        local rgb = { pixel:getR(), pixel:getG(), pixel:getB() }
        for i = 1, night and 3 or 0 do rgb[i] = 255 - rgb[i] end
        return rgb
    end
    local card = shown(X + 3, Y + math.floor(h / 2))
    local ink = night and 255 - text[1].ink or text[1].ink
    check(text[1].value == "Continue reading" and text[1].x > (layout or text)[2].x, where .. ": Continue reading, set in from the title")
    check(not layout or #layout == #text, where .. ": as many lines")
    local last = Y
    for i, line in ipairs(text) do
        local at = layout and layout[i] or line
        check(at.x >= X and at.x + line.w < b.x and at.y > last and at.y < Y + h, where .. ": inside the card, below the line before: " .. line.value)
        check(at.value == line.value and at.w == line.w and at.face.name == line.face.name, where .. ": the same line: " .. line.value)
        line.rgb = shown(at.x, at.y - 2)
        check(Theme.contrast(card, line.rgb) >= (line.face.name == TITLE_FACE and 6 or 5), where .. ": can be read: " .. line.value)
        last = at.y
    end
    if item.entry._fern_audio_time_left then
        local author, time = text[#text - 1], text[#text]
        eq(table.concat(time.rgb, ","), table.concat(author.rgb, ","), where .. ": the time has the author's color")
        local lines, dots = layout or text, 0
        local author_at, time_at = lines[#lines - 1], lines[#lines]
        for row = math.max(author_at.y + 1, time_at.y - 32), time_at.y + 2 do
            for column = author_at.x, time_at.x - 1 do
                local pixel = shown(column, row)
                if pixel[1] == author.rgb[1] and pixel[2] == author.rgb[2] and pixel[3] == author.rgb[3] then dots = dots + 1 end
            end
        end
        check(dots >= 10, where .. ": the headphones, too")
    end
    if ribbon then
        check(ribbon.y == b.y and ribbon.x + ribbon.w == b.x + b.w and ribbon.x >= b.x and ribbon.y + ribbon.h <= b.y + b.h, where .. ": the ribbon hangs at the cover's top right")
        local paper = bb:getPixel(ribbon.x + math.floor(ribbon.w / 2), ribbon.y + math.floor(ribbon.h * 0.64)):getR()
        check(night and paper < 40 or not night and paper > 215, where .. ": in its light paper")
    end
    local function red(x, y) return bb:getPixel(x, y):getR() end
    local middle, foot, half = b.y + math.floor(b.h / 2), b.y + b.h, b.x + math.floor(b.w / 2)
    local function luma(x, y) return Theme.luma(shown(x, y)) end
    local around = { card_near = red(X - 2, Y + math.floor(h / 2)), card_far = red(X - 12, Y + math.floor(h / 2)),
        cover_near = red(b.x - 3, middle), cover_far = red(b.x - 10, middle),
        spine = luma(b.x - 1, middle), spine_shadow = luma(b.x - 3, middle),
        foot = luma(half, foot), foot_shadow = luma(half, foot + 1), corner = luma(b.x + b.w - 1, foot) }
    if w == 1160 and h == 402 and #text == 3 and text[2].value == "Test book" then
        local left, top = X + 61, Y + 145
        local rule = math.floor(card[1] + 0.58 * (ink - card[1]) + 0.5)
        check(red(left, top) == rule and red(left + 109, top + 2) == rule and red(left - 1, top) == card[1]
            and red(left + 110, top) == card[1] and red(left, top - 1) == card[1] and red(left, top + 3) == card[1], where .. ": a rule of 110 × 3 under Continue reading")
    end
    bb:free()
    return card, around
end
local function values()
    local list = {}
    for i, line in ipairs(text) do list[i] = line.value end
    return table.concat(list, " / ")
end

for _, on in ipairs{ false, true } do -- The card of the design, with and without Reading progress.
    settings[Progress.SETTING] = on
    local where = on and "with Reading progress" or "without Reading progress"
    local card, around = draw(where)
    eq(table.concat(card, " "), "24 60 90", where .. ": the card has the cover's main shade")
    eq(values(), "Continue reading / Test book / Writer", where .. ": its three lines")
    check(text[2].face.name == TITLE_FACE and text[2].x == X + 61 and text[2].face.size == 81, where .. ": the title in a bold italic serif, 81 px")
    check(text[3].face.size == 41 and text[1].face.size == 32 and text[1].y == Y + 104, where .. ": the author 41 px, Continue reading 32")
    check(bounds.y == Y + 36 and bounds.h == 330, where .. ": the cover 330 high")
    local luma = Theme.luma(card)
    eq(text[3].ink, math.floor(luma + 0.70 * (text[1].ink - luma) + 0.5), where .. ": the author in a softer ink")
    check(around.card_near < around.card_far and around.card_far < 116, where .. ": the card has a soft shadow")
    check(around.cover_near < around.cover_far and around.cover_far < card[1], where .. ": so has the cover")
    check(card[1] - around.cover_near <= 3, where .. ": a light one, also beside the cover")
    check(around.spine > around.spine_shadow + 15 and around.foot > around.foot_shadow + 15 and around.corner > around.foot, where .. ": a fine edge sets a dark cover off")
    check((ribbon ~= nil) == on and (not on or ribbon.text == "37%"), where .. ": the ribbon")
end

do -- Reading progress, and names from elsewhere.
    item._fern_progress = { part = 1, done = true }
    draw("finished")
    check(ribbon.check and not ribbon.text, "a finished book has a check")
    item._fern_progress = false
    draw("no progress known")
    check(not ribbon, "a book whose progress is not known has no ribbon")
    item._fern_progress = { part = 0.37 }
    check(scales == 1 and source:getPixel(2, 11):getB() == 90, "the cover was read for its color once, and not changed")
    item._fern_current_info = { ignore_meta = true }
    draw("Ignore metadata")
    check(values() == "Continue reading / file" and ribbon.text == "37%", "Ignore metadata shows the file name, also where the names came from the sort")
    item.entry.storyteller_cover_book = { title = "Catalog", author = "Catalog author" }
    draw("linked")
    eq(values(), "Continue reading / Catalog / Catalog author", "a linked book has the catalog's names")
    item._fern_current_info = nil
end

do -- Night mode, a light cover, grayscale.
    item._storyteller_frame, underline[1] = frame, nil
    item.entry.storyteller_cover_book = { title = string.rep("Long title ", 10), author = "  A\nB  " }
    screen.night_mode = true
    local _, dark = draw("a dark cover at night")
    check(dark.foot > dark.foot_shadow + 15, "Night mode shows the fine edge, too")
    screen.night_mode = false
    art._bb = artwork(320, 480, 244, 212, 173)
    local light, bright = draw("a light cover")
    check(bright.foot <= bright.foot_shadow + 2, "a light card needs no fine edge")
    check(scales == 2 and light[1] > light[3], "a new cover brings its own color")
    check(text[3].value:match("…$") and text[4].value == "A B", "a long title ends in an ellipsis, authors share a line")
    screen.night_mode = true
    local night = draw("a light cover at night")
    check(Theme.luma(night) < Theme.luma(light) and scales == 2, "at night the card is darker, from the same color")
    color = false
    local gray = draw("a light cover at night, in gray")
    check(gray[1] == gray[2] and gray[2] == gray[3] and scales == 2, "without color it is gray")
    screen.night_mode, color = false, true
end

do -- The shadows, as the eye sees them: the book's own one is wide, thin and as dark in Night mode; the card keeps its own.
    local X, Y = 60, 160
    -- How much darker each pixel is than the surface around it: `book` left of the cover, `card` left of the card.
    local function shades(night)
        screen.night_mode = night
        local bb = BB.new(item.width + 2 * X, item.height + 2 * Y, BB.TYPE_BBRGB32)
        local around = night and 0 or 255
        bb:fill(BB.Color8(around))
        text = {}
        check(Current.paint(item, bb, X, Y), "painted")
        local row, ground = Y + math.floor(item.height / 2), bb:getPixel(bounds.x - 60, Y + 20):getR()
        local book, card = {}, {}
        for distance = 1, 45 do
            book[distance] = math.abs(bb:getPixel(bounds.x - distance, row):getR() - ground)
            card[distance] = math.abs(bb:getPixel(X - distance, row):getR() - around)
            check((bb:getPixel(bounds.x - distance, row):getR() - ground) * (night and 1 or -1) >= 0
                and (bb:getPixel(X - distance, row):getR() - around) * (night and 1 or -1) >= 0, "darker to the eye, never lighter")
        end
        bb:free()
        screen.night_mode = false
        return book, card, ground
    end
    for _, night in ipairs{ false, true } do
        local book, card, ground = shades(night)
        local where, whole = night and "Night mode" or "Light mode", night and 255 - ground or ground
        local function part(distance) return book[distance] / whole end
        check(math.abs(part(1) - 0.1) < 0.01 and math.abs(part(9) - 0.06) < 0.01, where .. ": a tenth beside the book, thinning out at once")
        check(book[22] > 0 and book[30] == 0, where .. ": the book's shadow reaches between 22 and 30 pixels")
        for distance = 2, 45 do check(book[distance] <= book[distance - 1], where .. ": it only thins out") end
        eq(table.concat(card, " ", 1, 28), "32 32 31 31 30 30 27 27 25 25 22 22 19 19 16 16 13 10 10 7 7 5 5 3 3 1 1 0", where .. ": the card's own shadow")
    end
end

local accents = artwork(320, 480, 13, 77, 71)
do -- The title takes a tint from the cover's small colors; the card keeps the main shade.
    accents:paintRectRGB32(40, 120, 80, 120, BB.ColorRGB32(247, 231, 200, 255))
    accents:paintRectRGB32(160, 160, 80, 80, BB.ColorRGB32(201, 238, 248, 255))
    art._bb = accents
    for _, night in ipairs{ false, true } do
        local where = night and "tinted at night" or "tinted"
        screen.night_mode, color = night, false
        draw(where .. ", in gray")
        local layout = text
        check(layout[2].rgb[1] == layout[2].rgb[2] and layout[2].rgb[2] == layout[2].rgb[3], where .. ": gray without color")
        color = true
        local card = draw(where, layout)
        check(card[2] > card[1] and card[3] > card[1], where .. ": the card keeps the main shade")
        for _, i in ipairs{ 2, 3 } do
            local c = text[i].rgb
            check(c[1] - c[2] >= 9 and c[2] > c[3], where .. ": the title is warm")
            check(math.abs(Theme.luma(c) - layout[i].rgb[1]) <= 1, where .. ": and as bright as the gray one")
        end
        check(text[4].rgb[2] > text[4].rgb[3], where .. ": so is the author")
    end
    screen.night_mode = false

    art._bb = artwork(320, 480, 234, 226, 206)
    art._bb:paintRectRGB32(40, 120, 80, 120, BB.ColorRGB32(37, 55, 96, 255))
    color = false
    draw("blue details, in gray")
    local layout = text
    color = true
    draw("blue details", layout)
    local ink = text[2].rgb
    check(ink[1] < ink[2] and ink[2] < ink[3], "dark blue details make a blue title on a light cover")

    art._bb = artwork(320, 480, 82, 83, 84)
    art._bb:paintRectRGB32(18, 18, 4, 4, BB.ColorRGB32(255, 231, 199, 255))
    draw("a gray cover")
    for i = 2, 4 do
        local c = text[i].rgb
        check(c[1] == c[2] and c[2] == c[3], "one small spot of color is no tint")
    end

    art._bb = artwork(320, 480, 90, 92, 95)
    local middle = draw("a cover of a middle shade")
    local luma = Theme.luma(middle)
    local softer = math.floor(luma + (text[1].ink - luma) * 0.70 + 0.5)
    check(text[4].ink > softer and Theme.contrast(middle, { softer, softer, softer }) < 5, "where the softer ink could not be read, the author's is stronger")
end

do -- Two lines for the title and two for the authors.
    local book = item.entry.storyteller_cover_book
    book.title = string.rep("Lighthouses of the northern coast ", 5)
    book.author = string.rep("Fernández Álvarez, Gómez and Díaz ", 5)
    draw("long names")
    eq(values(), "Continue reading / Lighthouses of / the northern coast… / Fernández Álvarez, Gómez and Díaz / Fernández Álvarez, Gómez and Díaz…",
        "the ellipsis comes only after the second line")
    check(text[2].face.size == 53 and text[4].face.size == 38, "in smaller type")
    book.title, book.author = "Coast", "Iris Alder, Rowan Ashcroft and Indigo Lindenwood"
    draw("two lines of authors")
    eq(values(), "Continue reading / Coast / Iris Alder, Rowan Ashcroft / and Indigo Lindenwood", "authors break into lines of like length")
    check(text[4].w >= text[3].w * 0.58, "the second not much shorter")
    item.width, item.height = 392, 98
    book.title, book.author = string.rep("Éternel ", 12), string.rep("Álvarez", 15)
    draw("a small card")
    check(#text == 5 and text[3].value:match("…$") and text[5].value:match("…$"), "a small card, too")
    local name = (text[4].value .. text[5].value):gsub("…$", "")
    check(book.author:sub(1, #name) == name and not name:match("\195$"), "a name without spaces breaks between characters")
end

do -- A wide cover on a low card; names of a book that is only on the Kobo.
    scale = 4
    item.width, item.height = 1600, 196
    art._bb = artwork(960, 320, 110, 113, 115)
    item.entry.storyteller_cover_book, item.entry.storyteller_sort = nil, nil
    item._fern_current_info = { title = "Local", authors = "From cache" }
    draw("a wide cover")
    eq(values(), "Continue reading / Local / From cache", "the names Cover browser knows")
    check(math.abs(bounds.w - 3 * bounds.h) <= 1 and text[1].face.size >= 20, "a wide cover keeps its shape")
    item.entry.storyteller_book, item.entry.storyteller_local, item.entry.text = { title = "Test vol. 2" }, true, "Test vol. 2"
    draw("a name with a dot")
    eq(text[2].value, "Test vol. 2", "a title with a dot is not a file name")
    item.entry.storyteller_book, item.entry.text = nil, "file.epub"
    item._fern_current_info = nil
end

do -- Hardcover: the binding fits into the cover's place, and the ribbon is on the front.
    local hardcover = T.patch("FernHardcover")
    local dx, dy = 6, 12
    local function margin() return math.floor(item.height * 0.09 + 0.5) end
    item.menu._fern_hardcover = {
        depth = function(w, h)
            check(w == math.floor(item.width * 0.4 + 0.5) and h == item.height - 2 * margin(), "Hardcover: measured for the cover's place")
            front = nil
            return dx, dy
        end,
        back = function(bb, left, top, w, h, right, rise)
            check(right == dx and rise == dy and ribbons == 0, "Hardcover: the pages come first")
            check(left + w + right == X + item.width - margin() and w + right <= math.floor(item.width * 0.4 + 0.5), "Hardcover: as far right as the cover was")
            local above, below = top - rise - Y, Y + item.height - top - h
            check(above >= margin() and math.abs(above - below) <= 1, "Hardcover: in the middle")
            front = { x = left, y = top, w = w, h = h }
            for corner, at in pairs{ ["top left"] = { left, top - rise, left - 1 },
                ["bottom right"] = { left + w + right - 1, top + h - 1, left + w + right } } do
                local inside, beside = bb:getPixel(at[1], at[2]), bb:getPixel(at[3], at[2])
                check(math.abs(inside:getG() - beside:getG()) <= 1, "Hardcover: the shadow fills the slanted corner, " .. corner)
            end
            bb:paintRect(left, top - rise, w + right, h + rise, BB.COLOR_BLACK)
        end,
        front = function(bb, left, top, w, h, right, rise, on_artwork)
            check(front.x == left and front.y == top and front.w == w and front.h == h and right == dx and rise == dy
                and ribbons == 0, "Hardcover: the binding has the cover's place")
            check(bb:getPixel(left, top):getR() == (screen.night_mode and 0 or 255), "Hardcover: over the cover")
            local middle = top + math.floor(h / 2)
            local before = bb:getPixel(left, middle):getG()
            hardcover.front(bb, left, top, w, h, right, rise, on_artwork)
            local after = bb:getPixel(left, middle):getG()
            check((after - before) * (screen.night_mode and -1 or 1) < 0, "Hardcover: the spine starts with a shadow")
            front.done = true
        end,
    }
    for i, image in ipairs{ art._bb, source } do
        art._bb = image
        draw("Hardcover " .. i)
        check(ribbon.text == "37%" and ribbon.y == front.y and ribbon.x + ribbon.w == front.x + front.w, "Hardcover: the ribbon is at the front's corner")
    end
    item.width, item.height = 1160, 402
    draw("Hardcover on a high card")
    screen.night_mode = true
    draw("Hardcover in Night mode")
    screen.night_mode = false
    check(front.y - dy == Y + 36 and front.h + dy == 330, "Hardcover: 330 high with its pages")
    item.menu._fern_hardcover = nil
end

do -- The listening time left, read before the paint.
    local entry, real = item.entry, dofile
    local mark = { path = "/library/narrated.epub", audio_path = "part.mp4", position = 45 }
    item.entry = { path = mark.path, title = "Test book", author = "Writer" }
    settings.audiobook_settings = { aligned_positions = { first = mark } }
    local size, reads = 42, 0
    require("libs/libkoreader-lfs").attributes = function() return { size = size, modification = 2 } end
    dofile = function(path) -- luacheck: ignore
        eq(path, "fixture/epubmediaoverlay.lua", "the times come from Audiobook Read-Along")
        return { cachedSecondsLeft = function(_, file, plugin, audio, position)
            check(file == mark.path and plugin == "fixture" and audio == mark.audio_path and position == mark.position, "from the place saved for this book")
            reads = reads + 1
            return 8280
        end }
    end
    local plugin = { path = "fixture" }
    Current.prepareAudio(item.entry, plugin)
    Current.prepareAudio(item.entry, plugin)
    check(reads == 1 and item.entry._fern_audio_time_left == "2 h 18 min left", "read once")
    size = 43
    Current.prepareAudio(item.entry, plugin)
    eq(reads, 2, "and again when the EPUB was replaced")
    dofile = real -- luacheck: ignore
    art._bb = accents
    for _, shape in ipairs({ { 1160, 402 }, { 1600, 196 } }) do
        item.width, item.height = unpack(shape)
        for _, night in ipairs({ false, true }) do
            local layout
            for _, in_color in ipairs({ false, true }) do
                screen.night_mode, color = night, in_color
                local where = ("listening time, %d high%s%s"):format(shape[2], night and ", night" or "", in_color and ", color" or "")
                draw(where, layout)
                check(#text == 4 and text[3].value == "Writer" and text[4].value == "2 h 18 min left", where .. ": under the author")
                if not in_color then
                    check(text[4].x > text[3].x and text[4].y > text[3].y, where .. ": after its headphones")
                    layout = text
                end
                local author = text[3].rgb
                eq(author[1] ~= author[2] or author[2] ~= author[3], in_color, where .. ": tinted only in color")
            end
        end
    end
    eq(reads, 2, "painting reads no time")
    screen.night_mode, color = false, true
    Current.prepareAudio(item.entry)
    eq(item.entry._fern_audio_time_left, nil, "without the plugin there is no time")
    item.entry = entry
end

do -- Without Reading progress' patch; without a cover.
    package.loaded.fern_home_progress = nil
    local bb = BB.new(1660, 260, BB.TYPE_BBRGB32)
    text = {}
    check(Current.paint(item, bb, X, Y) and values() == "Continue reading / file", "the card needs no other patch")
    art._bb = nil
    check(Current.paint(item, bb, X, Y) == false and not item._fern_current_painted, "until the cover is there, the usual tile shows")
    item._storyteller_frame = nil
    eq(Current.paint(item, bb, X, Y), false, "also for a tile without a cover")
    bb:free()
end
T.finish()
