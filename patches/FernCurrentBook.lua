-- Home's current book. The painter uses prepared metadata and decoded pixels.
local BB = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local RenderImage = require("ui/renderimage")
local Screen = require("device").screen
local Text = require("ui/widget/textwidget")
local _ = require("gettext")
local directory = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local has_rounded, roundedBuffer = pcall(dofile, directory .. "FernRoundedCorners.lua")
local floor, min, max = math.floor, math.min, math.max
local M = {}
local overlay_loader, audio_lookup

local function timeLeft(seconds)
    if type(seconds) ~= "number" or not (seconds > 0 and seconds < math.huge) then return end
    if seconds < 60 then return _("<1 min left") end
    local minutes = math.floor(seconds / 60)
    local hours, rest = math.floor(minutes / 60), minutes % 60
    if hours == 0 then return string.format(_("%d min left"), minutes) end
    if rest == 0 then return string.format(_("%d h left"), hours) end
    return string.format(_("%d h %d min left"), hours, rest)
end

-- Called when Home builds page one, never during paint or the status bar tick.
function M.prepareAudio(entry, plugin)
    if not entry then return end
    entry._fern_audio_time_left = nil
    local path = entry.path
    if not (type(path) == "string" and path:lower():match("%.epub$") and plugin and plugin.path) then return end
    local settings = G_reader_settings:readSetting("audiobook_settings")
    local positions = type(settings) == "table" and settings.aligned_positions
    if type(positions) ~= "table" then return end
    local mark
    for _, position in pairs(positions) do
        if type(position) == "table" and position.path == path then mark = position; break end
    end
    if not mark then return end
    local ok, label = pcall(function()
        local attr = require("libs/libkoreader-lfs").attributes(path)
        if not attr then return end
        if audio_lookup and audio_lookup.mark == mark and audio_lookup.size == attr.size
                and audio_lookup.modified == attr.modification and audio_lookup.plugin_path == plugin.path then
            return audio_lookup.text
        end
        if not overlay_loader then overlay_loader = dofile(plugin.path .. "/epubmediaoverlay.lua") end
        if not overlay_loader.cachedSecondsLeft then return end
        local value = timeLeft(overlay_loader:cachedSecondsLeft(path, plugin.path, mark.audio_path, mark.position))
        audio_lookup = { mark = mark, plugin_path = plugin.path, size = attr.size,
            modified = attr.modification, text = value }
        return value
    end)
    if ok then entry._fern_audio_time_left = label end
end

local function round(n) return floor(n + 0.5) end
local function mix(a, b, alpha) return round(a + alpha * (b - a)) end
local function blend(a, b, alpha)
    return { mix(a[1], b[1], alpha), mix(a[2], b[2], alpha), mix(a[3], b[3], alpha) }
end

local function chroma(c) return max(c[1], c[2], c[3]) - min(c[1], c[2], c[3]) end

local function monochrome(theme, c)
    local gray = theme.luma(c)
    return { gray, gray, gray }
end

local function clean(s)
    if type(s) ~= "string" then return end
    s = require("util").fixUtf8(s, ""):gsub("%s+", " "):match("^%s*(.-)%s*$")
    if s ~= "" then return s end
end

local function metadata(item, frame)
    local entry = item.entry
    local title, author
    local function read(info)
        if type(info) ~= "table" or info.ignore_meta then return end
        title = title or clean(info.title)
        author = author or clean(info.author) or clean(info.authors)
    end
    local info = item._fern_current_info
    local ignore = info and info.ignore_meta
    if not ignore then read(entry) end
    read(entry.storyteller_book)
    read(entry.storyteller_cover_book)
    if not ignore then
        read(info)
        read(entry.bookinfo)
        read(frame)
    end
    local from_sort = not title
    -- The sort fields can contain a copy of the ignored local metadata.
    if not ignore then read(entry.storyteller_sort) end
    local filename = clean(entry.text) or clean(item.text) or clean(entry.path) or clean(item.filepath)
    if filename and from_sort and (not title or title == filename) then
        title = filename:match("[^/]+$") or filename
        title = title:gsub("%.[^%.]+$", "")
    end
    return clean(title), author
end

-- Choose a frequent shade, giving colorful regions a little more weight
-- than paper and type. Sample at cell centers, including on tiny covers.
local function sample(theme, source)
    local w, h = source:getWidth(), source:getHeight()
    local bins, accents, best = {}, {}
    local function add(groups, key, r, g, b)
        local bin = groups[key] or { 0, 0, 0, n = 0, score = 0 }
        groups[key] = bin
        bin[1], bin[2], bin[3], bin.n = bin[1] + r, bin[2] + g, bin[3] + b, bin.n + 1
        return bin
    end
    for row = 0, 11 do
        for col = 0, 7 do
            local p = source:getPixel(floor((col + 0.5) * w / 8), floor((row + 0.5) * h / 12))
            local r, g, b = p:getR(), p:getG(), p:getB()
            local key = floor(r / 64) * 16 + floor(g / 64) * 4 + floor(b / 64)
            local peak = max(r, g, b)
            local saturation = peak - min(r, g, b)
            local bin = add(bins, key, r, g, b)
            bin.score = bin.score + 1 + saturation / 128
            if not best or bin.score > best.score then best = bin end
            if saturation >= 12 then
                -- Keep warm highlights distinct from cool ones in the same bin.
                local channel = r == peak and 0 or g == peak and 1 or 2
                add(accents, 3 * key + channel, r, g, b)
            end
        end
    end
    local function average(bin)
        return { round(bin[1] / bin.n), round(bin[2] / bin.n), round(bin[3] / bin.n) }
    end
    local shade = average(best)
    local luma = theme.luma(shade)
    local palette = { shade = shade }
    local scores = { light = 0, dark = 0 }
    -- Favor distinct, recurring highlights and shadows. One bright pixel
    -- or paper-colored lettering alone should not choose the tint.
    for key = 0, 191 do
        local bin = accents[key]
        if bin and bin.n >= 3 then
            local tone = average(bin)
            local tone_luma = theme.luma(tone)
            local distance = math.abs(tone_luma - luma)
            if distance >= 45 then
                local side = tone_luma >= 155 and "light" or tone_luma <= 100 and "dark"
                local score = bin.n * distance
                if side and score > scores[side] then
                    palette[side], scores[side] = tone, score
                end
            end
        end
    end
    return palette
end

-- Test both color and grayscale before compensating for Night mode inversion.
local function colors(theme, palette, rgb)
    local tokens = theme.resolved()
    local shade = palette and palette.shade or tokens.card
    local bg = shade
    local dark = tokens.night or theme.luma(bg) < 145
    local toward = dark and tokens.ink or tokens.paper
    local neutral = monochrome(theme, dark and tokens.paper or tokens.ink)
    local function passes(ink, floor)
        return theme.contrast(bg, ink) >= floor
            and theme.contrast(monochrome(theme, bg), monochrome(theme, ink)) >= floor
    end
    for step = 1, 10 do
        if math.abs(theme.luma(bg) - neutral[1]) >= 145
                and (not theme.contrast or passes(neutral, 6)) then break end
        bg = blend(shade, toward, step / 10)
    end
    local title, author = neutral, neutral
    if theme.contrast then
        local tone = palette and palette[dark and "light" or "dark"]
        if tone then
            for percent = 77, 7, -5 do
                local ink = blend(neutral, tone, percent / 100)
                if passes(ink, 6) then
                    if chroma(ink) >= 4 then title = ink end
                    break
                end
            end
        end
        local base = title == neutral and monochrome(theme, bg) or bg
        for percent = 70, 100 do
            author = blend(base, title, percent / 100)
            if passes(author, 5) then break end
        end
    end
    if not rgb then bg = monochrome(theme, bg) end
    local rule = blend(bg, neutral, 0.58)
    local function visible(n) return tokens.night and 255 - n or n end
    local function gray(c) return BB.Color8(visible(theme.luma(c))) end
    local function color(c)
        return rgb and chroma(c) > 0 and BB.ColorRGB32(visible(c[1]), visible(c[2]), visible(c[3]), 255)
            or gray(c)
    end
    return color(bg), gray(neutral), color(title), color(author), color(rule)
end

-- Keep one fit per artwork. Its lifetime ends with the widget, including
-- when the grid replaces a late cover. Never dispose of the grid's bitmap.
local function fit(theme, art, source, w, h)
    local saved = art._fern_current_fit
    if saved and rawequal(saved.source, source) and saved.w == w and saved.h == h then return saved end
    local bitmap = RenderImage:scaleBlitBuffer(source, w, h, false)
    if not bitmap then return end
    local ok, palette = pcall(sample, theme, source)
    local current = { source = source, w = w, h = h, bitmap = bitmap, palette = ok and palette or nil,
        source_w = source:getWidth(), source_h = source:getHeight() }
    art._fern_current_fit = current
    if saved and not saved.kept and not rawequal(saved.bitmap, saved.source) then saved.bitmap:free() end
    -- Home may keep the finished cover for the next visit to its page.
    if art._fern_keep_fit then art._fern_keep_fit(current) end
    return current
end

-- Draw the open book directly, so painting never loads an icon file.
local function book(bb, x, y, size, ink)
    local stroke, half = max(1, round(size * 0.08)), floor(size / 2)
    local edge, height = half - stroke, round(size * 0.58)
    for i = -edge, edge do
        local t = math.abs(i) / edge
        local top = y + round(size * (0.25 - 0.21 * t + 0.17 * t * t))
        if i == 0 or math.abs(i) == edge then
            bb:paintRect(x + half + i - floor(stroke / 2), top, stroke, height + stroke, ink)
        else
            bb:paintRect(x + half + i, top, 1, stroke, ink)
            bb:paintRect(x + half + i, top + height, 1, stroke, ink)
        end
    end
end

local function headphones(bb, x, y, size, ink)
    local radius = floor(size / 2) - 2
    local stroke = max(1, round(size * 0.085))
    local previous = 0
    for dx = -radius, radius do
        local rise = round(math.sqrt(radius * radius - dx * dx))
        bb:paintRectRGB32(x + radius + 2 + dx, y + radius - max(rise, previous), 1,
            stroke + math.abs(rise - previous), ink)
        previous = rise
    end
    local cup = max(2, round(size * 0.20))
    local line = y + radius - stroke
    local corners = has_rounded and not BB.isColor8(ink) and roundedBuffer(bb) or bb
    corners:paintRoundedRectRGB32(x + 2, line, cup, size - radius, ink, stroke)
    corners:paintRoundedRectRGB32(x + size - 2 - cup, line, cup, size - radius, ink, stroke)
end

local function textWidget(value, face, w, ink)
    return Text:new{ text = value, face = face, fgcolor = ink, padding = 0,
        max_width = w, auto_para_direction = true }
end

local trailing_words = { ["and"] = true, the = true, a = true, ["in"] = true,
    ["or"] = true, to = true, of = true, de = true, la = true, y = true }

local function wrap(value, face, w, balance)
    if not value then return {} end
    local probe = textWidget(value, face, w)
    local function measure(s)
        probe:setText(s)
        return probe:getWidth(), not probe:isTruncated()
    end
    local lines, rest = {}, value
    for row = 1, 2 do
        local _, fits = measure(rest)
        if fits then
            lines[row] = rest
            break
        end
        local suffix = row == 2 and "…" or ""
        local ends = {}
        for next_char in rest:gmatch("()[^\128-\191]") do
            ends[#ends + 1] = next_char - 1
        end
        ends[#ends + 1] = #rest
        local lo, hi = 1, #ends
        while lo < hi do
            local mid = floor((lo + hi + 1) / 2)
            local _, within = measure(rest:sub(1, ends[mid]) .. suffix)
            if within then lo = mid else hi = mid - 1 end
        end
        local segment = rest:sub(1, ends[lo])
        if rest:sub(#segment + 1, #segment + 1) ~= " " then
            segment = segment:match("^(.*) %S*$") or segment
        end
        segment = segment:gsub("%s+$", "")
        local head, tail = segment:match("^(.*) (%S+)$")
        if tail and trailing_words[tail:lower()] then segment = head end
        if segment == "" and row == 1 then
            lines[row] = "…"
            break
        end
        lines[row] = (row == 2 and segment:gsub("[,;:]$", "") or segment) .. suffix
        rest = rest:sub(#segment + 1):gsub("^%s+", "")
    end
    if balance and lines[2] and not lines[2]:match("…$") then
        while measure(lines[2]) < measure(lines[1]) * 0.58 do
            local first, word = lines[1]:match("^(.* .*) (%S+)$")
            if not first then break end
            local second = word .. " " .. lines[2]
            local _, fits = measure(second)
            if not fits then break end
            lines[1], lines[2] = first, second
        end
    end
    probe:free()
    return lines
end

local function labels(bb, x, y, w, h, scale, title, author, audio_time, ink, title_ink, byline, rule)
    local dpi = Screen:scaleBySize(1000) / 1000
    local function font(name, size)
        return Font:getFace(name, max(1 / dpi, (round(size * scale) - 0.5) / dpi))
    end
    local regular, serif = "noto/NotoSans-Regular.ttf", "noto/NotoSerif-BoldItalic.ttf"
    local count = select(2, title:gsub("[^\128-\191]", ""))
    local title_size, author_size, title_face, author_face, width
    local titles, authors, title_step, author_step, gap, author_gap, height
    local time_size, time_gap = 31, 18
    local time_face, time_space, show_time
    repeat
        width = min(w, round(812 * scale))
        author_size = 42
        author_face = font(regular, author_size)
        authors = wrap(author, author_face, width, true)
        local has_long_byline = #authors == 2
        if has_long_byline then
            author_size = 39
            author_face = font(regular, author_size)
            authors = wrap(author, author_face, width, true)
        end
        title_size = count <= 12 and 83 or count <= 22 and 70 or 60
        title_face = font(serif, title_size)
        titles = wrap(title, title_face, width)
        if #titles == 2 and has_long_byline then
            title_size = 55
            title_face = font(serif, title_size)
            titles = wrap(title, title_face, width)
        end
        local busy = #titles + #authors == 4
        title_step, author_step = round(title_size * 1.22), round(author_size * 1.28)
        gap, author_gap = busy and 49 or 71, busy and 17 or 24
        height = 36 + gap + title_size + (#titles - 1) * title_step
        if #authors > 0 then height = height + author_gap + author_size + (#authors - 1) * author_step end
        show_time = false
        if audio_time and round(32 * scale) >= 8 then
            time_face, time_space = font(regular, time_size), round(46 * scale)
            if width > time_space + 1 then
                local probe = textWidget(audio_time, time_face, width - time_space, ink)
                show_time = not probe:isTruncated()
                probe:free()
            end
            if show_time then height = height + time_gap + time_size end
        end
        if (height + 28) * scale <= h then break end
        scale = h / (height + 29)
    until false

    local function draw(text, face, left, base, space, color)
        local widget = textWidget(text, face, space, color)
        local top = base - widget:getBaseline()
        if color:getR() == color:getG() and color:getG() == color:getB() then
            widget:paintTo(bb, left, top)
        else
            -- TextWidget blits in grayscale. Use its glyphs as an alpha mask
            -- for the tint, with room for italic overhang and fallback glyphs.
            local size = widget:getSize()
            local pad = math.ceil(face.size / 4)
            local w, h = size.w + 2 * pad, size.h + 2 * pad
            local mask = BB.new(w, h, BB.TYPE_BB8)
            mask:fill(BB.COLOR_BLACK)
            widget.fgcolor = BB.COLOR_WHITE
            widget:paintTo(mask, pad, pad)
            bb:colorblitFromRGB32(mask, left - pad, top - pad, 0, 0, w, h, color)
            mask:free()
        end
        widget:free()
    end
    local top = y + (h - height * scale) / 2
    local caption_y, caption_x = round(top + 28 * scale), round(60 * scale)
    book(bb, x, caption_y - round(34 * scale), max(6, round(46 * scale)), ink)
    draw(_("Continue reading"), font("noto/NotoSans-Bold.ttf", 33), x + caption_x, caption_y,
        max(1, width - caption_x), ink)
    bb:paintRectRGB32(x, round(top + (36 + gap * 0.48) * scale),
        min(width, max(1, round(113 * scale))), max(1, round(3 * scale)), rule)
    local baseline = top + (36 + gap + title_size * 0.81) * scale
    for row, value in ipairs(titles) do
        draw(value, title_face, x, round(baseline + (row - 1) * title_step * scale), width, title_ink)
    end
    baseline = baseline + ((#titles - 1) * title_step + title_size * 0.19 + author_gap + author_size * 0.82) * scale
    for row, value in ipairs(authors) do
        draw(value, author_face, x, round(baseline + (row - 1) * author_step * scale), width, byline)
    end
    if show_time then
        local time_base = round(top + (height - time_size * 0.19) * scale)
        local size = round(32 * scale)
        headphones(bb, x, time_base - round(size * 0.84), size, byline)
        draw(audio_time, time_face, x + time_space, time_base, width - time_space, byline)
    end
end

-- Paint each shade once so faint bands survive blitter rounding. With `power`
-- the shade thins out at once from the edge, instead of staying dark beside it.
local function ambient(bb, x, y, w, h, radius, blur, drop, strength, power)
    local blend = Screen.night_mode and bb.lightenRect or bb.darkenRect
    local function inset(row, height, r)
        local d = max(0, r - min(row + 0.5, height - row - 0.5))
        return round(r - math.sqrt(r * r - d * d))
    end
    local bands = max(1, min(16, blur))
    local layers = {}
    for band = bands - 1, 0, -1 do
        local spread = round(blur * band / bands)
        local t = 1 - band / bands
        layers[#layers + 1] = { spread = spread, top = drop - spread, height = h + 2 * spread,
            alpha = strength * (power and t ^ power or t * t * (3 - 2 * t)) }
    end
    local row, last = layers[1].top, drop + h + layers[1].spread
    local straight_top, straight_end = drop + radius, h - radius
    while row < last do
        local rows = row >= straight_top and row < straight_end and straight_end - row or 1
        local edge = row >= 0 and row < h and inset(row, h, radius) or nil
        local previous, alpha
        local function sides(left, right, opacity)
            if right > left then
                blend(bb, x + left, y + row, right - left, rows, opacity)
                blend(bb, x + w - right, y + row, right - left, rows, opacity)
            end
        end
        for _, layer in ipairs(layers) do
            if row >= layer.top and row < layer.top + layer.height then
                local trim = inset(row - layer.top, layer.height, radius + layer.spread) - layer.spread
                trim = edge and min(edge, trim) or trim
                if previous then
                    trim = max(previous, trim)
                    sides(previous, trim, alpha)
                end
                previous, alpha = trim, layer.alpha
            end
        end
        if previous then
            if edge then
                sides(previous, edge, alpha)
            else
                blend(bb, x + previous, y + row, w - 2 * previous, rows, alpha)
            end
        end
        row = row + rows
    end
end

local function place(widget, x, y, w, h)
    local d = widget.dimen or Geom:new{}
    d.x, d.y, d.w, d.h = x, y, w, h
    widget.dimen = d
end

local function fineCoverEdge(bb, x, y, w, h, dx, dy, scale, ink)
    local width = max(1, round(scale * 2))
    local taper = max(1, round(scale * 14))
    local rgb = ink:getColorRGB32()
    local function edge(left, top, span, rows, alpha)
        bb:blendRectRGB32(left, top, span, rows, BB.ColorRGB32(rgb.r, rgb.g, rgb.b, round(alpha * 255)))
    end
    for row = 0, h - 1 do
        local t = min(1, row / taper, (h - 1 - row) / taper)
        if t > 0 then edge(x - width, y + row, width, 1, 0.30 * t * t * (3 - 2 * t)) end
    end
    for col = 0, w - 1 do
        local t = min(1, col / taper)
        local corner = max(0, (col - w * 0.78) / (w * 0.22))
        local alpha = (0.33 + 0.08 * corner * corner) * t * t * (3 - 2 * t)
        if alpha > 0 then edge(x + col, y + h, 1, 1, alpha) end
    end
    for col = 0, dx - 1 do
        local t = 1 - col / dx
        edge(x + w + col, y + h - floor(col * dy / dx), 1, 1, 0.41 * t * t * (3 - 2 * t))
    end
end

function M.paint(item, bb, x, y)
    item._fern_current_painted = false
    local theme = package.loaded.kobo_theme or package.loaded.kobo_theme_fallback
    local underline = item._underline_container
    local center = underline and underline[1]
    local frame = item._storyteller_frame or (center and center[1])
    local art = frame and frame[1]
    local source = art and art._bb
    local w, h = item.width, item.height
    if not (theme and item.entry and source and w and h) or item.is_directory
            or w < 100 or h < 48 then return false end
    local title, author = metadata(item, frame)
    if not title then return false end
    -- A kept cover is already fitted: measure the artwork it was made from.
    local fitted = art._fern_current_fit
    if not (fitted and rawequal(fitted.source, source)) then fitted = nil end
    local sw = fitted and fitted.source_w or source:getWidth()
    local sh = fitted and fitted.source_h or source:getHeight()
    if sw < 1 or sh < 1 then return false end

    -- The Home grid supplies the Midway card's bounds. Keep the full
    -- binding inside its 82% height, including the fore edge and top.
    local scale = min(w / 1196, h / 260)
    local finish_scale = min(w / 1196, h / 414)
    local right = round(h * 0.09)
    local padding = round(63 * scale)
    local hardcover = item.menu and item.menu._fern_hardcover
    local available_w, available_h = w * 0.40, h - 2 * right
    local dx, dy = 0, 0
    if hardcover then
        available_w, available_h = round(available_w), round(available_h)
        dx, dy = hardcover.depth(available_w, available_h)
    end
    local ratio = min((available_w - dx) / sw, (available_h - dy) / sh)
    if ratio <= 0 then return false end
    local cw, ch = max(1, round(sw * ratio)), max(1, round(sh * ratio))
    local progress = package.loaded.fern_home_progress
    local cover = fit(theme, art, source, cw, ch)
    if not cover then return false end
    local cx, cy = x + w - right - cw - dx, y + dy + floor((h - ch - dy) / 2)
    local rgb = Screen:isColorEnabled() and bb:getType() == BB.TYPE_BBRGB32
    local fill, ink, title_ink, byline, rule = colors(theme, cover.palette, rgb)
    local radius = round(25 * finish_scale)
    ambient(bb, x, y, w, h, radius, round(32 * finish_scale), round(4 * finish_scale), 0.13)
    if rgb then
        local corners = has_rounded and roundedBuffer(bb) or bb
        corners:paintRoundedRectRGB32(x, y, w, h, fill, radius)
    else
        bb:paintRoundedRect(x, y, w, h, fill, radius)
    end
    labels(bb, x + padding, y, cx - x - 2 * padding, h, scale, title, author,
        item.entry._fern_audio_time_left, ink, title_ink, byline, rule)
    local blit = Screen.sw_dithering and bb.ditherblitFrom or bb.blitFrom
    local blur, drop = round(35 * finish_scale), round(4 * finish_scale)
    ambient(bb, cx, cy - dy, cw + dx, ch + dy, 0, blur, drop, 0.12, 2.2)
    if dx > 0 and dy > 0 then
        -- The slanted corners of the binding leave these two squares uncovered:
        -- each gets the shade beside it, which is fainter above the book.
        local blend = Screen.night_mode and bb.lightenRect or bb.darkenRect
        local function beside(distance) return 0.12 * max(0, 1 - distance / max(1, blur)) ^ 2.2 end
        blend(bb, cx, cy - dy, dx, dy, beside(drop))
        blend(bb, cx + cw, cy + ch - dy, dx, dy, beside(blur / 16))
    end
    local card_luma = theme.luma({ fill:getR(), fill:getG(), fill:getB() })
    if Screen.night_mode then card_luma = 255 - card_luma end
    if card_luma < 90 then
        fineCoverEdge(bb, cx, cy, cw, ch, dx, dy, finish_scale, byline)
    end
    if hardcover then hardcover.back(bb, cx, cy, cw, ch, dx, dy) end
    blit(bb, cover.bitmap, cx, cy, 0, 0, cw, ch)
    if Screen.night_mode then bb:invertRect(cx, cy, cw, ch) end
    if frame.dim then bb:lightenRect(cx, cy, cw, ch) end
    if hardcover then hardcover.front(bb, cx, cy, cw, ch, dx, dy) end

    -- Gesture ranges hold the original geometry by reference. The grid
    -- also uses the frame for the selection mark and the download badge.
    place(item, x, y, w, h)
    if underline then place(underline, x, y, w, h) end
    if center then place(center, x, y, w, h) end
    place(frame, cx, cy, cw, ch)
    if progress and progress.paintCurrentBook then
        local ok, err = pcall(progress.paintCurrentBook, item, bb, { x = cx, y = cy, w = cw, h = ch },
            dx > 0 and dy or nil)
        if not ok and progress._warn then progress._warn(err) end
    end
    item._fern_current_painted = true
    return true
end

return M
