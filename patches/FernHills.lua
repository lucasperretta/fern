-- Display only. Nothing here enters book metadata, picture lookup or export.
if package.loaded.fern_hills then return package.loaded.fern_hills end
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local M = {}
local floor, min, max = math.floor, math.min, math.max
local function round(x) return floor(x + 0.5) end
local title_font, author_font = "NotoSans-Bold.ttf", "NotoSans-Regular.ttf"

local function clean(text)
    if type(text) ~= "string" then return end
    if text:find("[\128-\255]") then text = require("util").fixUtf8(text, "") end
    -- Book information adds BD.auto isolates to each field. XText sets
    -- direction here, and those wrappers must not change the title hash.
    text = text:gsub("\u{2068}(.-)\u{2069}", "%1")
    return text:gsub("%s+", " "):match("^%s*(.-)%s*$"):match(".+")
end

function M.name(title, path)
    local file = clean(path) or ""
    file = file:match("[^/]+$") or file
    local name = clean(title)
    local stem, ext = file:match("^(.+)%.(%w+)$")
    if stem and ext:find("%a") then stem = clean(stem) else stem = file end
    if name and name ~= file and name ~= stem then return name end
    return clean((stem or file):gsub("_+", " ")) or file
end

-- Read the shipped TeX patterns only for words too wide even at the floor.
-- Do not change CREngine's language, active dictionary or open document.
local languages
local function dictionary(lang)
    if not lang then return end
    if not languages then
        local f = io.open("data/hyph/languages.json", "r")
        if not f then return end
        local text = f:read("*a")
        f:close()
        languages = {}
        for _, entry in ipairs(require("json").decode(text)) do
            if entry.filename:match("%.pattern$") then
                languages[entry.language:lower()] = entry.filename
                for _, alias in ipairs(entry.aliases or {}) do languages[alias:lower()] = entry.filename end
            end
        end
    end
    local key = lang:lower():gsub("_", "-")
    return languages[key] or languages[key:match("^[^-]+")]
end

-- Index the last dictionary by its letters. Covers in the same language can
-- match just the substrings of each word without reopening or scanning the file.
local indexed_file, indexed_patterns, longest
local function patternsFor(file)
    if file == indexed_file then return indexed_patterns end
    local f = io.open("data/hyph/" .. file, "r")
    if not f then return end
    local contents = f:read("*a")
    f:close()
    local patterns, limit = {}, 0
    for pattern in contents:gmatch("<pattern>(.-)</pattern>") do
        local letters = pattern:gsub("%d", "")
        if letters ~= "" then
            local previous = patterns[letters]
            patterns[letters] = previous and previous .. "\n" .. pattern or pattern
            limit = max(limit, #letters)
        end
    end
    indexed_file, indexed_patterns, longest = file, patterns, limit
    return patterns
end

-- Highest weight at a boundary wins. Odd weights permit a break.
local function weights(word, file)
    local scores = {}
    local patterns = file and patternsFor(file)
    if not patterns then return scores end
    local char_pattern = require("util").UTF8_CHAR_PATTERN
    local padded, boundary = " " .. word .. " ", -1
    for first in padded:gmatch("()[^\128-\191]") do
        for last = first, min(#padded, first + longest - 1) do
            local matches = patterns[padded:sub(first, last)]
            if matches then
                for pattern in matches:gmatch("[^\n]+") do
                    local pos = boundary
                    for c in pattern:gmatch(char_pattern) do
                        local weight = tonumber(c)
                        if weight then scores[pos] = max(scores[pos] or 0, weight)
                        else pos = pos + 1 end
                    end
                end
            end
        end
        boundary = boundary + 1
    end
    return scores
end

local vowels = {}
for c in ("aeiouyáéíóúüäöàèìòùâêîôûãõаеёиоуыэюя"):gmatch("[^\128-\191][\128-\191]*") do vowels[c] = true end

local function onset(a, b)
    local pair = a .. b
    return pair:match("^[bcdfgkpt][lr]$") or pair:match("^s[ptk]$") or pair:match("^[cspt]h$")
end

-- Fit a compound in the same face as the final text. Keep at least three
-- letters on each side. Leave character wrapping and bidi shaping to XText.
function M.split(word, lang, fits, patterns)
    local util = require("util")
    local chars = util.splitToChars(word)
    if #chars < 6 or fits(word) then return word end
    -- Only use the syllable fallback for words in the alphabets it knows.
    -- Other scripts need an actual pattern match. Leave numbers to XText.
    local fallback = true
    for _, c in ipairs(chars) do
        if #c == 1 then
            if not c:match("%a") then return word end
        elseif not (c >= "À" and c <= "ɏ" or c >= "Ѐ" and c <= "ӿ") then
            if util.isCJKChar(c) then return word end
            fallback = false
        end
    end
    local lower = word:lower()
    if word:find("[\128-\255]") then
        local ok, utf8 = pcall(require, "ffi/utf8proc")
        if ok then lower = utf8.lowercase(word, false) end
    end
    local letters = util.splitToChars(lower)
    if #letters ~= #chars then return word end
    patterns = patterns or {}
    local scores = patterns[lower] or weights(lower, dictionary(lang))
    patterns[lower] = scores
    if not fallback and not next(scores) then return word end
    local lines, start = {}, 1
    while #chars - start >= 5 and (start == 1 or not fits(table.concat(chars, "", start))) do
        local best, rank
        for i = start + 2, #chars - 3 do
            -- Without dictionary guidance, prefer a closed syllable followed
            -- by a new onset. Keep common consonant groups together.
            local a, b, c = letters[i], letters[i+1], letters[i+2]
            local value = (scores[i] or 0) % 2 == 1 and 5
                or not vowels[a] and not vowels[b] and a ~= b and not onset(a, b)
                    and (vowels[c] or onset(b, c)) and 4
                or vowels[a] and not vowels[b] and vowels[c] and 3
                or not vowels[a] and vowels[b] and 2 or 1
            if (fallback or value == 5) and (not rank or value >= rank) then
                if not fits(table.concat(chars, "", start, i) .. "-") then break end
                best, rank = i, value
            end
        end
        if not best then break end
        lines[#lines+1] = table.concat(chars, "", start, best) .. "-"
        start = best + 1
    end
    lines[#lines+1] = table.concat(chars, "", start)
    return table.concat(lines, "\n")
end

-- Measure wrapped lines without allocating or painting a bitmap for each
-- trial. Only the winning size goes through the full TextBoxWidget layout.
local function measure(box)
    return { w = box.width, h = box:getTextHeight() + (box.line_glyph_extra_height or 0) }
end
local function skipPaint() end

local function text(bb, value, font, ink, paper, x, y, w, h, cap, minimum, lang, extra_room)
    if not value then return end
    local Screen, Font = require("device").screen, require("ui/font")
    local Box = require("ui/widget/textboxwidget")
    x, y, w, h = round(x), round(y), max(1, round(w)), round(h)
    -- A short title stays centered in its usual place. When no author
    -- is present a long title can continue into the unused lines below.
    local centered = h
    if extra_room then h = round(extra_room) end
    local scale = Screen:scaleBySize(100) / 100
    local lo = math.ceil(minimum / scale)
    while Screen:scaleBySize(lo) < minimum do lo = lo + 1 end
    local hi, smallest = max(lo, round(cap / scale)), lo
    local function make(n, probe, clip)
        return Box:new{ text = value, face = Font:getFace(font, n), width = w, alignment = "left",
            auto_para_direction = true, lang = lang, fgcolor = ink, bgcolor = paper, line_height = 0.23,
            height = clip, height_adjust = true, height_overflow_show_ellipsis = true,
            _updateLayout = probe and skipPaint or nil, getSize = probe and measure or nil }
    end
    -- The author and short titles often fit at the cap. Keep the measured
    -- winner so XText does not have to shape it again for the paint.
    local best, extra, split
    local function try(n)
        local box = make(n, true)
        if n == smallest then extra, split = box.line_glyph_extra_height or 0, box.has_split_inside_word end
        if box:getSize().h <= h and not box.has_split_inside_word then
            if best then best:free() end
            best, lo = box, n + 1
        else
            box:free()
            hi = n - 1
        end
    end
    if font == author_font or #value <= 12 then try(hi) end
    while lo <= hi do try(floor((lo + hi) / 2)) end
    if not best and split then
        local original, patterns = value, {}
        local Text = require("ui/widget/textwidget")
        lo, hi = smallest, max(smallest, round(cap / scale))
        while lo <= hi do
            local n = floor((lo + hi) / 2)
            local face = Font:getFace(font, n)
            local function fits(s)
                local probe = Text:new{ text = s, face = face, padding = 0, auto_para_direction = true, lang = lang }
                local width = probe:getWidth()
                probe:free()
                return width <= w
            end
            value = original:gsub("%S+", function(word) return M.split(word, lang, fits, patterns) end)
            if value == original then
                if not next(patterns) then break end
                hi = n - 1
            else
                try(n)
            end
        end
    end
    local box = best or make(smallest, false, max(1, h - (extra or 0)))
    if best then box._updateLayout, box.getSize = nil, nil end
    local px, height = box.face.size, box:getSize().h
    if height <= h then box:paintTo(bb, x, y + floor(((height <= centered and centered or h) - height) / 2)) end
    box:free()
    return px
end

-- Leave the title used for the colors alone. Omit an unsupported emoji
-- only if the title still has text, checking the same fallbacks as XText.
local function printable(title)
    if not title:find("\240\159") and not title:find("\226[\152-\159]") then return title end
    local face = require("ui/font"):getFace(title_font, 12)
    local codepoint = require("ffi/util").utf8charcode
    local changed, has_text
    local label = title:gsub(require("util").UTF8_CHAR_PATTERN, function(c)
        local cp = codepoint(c)
        if cp >= 0x1F000 and cp <= 0x1FAFF or cp >= 0x2600 and cp <= 0x27BF then
            local i = 0
            while true do
                local font = face.getFallbackFont(i)
                if not font then break end
                if font.ftsize:hasGlyph(cp) then return c end
                i = i + 1
            end
            changed = true
            return ""
        elseif c:match("%w") or cp >= 0xC0 and cp ~= 0x200D and cp ~= 0xFE0F then
            has_text = true
        end
    end)
    return changed and has_text and clean(label) or title
end

-- The same 17 outlines recur on a shelf. Share only the run lengths
-- at the last size, never pixels or metadata from another book.
local outlines = {}
local function hills(bb, w, h, phase, far, near)
    if outlines.w ~= w or outlines.h ~= h then outlines = { w = w, h = h } end
    local runs = outlines[phase]
    if not runs then
        runs = {}
        outlines[phase] = runs
        local z = phase / 17
        for layer = 1, 2 do
            local last
            for x = 0, w - 1 do
                local t = x / w
                local y = layer == 1 and round((.835 + .058 * math.sin((t * 1.5 + z) * math.pi)) * h)
                    or round((.941 - .057 * math.sin((t * 1.26 + .47 - z) * math.pi)) * h)
                if y ~= last then
                    runs[#runs+1], runs[#runs+2] = x, y
                    last = y
                end
            end
        end
    end
    local color = far
    for i = 1, #runs, 2 do
        local x, y, right = runs[i], runs[i+1], runs[i+2]
        bb:paintRectRGB32(x, y, (right and right > 0 and right or w) - x, h - y, color)
        if right == 0 then color = near end
    end
end

local function draw(title, author, w, h, lang)
    local BB = require("ffi/blitbuffer")
    local theme = package.loaded.kobo_theme or package.loaded.kobo_theme_fallback or dofile(dir .. "KoboTheme.lua")
    local seed = 7
    for i = 1, #title do seed = (seed * 131 + title:byte(i)) % 1000003 end
    local p
    if theme.hills then
        p = theme.hills[1 + floor(seed / 256) % #theme.hills]
    else
        local tokens = theme.resolved()
        p = { tokens.tint, tokens.ink, tokens.muted, tokens.accent }
    end
    local function rgb(c)
        if type(c) == "table" then return BB.ColorRGB32(c[1], c[2], c[3], 255) end
        return BB.ColorRGB32(floor(c / 65536) % 256, floor(c / 256) % 256, c % 256, 255)
    end
    local bg, ink, far, near = rgb(p[1]), rgb(p[2]), rgb(p[3]), rgb(p[4])
    local bb = BB.new(w, h, BB.TYPE_BBRGB32)
    bb:paintRectRGB32(0, 0, w, h, bg)
    local px = text(bb, printable(title), title_font, ink, bg, (w <= 90 and .105 or .126)*w, (w < 100 and .06 or .19)*h,
        (w <= 90 and .86 or .806)*w, (w < 100 and .55 or author and .43 or .57)*h, .169*w, w < 125 and 14 or 18, lang,
        w < 100 and not author and .70*h)
    if author then
        text(bb, author, author_font, ink, bg, .125*w, .623*h, .8*w, max(20, .155*h),
            min(px - 2, .089*w), min(w < 125 and 12 or 15, px - 2), lang)
    end
    hills(bb, w, h, seed % 17, far, near)
    return bb
end

function M.face(title, author, w, h, lang, path)
    return draw(M.name(title, path), clean(author), max(1, floor(w)), max(1, floor(h)), clean(lang))
end

-- Paint at the bound size so small letters never have to be resampled.
local binding
function M.slot(title, author, w, h, lang, path)
    local dx, dy = 0, 0
    if G_reader_settings:nilOrTrue("library_hardcover") then
        binding = binding or dofile(dir .. "FernHardcover.lua")
        dx, dy = binding.depth(w, h)
    end
    local height = min(h - dy, round((w - dx) * 1.5))
    return M.face(title, author, min(w - dx, round(height * 2 / 3)), height, lang, path)
end

-- Only Home borrows from the three-page cache. Its stamp never matches a
-- file or index row. A title or author change replaces the previous face.
function M.key(entry, look)
    return "hills|" .. (entry.path or entry.storyteller_uuid or entry.text or "") .. "|" .. look
end

function M.grid(entry, info, w, h, cache, look, spine, dx, dy, ahead)
    local book = entry.storyteller_book or entry.storyteller_cover_book or {}
    info = info or {}
    local local_meta = not info.ignore_meta and info or {}
    local fields = not info.ignore_meta and entry or {}
    local title = M.name(clean(local_meta.title) or clean(book.title) or clean(fields.title), entry.path or entry.file or entry.text)
    local author = clean(local_meta.authors) or clean(book.author) or clean(fields.author)
    local lang = clean(local_meta.language) or clean(book.language) or clean(fields.language)
    local key, stamp, keep
    if cache then
        local screen = require("device").screen
        key = M.key(entry, look)
        stamp = table.concat({ "1", title_font, author_font, screen:scaleBySize(100), w, h,
            tostring(screen.night_mode), title, author or "", lang or "" }, "\0")
        local hit = cache.find(key, stamp, ahead)
        if hit then return hit.bb, true end
        keep = cache.reserve()
        if ahead and not keep then return end
    end
    local bb = draw(title, author, w, h, lang)
    -- Bake the hinge into the positive face. The paper and boards behind
    -- it depend on the active theme, and the ledge belongs to the row.
    if spine then spine.front(bb, 0, 0, w, h, dx, dy, true) end
    if keep then cache.keep({ key = key, stamp = stamp }, bb, {}, ahead) end
    return bb, keep
end

package.loaded.fern_hills = M
return M
