-- run-host: {patches} {stock}
-- Exercise the stock blitter, TextWidget and Fern Reading progress with
-- synthetic font metrics. No file access is needed to paint a book.
local patches, stock = assert(arg[1]), assert(arg[2])
package.path = stock .. "/?.lua;" .. stock .. "/frontend/?.lua;" .. package.path
local mods = package.loaded
local screen = { color = true, scale = 1264 / 600, night_mode = false }
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(n) return math.ceil(n * self.scale) end
function screen:getWidth() return 1264 end
function screen:getHeight() return 1680 end
mods.device = { screen = screen }
mods.gettext = function(s) return s end
mods["ffi/util"] = { idiv = function(a, b) return math.floor(a / b) end }
mods["ui/geometry"] = { new = function(_, d) return d end }
mods["ui/size"] = { padding = { small = 0 } }
mods["ui/widget/container/centercontainer"] = {}
mods["ui/widget/container/framecontainer"] = {}
mods["ui/widget/iconwidget"] = {}
mods["ui/widget/imagewidget"] = {}
mods.dbg = { guard = function() end }
mods.util = {}
mods.optmath = { round = function(n) return math.floor(n + 0.5) end }
mods.userpatch = {}
mods.kobo_reader_chrome = { homePath = function() return "/home" end }
local settings = { fern_home_progress_colors = "green" }
G_reader_settings = {
    readSetting = function(_, k) return settings[k] end,
    nilOrTrue = function(_, k) return k ~= "use_xtext" end,
}
local function unexpected() error("book read during paint") end
mods.bookinfomanager = { getBookInfo = unexpected }
mods.kobo_book_info = { get = unexpected, cached = unexpected }
mods["ui/widget/booklist"] = { getBookInfo = unexpected }
local BB = require("ffi/blitbuffer")
local scales = 0
mods["ui/renderimage"] = {
    renderImageFile = unexpected,
    scaleBlitBuffer = function(_, source, w, h, dispose)
        assert(dispose == false)
        scales = scales + 1
        if source:getWidth() == w and source:getHeight() == h then return source end
        return source:scale(w, h)
    end,
}
local text
mods["ui/font"] = {
    getFace = function(_, name, n)
        local px = screen:scaleBySize(n)
        return { name = name, size = px, ftsize = {
            getHeightAndAscender = function() return 1.36 * px, px end,
        } }
    end,
    getAdjustedFace = function(_, face, bold) return face, bold end,
}
mods["ui/rendertext"] = {
    sizeUtf8Text = function(_, _, _, face, s)
        local _, count = s:gsub("[^\128-\191]", "")
        return { x = count * face.size * 0.56 }
    end,
    truncateTextByWidth = function(_, s, face, width)
        local n = math.max(0, math.floor(width / (face.size * 0.56)) - 1)
        for i in s:gmatch("()[^\128-\191]") do
            if n == 0 then return s:sub(1, i - 1) .. "…" end
            n = n - 1
        end
        return s
    end,
    getGlyph = function() return { t = 11 } end,
    renderUtf8Text = function(_, dest, x, y, face, value, _, _, ink, width)
        if value == "37%" then
            assert(dest:getType() == BB.TYPE_BB8 and x > 0 and y < dest:getHeight())
            return
        end
        dest:paintRect(x, y - 2, 2, 2, ink)
        text[#text + 1] = { x = x, y = y, value = value, ink = ink.a, w = width, face = face }
    end,
}
local theme = dofile(patches .. "/KoboTheme.lua")
local marks = dofile(patches .. "/2-fern-home-progress.lua")
local current = dofile(patches .. "/FernCurrentBook.lua")
local calls, bounds, drawn, face
local paint = assert(marks.paintCurrentBook)
marks.paintCurrentBook = function(item, bb, cover)
    if item.menu._fern_hardcover then
        assert(face and face.front and cover.x == face.x and cover.y == face.y
            and cover.w == face.w and cover.h == face.h)
    end
    calls, bounds = calls + 1, cover
    drawn = paint(item, bb, cover)
end
local function artwork(w, h, r, g, b)
    local image = BB.new(w, h, BB.TYPE_BBRGB32)
    image:paintRectRGB32(0, 0, w, h, BB.ColorRGB32(r, g, b, 255))
    -- Keep both edge bands visible even at the smallest tested scale.
    image:paintRect(0, 0, w, 10, BB.COLOR_WHITE)
    image:paintRect(0, h - 10, w, 10, BB.COLOR_BLACK)
    return image
end
local source = artwork(320, 480, 24, 60, 90)
local art = { _bb = source }
local frame = { art }
local underline = { { frame }, dimen = {} }
local range = {}
local item = { underline, _underline_container = underline, dimen = range,
    -- CoverBrowser's display mode identifier.
    menu = { name = "filemanager", path = "/home", display_mode_type = "mosaic", _do_cover_images = true },
    entry = { is_file = true, text = "file.epub", storyteller_sort = { title = "Test book", author = "Writer" } },
    _fern_progress = { part = 0.37 }, width = 1160, height = 402 }
local x, y = 52, 160
local function draw(layout)
    local w, h = item.width, item.height
    local bb = BB.new(w + x + 40, h + y + 40, screen.color and BB.TYPE_BBRGB32 or BB.TYPE_BB8)
    bb:fill(BB.Color8(116))
    calls, bounds, drawn, text = 0, nil, nil, {}
    assert(current.paint(item, bb, x, y) and item._fern_current_painted)
    assert(calls == 1 and bounds and frame.dimen.x == bounds.x and frame.dimen.y == bounds.y)
    assert(item.dimen == range and range.x == x and range.y == y and range.w == w and range.h == h)
    assert(underline.dimen.x == x and underline.dimen.y == y and underline.dimen.w == w and underline.dimen.h == h)
    local b = bounds
    assert(b.x > x + w / 2 and b.x + b.w <= x + w and b.y >= y and b.y + b.h <= y + h)
    local sw, sh = art._bb:getWidth(), art._bb:getHeight()
    assert(math.abs(b.w * sh - b.h * sw) <= math.max(sw, sh))
    assert(bb:getPixel(x + w + 35, y + math.floor(h / 2)):getR() == 116)
    assert(bb:getPixel(b.x, b.y):getR() == (screen.night_mode and 0 or 255))
    assert(bb:getPixel(b.x + b.w - 1, b.y + b.h - 1):getR() == (screen.night_mode and 255 or 0))
    local function displayed(left, top)
        local p = bb:getPixel(left, top)
        local rgb = { p:getR(), p:getG(), p:getB() }
        if screen.night_mode then
            for i = 1, 3 do rgb[i] = 255 - rgb[i] end
        end
        return rgb
    end
    local bg = displayed(x + 3, y + math.floor(h / 2))
    local ink = text[1].ink
    if screen.night_mode then ink = 255 - ink end
    assert(text[1].value == "Continue reading" and text[1].x > (layout or text)[2].x)
    assert(not layout or #layout == #text)
    local last = y
    for i, t in ipairs(text) do
        local position = layout and layout[i] or t
        assert(position.x >= x and position.x + t.w < b.x and position.y > last and position.y < y + h)
        assert(position.value == t.value and position.w == t.w and position.face.name == t.face.name)
        t.rgb = displayed(position.x, position.y - 2)
        local title = t.face.name == "noto/NotoSerif-BoldItalic.ttf"
        assert(theme.contrast(bg, t.rgb) >= (title and 6 or 5))
        last = position.y
    end
    if drawn then
        assert(drawn.y == b.y and drawn.x + drawn.w == b.x + b.w)
        assert(drawn.x >= b.x and drawn.y + drawn.h <= b.y + b.h)
        local px = bb:getPixel(drawn.x + math.floor(drawn.w / 2), drawn.y + math.floor(drawn.h * 0.64))
        assert(screen.night_mode and px:getR() < 40 or not screen.night_mode and px:getR() > 215)
    end
    local function red(left, top) return bb:getPixel(left, top):getR() end
    local paint = {
        card_near = red(x - 2, y + math.floor(h / 2)),
        card_far = red(x - 12, y + math.floor(h / 2)),
        cover_near = red(b.x - 2, b.y + math.floor(b.h / 2)),
        cover_far = red(b.x - 10, b.y + math.floor(b.h / 2)),
    }
    if w == 1160 and h == 402 and #text == 3 and text[2].value == "Test book" then
        local left, top = x + 61, y + 145
        local rule = math.floor(bg[1] + 0.58 * (ink - bg[1]) + 0.5)
        assert(red(left, top) == rule and red(left + 109, top + 2) == rule)
        assert(red(left - 1, top) == bg[1] and red(left + 110, top) == bg[1])
        assert(red(left, top - 1) == bg[1] and red(left, top + 3) == bg[1])
    end
    bb:free()
    return bg, paint
end

for _, enabled in ipairs{ false, true } do
    settings[marks.SETTING] = enabled
    local bg, painted = draw()
    assert(bg[1] == 24 and bg[2] == 60 and bg[3] == 90)
    assert(text[2].value == "Test book" and text[3].value == "Writer" and #text == 3)
    assert(text[2].face.name == "noto/NotoSerif-BoldItalic.ttf")
    assert(text[2].x == x + 61 and text[2].face.size == 81 and text[3].face.size == 41)
    assert(text[1].face.size == 32 and text[1].y == y + 104)
    assert(bounds.y == y + 36 and bounds.h == 330)
    local luma = theme.luma(bg)
    assert(text[3].ink == math.floor(luma + 0.70 * (text[1].ink - luma) + 0.5))
    assert(painted.card_near < painted.card_far and painted.card_far < 116)
    assert(painted.cover_near < painted.cover_far and painted.cover_far < bg[1])
    assert((drawn ~= nil) == enabled)
    if enabled then assert(drawn.text == "37%") end
end
item._fern_progress = { part = 1, done = true }
draw()
assert(drawn.check and not drawn.text)
item._fern_progress = false
draw()
assert(not drawn)
item._fern_progress = { part = 0.37 }
assert(scales == 1 and source:getPixel(2, 11):getB() == 90)
-- Ignore metadata applies to the local values copied into the sort fields too.
item._fern_current_info = { ignore_meta = true }
draw()
assert(text[2].value == "file" and drawn.text == "37%" and #text == 2)
item.entry.storyteller_cover_book = { title = "Catalog", author = "Catalog author" }
draw()
assert(text[2].value == "Catalog" and text[3].value == "Catalog author")
item._fern_current_info = nil
item._storyteller_frame, underline[1] = frame, nil
item.entry.storyteller_cover_book = { title = string.rep("Long title ", 10), author = "  A\nB  " }
art._bb = artwork(320, 480, 244, 212, 173)
local light = draw()
assert(scales == 2 and light[1] > light[3] and text[3].value:match("…$") and text[4].value == "A B")
screen.night_mode = true
local night = draw()
assert(theme.luma(night) < theme.luma(light) and scales == 2)
screen.color = false
local gray = draw()
assert(gray[1] == gray[2] and gray[2] == gray[3] and scales == 2)
screen.night_mode, screen.color = false, true

-- Small highlights supply a title tint while the cover's main shade stays
-- on the card. The same line positions work in RGB32 and grayscale.
local accents = artwork(320, 480, 13, 77, 71)
accents:paintRectRGB32(40, 120, 80, 120, BB.ColorRGB32(247, 231, 200, 255))
accents:paintRectRGB32(160, 160, 80, 80, BB.ColorRGB32(201, 238, 248, 255))
art._bb = accents
for _, night_mode in ipairs{ false, true } do
    screen.night_mode, screen.color = night_mode, false
    draw()
    local layout = text
    assert(layout[2].rgb[1] == layout[2].rgb[2] and layout[2].rgb[2] == layout[2].rgb[3])
    screen.color = true
    local bg = draw(layout)
    assert(bg[2] > bg[1] and bg[3] > bg[1])
    for _, i in ipairs{ 2, 3 } do
        local c = text[i].rgb
        assert(c[1] - c[2] >= 9 and c[2] > c[3])
        assert(math.abs(theme.luma(c) - layout[i].rgb[1]) <= 1)
    end
    assert(text[4].rgb[2] > text[4].rgb[3])
end
screen.night_mode = false

-- Dark blue details can supply the title tint on a light cover.
art._bb = artwork(320, 480, 234, 226, 206)
art._bb:paintRectRGB32(40, 120, 80, 120, BB.ColorRGB32(37, 55, 96, 255))
screen.color = false
draw()
local cool_layout = text
screen.color = true
draw(cool_layout)
local cool_ink = text[2].rgb
assert(cool_ink[1] < cool_ink[2] and cool_ink[2] < cool_ink[3])

-- An isolated colored sample or weak monochrome palette leaves neutral ink.
art._bb = artwork(320, 480, 82, 83, 84)
art._bb:paintRectRGB32(18, 18, 4, 4, BB.ColorRGB32(255, 231, 199, 255))
draw()
for i = 2, 4 do
    local c = text[i].rgb
    assert(c[1] == c[2] and c[2] == c[3])
end

-- A mid-tone cover needs more than 70% ink to reach the preview's 5:1 floor.
art._bb = artwork(320, 480, 90, 92, 95)
local mid = draw()
local luma = theme.luma(mid)
local nominal = math.floor(luma + (text[1].ink - luma) * 0.70 + 0.5)
assert(text[4].ink > nominal and theme.contrast(mid, { nominal, nominal, nominal }) < 5)

-- Two lines per field, with an ellipsis only when the second line overflows.
local book = item.entry.storyteller_cover_book
book.title = string.rep("Lighthouses of the northern coast ", 5)
book.author = string.rep("Fernández Álvarez, Gómez and Díaz ", 5)
draw()
assert(#text == 5 and text[2].face.size == 53 and text[4].face.size == 38)
assert(text[2].value == "Lighthouses of" and text[3].value == "the northern coast…")
assert(text[4].value == "Fernández Álvarez, Gómez and Díaz" and text[5].value == text[4].value .. "…")
book.title, book.author = "Coast", "Iris Alder, Rowan Ashcroft and Indigo Lindenwood"
draw()
assert(#text == 4 and text[3].value == "Iris Alder, Rowan Ashcroft" and text[4].value == "and Indigo Lindenwood")
assert(text[4].w >= text[3].w * 0.58)

item.width, item.height = 392, 98
book.title = string.rep("Éternel ", 12)
book.author = string.rep("Álvarez", 15)
draw()
assert(#text == 5 and text[3].value:match("…$") and text[5].value:match("…$"))
local painted_name = (text[4].value .. text[5].value):gsub("…$", "")
assert(book.author:sub(1, #painted_name) == painted_name and not painted_name:match("\195$"))

screen.night_mode, screen.color, screen.scale = false, true, 4
item.width, item.height = 1600, 196
art._bb = artwork(960, 320, 110, 113, 115)
item.entry.storyteller_cover_book, item.entry.storyteller_sort = nil, nil
item._fern_current_info = { title = "Local", authors = "From cache" }
draw()
assert(text[2].value == "Local" and text[3].value == "From cache" and math.abs(bounds.w - 3 * bounds.h) <= 1)
assert(text[1].face.size >= 20)
item.entry.storyteller_book = { title = "Test vol. 2" }
item.entry.storyteller_local, item.entry.text = true, "Test vol. 2"
draw()
assert(text[2].value == "Test vol. 2")
item.entry.storyteller_book, item.entry.text = nil, "file.epub"
item._fern_current_info = nil
-- The ribbon stays on the front when Hardcover is on.
local dx, dy = 6, 12
local function padding() return math.floor(item.height * 0.09 + 0.5) end
item.menu._fern_hardcover = {
    depth = function(w, h)
        assert(w == math.floor(item.width * 0.4 + 0.5) and h == item.height - 2 * padding())
        face = nil
        return dx, dy
    end,
    back = function(bb, left, top, w, h, right, rise)
        assert(right == dx and rise == dy and calls == 0)
        assert(left + w + right == x + item.width - padding())
        local upper, lower = top - rise - y, y + item.height - top - h
        assert(upper >= padding() and math.abs(upper - lower) <= 1)
        assert(w + right <= math.floor(item.width * 0.4 + 0.5))
        face = { x = left, y = top, w = w, h = h }
        bb:paintRect(left, top - rise, w + right, h + rise, BB.COLOR_BLACK)
    end,
    front = function(bb, left, top, w, h, right, rise, radius)
        assert(face.x == left and face.y == top and face.w == w and face.h == h)
        assert(right == dx and rise == dy and calls == 0 and radius == 0)
        assert(bb:getPixel(left, top):getR() == 255)
        face.front = true
    end,
}
for _, image in ipairs{ art._bb, source } do
    art._bb = image
    draw()
    assert(drawn.text == "37%" and drawn.y == face.y and drawn.x + drawn.w == face.x + face.w)
end
item.width, item.height = 1160, 402
draw()
assert(face.y - dy == y + 36 and face.h + dy == 330)
item.width, item.height = 1600, 196
item.menu._fern_hardcover = nil
mods.fern_home_progress = nil
local bb = BB.new(1660, 260, BB.TYPE_BBRGB32)
text = {}
assert(current.paint(item, bb, x, y) and #text == 2 and text[2].value == "file")
art._bb = nil
assert(current.paint(item, bb, x, y) == false and not item._fern_current_painted)
item._storyteller_frame = nil
assert(current.paint(item, bb, x, y) == false)
bb:free()
print("Verified current book placement, sampling, Night mode, text, late artwork and Reading progress")
