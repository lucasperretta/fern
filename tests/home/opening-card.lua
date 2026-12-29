-- run-host:
-- covers: patches/FernHills.lua
-- covers: patches/2-book-opening-hourglass.lua patches/FernHardcover.lua patches/FernHardcoverCover.lua
-- covers: patches/KoboPopup.lua patches/KoboPressFeedback.lua patches/KoboTheme.lua patches/KoboThemeLoad.lua
-- covers: patches/kobo-popup-icons/opening-clock.svg
-- tier: everyday
-- How the book card of Opening looks: its size and places on the Kobo's screen, the cover with Hardcover on and
-- off, the clock in its corner, and what it shows for a book without a title, an author or a cover.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
local check, eq = T.check, T.eq
local start = T.use("opening")
local BOOK = "/books/Tidewater Lanterns.epub"
local function flat(more)
    local options = { settings = { library_hardcover = false } }
    for name, value in pairs(more or {}) do options[name] = value end
    return start(options)
end

do -- A cover, a title of one line and an author.
    local O = flat()
    local card = O.open(BOOK)
    check(card.name == "fern_opening_card" and #O.notices == 0, "the card takes the place of stock's notice")
    check(card.box.w == 960 and card.box.h == 286, "960 × 286 with a title of one line")
    check(card.box.x == 152 and card.box.y == 697, "in the middle of the screen")
    eq(card.title_lines, 1, "one line")
    local slot = card:slotRect()
    check(slot.x == 152 + 4 + 40 + 132 + 36 and slot.w == 960 - 4 - 44 - 212, "the reading progress is as wide as the text")
    check(slot.y == 697 + 4 + 40 + 30 + 14 + 62 + 8 + 44 + 26 and slot.h == 14, "at its foot, 14 high")
    local image = O.images[1]
    check(image.width == 132 and image.height == 181 and image.scale_factor == 0, "the cover fits into 132 × 181")
    eq(image.image_disposable, false, "and stays with the cover cache")
    check(card.parts[1].x == 49 and card.parts[1].y == 44, "in the middle of its place, 121 wide")
    local label, title, author = card.parts[2].widget, card.parts[3].widget, card.parts[4].widget
    check(label.text == "Opening" and label.bold and math.abs(label.face.size - 30) <= 1, "Opening, bold, 30 px")
    check(title.text == "Tidewater Lanterns" and title.bold and title.face.orig_font:find("NotoSerif"), "the title in a bold serif")
    check(title.line_height_px == 62 and title.height_overflow_show_ellipsis, "in lines of 62 px; a longer one ends in an ellipsis")
    check(author.text == "Ada Example" and author.fgcolor:getColor8().a == 0x54, "the author in the muted gray")
    for i = 2, 4 do eq(card.parts[i].x, 212, "the texts start at one edge, part " .. i) end
    eq(#O.shadows, 1, "with the shadow of every popup")
end

do -- Hardcover: the whole binding fits into the place of the cover.
    local BB = require("ffi/blitbuffer")
    for _, shape in ipairs{ { 600, 900 }, { 900, 600 }, { 400, 900 } } do
        local O = start()
        local source = O.cover(unpack(shape))
        O.books[BOOK].cover_bb = source
        local card = O.open(BOOK)
        local widget = card.parts[1].widget
        local image = widget[1]
        local where = shape[1] .. " × " .. shape[2] .. ": "
        check(card.parts[2].x == 212 and card.box.h == 286 and card.dithered, where .. "the same card")
        check(image.image == source and not image.image_disposable, where .. "the cover stays with the cover cache")
        check(math.abs(image.width - image.height * source.w / source.h) <= 1, where .. "and keeps its shape")
        local slot_w, slot_h = 132, 181
        local bb = BB.new(slot_w + 2, slot_h + 2, BB.TYPE_BBRGB32)
        local backdrop, artwork = BB.ColorRGB32(0, 255, 0, 255), BB.ColorRGB32(127, 127, 127, 255)
        bb:paintRectRGB32(0, 0, slot_w + 2, slot_h + 2, backdrop)
        function image:paintTo(target, x, y)
            self.painted_at = { x = x, y = y }
            target:paintRectRGB32(x, y, self.width, self.height, artwork)
        end
        widget:paintTo(bb, 1, 1)
        local x, y = image.painted_at.x, image.painted_at.y
        local right, bottom = x + image.width - 1, y + image.height - 1
        check(bb:getPixel(x + math.floor(image.width / 2), y - 1) ~= backdrop, where .. "pages above the cover")
        check(bb:getPixel(right + 1, y + math.floor(image.height / 2)) ~= backdrop, where .. "and at its right")
        check(bb:getPixel(x, y).r < artwork.r, where .. "the spine is over the cover")
        eq(bb:getPixel(right, bottom), artwork, where .. "the lower right corner stays square")
        local inside = true
        for column = 0, slot_w + 1 do
            inside = inside and bb:getPixel(column, 0) == backdrop and bb:getPixel(column, slot_h + 1) == backdrop
        end
        for row = 0, slot_h + 1 do
            inside = inside and bb:getPixel(0, row) == backdrop and bb:getPixel(slot_w + 1, row) == backdrop
        end
        check(inside, where .. "nothing is drawn outside its place")
        bb:free()
    end
end

do -- Two lines, two authors; landscape; a smaller screen.
    local O = flat()
    local card = O.open("/books/long.epub")
    check(card.title_lines == 2 and card.box.h == 348, "348 high with a title of two lines")
    local title = card.parts[3].widget
    check(title.lines > title.shown_lines, "the rest of a longer title is left out")
    eq(card.parts[4].widget.text, "R. Sample, M. Placeholder", "authors share a line")
    card = flat{ width = 1680, height = 1264 }.open(BOOK)
    check(card.box.w == 960 and card.box.x == 360 and card.box.y == math.floor((1264 - 286) / 2), "in landscape the same card, in the middle")
    card = flat{ width = 632, height = 840 }.open(BOOK)
    check(card.box.w == 480 and card.parts[1].widget.width == 66, "on half the screen half the card")
    check(card.clock.widget.width == 18 and card.clock.x + 18 == 480 - card.style.border - 22, "and half the clock, at the right edge")
end

do -- The clock.
    local O = flat()
    local file = assert(io.open(O.card.CLOCK_ICON, "rb"))
    local svg = file:read("*a")
    file:close()
    check(svg:find('<circle cx="12" cy="12" r="10"/><path d="M12 6v6l4 2"/>', 1, true), "the clock is a circle with its hands at four")
    check(svg:find('stroke="#525849"', 1, true), "drawn in the muted color")
    check(svg:find('stroke-width="1.7"', 1, true) and svg:find('stroke-linecap="round"', 1, true)
        and svg:find('stroke-linejoin="round"', 1, true), "with the lines of Fern's other icons")
    local card = O.open(BOOK)
    local clock = card.clock
    check(#O.icons == 1 and clock.widget.file == O.card.CLOCK_ICON and clock.widget.alpha, "one icon, over the card's own color")
    check(clock.widget.width == 36 and clock.widget.height == 36, "36 px")
    check(clock.x + 36 == 960 - 4 - 44 and clock.y + 18 == 4 + 40 + 15, "at the right edge, in the row of Opening")
    eq(card.parts[3].y - (clock.y + 36), 11, "11 px above the title")
    check(card.parts[2].widget.width == 960 - 4 - 44 - 212 - 36 - 14 and card.parts[3].widget.width == 960 - 4 - 44 - 212,
        "Opening leaves room for it, the title needs none")
    check(clock.widget.painted_at.x == 152 + clock.x and clock.widget.painted_at.y == 697 + clock.y, "painted with the card")
    card = flat().open("/books/no cover.epub")
    eq(card.clock.x, 960 - 4 - 44 - 36, "without a cover in the same corner")

    O = flat()
    O.card.CLOCK_ICON = O.card.CLOCK_ICON .. ".missing"
    card = O.open(BOOK)
    check(card.name == "fern_opening_card" and not card.clock and #O.icons == 0, "without the file there is no clock, and no checkerboard")
    check(card.parts[2].widget.width == 960 - 4 - 44 - 212 and card.box.h == 286 and #card.parts == 4, "and the card is the same otherwise")
    O = flat()
    package.loaded["ui/widget/iconwidget"].init = function() error("svg broke") end
    card = O.open(BOOK)
    check(card.name == "fern_opening_card" and not card.clock, "an icon that fails leaves the card without a clock")
    check(O.logged("no clock icon") and not O.logged("falling back"), "which the log says")
end

do -- What a book lacks.
    local O = flat()
    local card = O.open("/books/The Voyage of an Invented Sloop, Continued.epub")
    check(#O.images == 1 and card.parts[2].widget.text == "Opening" and card.parts[2].x == 212, "a book nobody read yet has a Hills cover")
    check(card.parts[3].widget.text == "The Voyage of an Invented Sloop, Continued" and #card.parts == 3, "its file name is the title")
    check(card.dithered and card:slotRect().w == 960 - 4 - 44 - 212, "the Hills cover leaves the usual width for reading progress")
    eq(card.box.h, 4 + 40 + 30 + 14 + 62 * card.title_lines + 26 + 14 + 40 + 4, "the text sets the height")
    card = flat().open("/books/no author.epub")
    check(#card.parts == 3 and card.box.h == 4 + 40 + 181 + 40 + 4, "without an author that line goes, and the cover sets the height")
    O = flat()
    card = O.open("/books/no cover.epub")
    check(#O.images == 1 and card.parts[4].widget.text == "M. Placeholder", "without a cover the author stays")
    eq(flat().open("/books/empty title.epub").parts[3].widget.text, "empty title", "an empty title is none")
    O = flat()
    card = O.open("/books/raises.epub")
    check(card.name == "fern_opening_card" and card.parts[3].widget.text == "raises" and O.logged("book info failed"), "a database that fails is logged, and the card still shows")
end

do -- The color of Opening.
    -- "#RRGGBB", or "gray" and its level.
    local function label(palette, more, night)
        local options = { settings = { kobo_theme_palette = palette } }
        for name, value in pairs(more or {}) do options[name] = value end
        local O = start(options)
        if night then
            O.k.screen.night_mode = true
            package.loaded.kobo_theme.invalidate()
        end
        local color = O.open(BOOK).parts[2].widget.fgcolor
        local ok, text = pcall(function() return ("#%02X%02X%02X"):format(color.r, color.g, color.b) end)
        return ok and text or "gray " .. color:getColor8().a
    end
    eq(label(), "#3A6452", "in the color of the Sage palette")
    eq(label("terracotta"), "#9B4629", "each palette has its own")
    eq(label(nil, { color = false }), "gray 85", "on a grayscale screen the gray of that color")
    eq(label("terracotta", { color = false }), "gray 92", "also with another palette")
    eq(label(nil, nil, true), "#643A4C", "Night mode keeps the hue")
end
T.finish()
