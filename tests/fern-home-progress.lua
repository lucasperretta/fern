-- LuaJIT tests/fern-home-progress.lua <patches directory>
-- run-host: {patches}
-- Host checks for Home's reading-progress marks (R70,
-- patches/2-fern-home-progress.lua): both settings off by default draw
-- nothing; bar A under the cover (its white seam, light track and
-- fill-colored outer edge, rounded corners under rounded covers) and bar B inside it at their geometry with no text; the
-- percentage bubble's text, check mark and placement with and without bar B;
-- colors (the Fern palette by default, fixed greens, night, grayscale); the
-- progress painted only from the book list's cache, misses read in small
-- batches after the paint; refresh regions that cover bar A's old and new
-- place; room kept under every row; the mask cache; the hooks and the
-- Settings › Library menu. The blitter is a recording stub:
-- tests/menu-render/scene-home-progress.lua renders the real pixels.
local patches = assert(arg[1], "usage: luajit tests/fern-home-progress.lua patches")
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
-- A section that stops on an error counts as one failure; the rest still run.
local function section(fn)
    local ok, err = pcall(fn)
    if not ok then check(false, "section stopped: " .. tostring(err)) end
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
}

local screen = { night_mode = false, color = true }
function screen:isColorEnabled() return self.color end
function screen:scaleBySize(px) return math.ceil(px * 1264 / 600) end
function screen:getWidth() return 1264 end
function screen:getHeight() return 1680 end
mods["device"] = { screen = screen }
mods["gettext"] = setmetatable({}, { __call = function(_, text) return text end })

local BB = { TYPE_BB8 = 1, allocated = 0 }
function BB.Color8(v) return { gray = v } end
function BB.ColorRGB32(r, g, b, a) return { r = r, g = g, b = b, a = a } end
function BB.new(w, h, kind)
    BB.allocated = BB.allocated + 1
    local m = { w = w, h = h, kind = kind, px = {} }
    function m:fill(c) self.base = c.gray end
    function m:setPixel(x, y, c)
        assert(x >= 0 and y >= 0 and x < self.w and y < self.h, "mask pixel inside the mask")
        self.px[y * self.w + x] = c.gray
    end
    function m:get(x, y) return self.px[y * self.w + x] or self.base end
    function m:free() self.freed = true end
    return m
end
mods["ffi/blitbuffer"] = BB

local texts = {}
mods["ui/font"] = {
    getFace = function(_, name, size) return { name = name, size = math.ceil(size * 1264 / 600) } end,
    getAdjustedFace = function(_, face, bold) return face, bold end,
}
mods["ui/rendertext"] = {
    sizeUtf8Text = function(_, x, width, face, text) return { x = 8 * #text } end,
    getGlyph = function() return { t = 11 } end,
    renderUtf8Text = function(_, bb, x, baseline, face, text, kerning, bold, color)
        texts[#texts + 1] = { x = x, baseline = baseline, text = text, color = color, bold = bold, size = face.size }
        return 8 * #text
    end,
}

local registered = {}
mods["userpatch"] = {
    registerPatchPluginFunc = function(name, fn) registered[#registered + 1] = { name = name, fn = fn } end,
}
mods["kobo_reader_chrome"] = { homePath = function() return "/books" end }

-- The book list's session cache, as ui/widget/booklist keeps it.
local infos, reads = {}, 0
local BookList = { book_info_cache = {} }
function BookList.hasBookInfoCache(file)
    local info = BookList.book_info_cache[file]
    return info ~= nil and (info.been_opened == false or info.status ~= nil)
end
function BookList.getBookInfo(file)
    reads = reads + 1
    if not BookList.hasBookInfoCache(file) then
        BookList.book_info_cache[file] = infos[file] or { been_opened = false }
    end
    return BookList.book_info_cache[file]
end
mods["ui/widget/booklist"] = BookList

-- UIManager: tasks run by hand, dirty regions recorded.
local UI = { tasks = {}, dirty = {} }
function UI:nextTick(fn) self.tasks[#self.tasks + 1] = fn end
function UI:scheduleIn(_, fn) self.tasks[#self.tasks + 1] = fn end
function UI:setDirty(widget, refresh)
    local mode, region, dither = refresh, nil, nil
    if type(refresh) == "function" then mode, region, dither = refresh() end
    self.dirty[#self.dirty + 1] = { widget = widget, mode = mode, region = region, dither = dither }
end
local function tick()
    local due = UI.tasks
    UI.tasks = {}
    for _, fn in ipairs(due) do fn() end
    return #due
end
mods["ui/uimanager"] = UI
mods["ui/geometry"] = { new = function(_, t) return t end }
local ImageWidget = {}
mods["ui/widget/imagewidget"] = ImageWidget

local function target()
    local t = { ops = {} }
    function t:colorblitFromRGB32(m, x, y, ox, oy, w, h, c)
        self.ops[#self.ops + 1] = { kind = "blit", mask = m, x = x, y = y, ox = ox, oy = oy, w = w, h = h, rgb = c }
    end
    function t:colorblitFrom(m, x, y, ox, oy, w, h, c)
        self.ops[#self.ops + 1] = { kind = "blit", mask = m, x = x, y = y, ox = ox, oy = oy, w = w, h = h, gray = c }
    end
    function t:paintRectRGB32(x, y, w, h, c)
        self.ops[#self.ops + 1] = { kind = "rect", x = x, y = y, w = w, h = h, rgb = c }
    end
    function t:paintRect(x, y, w, h, c)
        self.ops[#self.ops + 1] = { kind = "rect", x = x, y = y, w = w, h = h, gray = c }
    end
    return t
end

local M = dofile(patches .. "2-fern-home-progress.lua")
check(mods.fern_home_progress == M, "the module is published for the render scene")
eq(#registered, 1, "one plugin hook")
eq(registered[1] and registered[1].name, "coverbrowser", "the hook waits for the cover browser")

local function reset()
    for k in pairs(store) do store[k] = nil end
    texts = {}
    screen.night_mode, screen.color = false, true
    BookList.book_info_cache, infos, reads = {}, {}, 0
    UI.tasks, UI.dirty = {}, {}
end
local function rgb(c) return c and c.r and ("#%02x%02x%02x"):format(c.r, c.g, c.b) end

local cover = { x = 100, y = 200, w = 212, h = 318 }   -- a 5 x 4 Home cover
local half = { part = 0.5, done = false }

-- ── Defaults: off draws nothing ─────────────────────────────────────────
reset()
eq(M.barStyle(), "off", "bar off by default")
eq(M.bubbleOn(), false, "percentage off by default")
eq(M.active(), false, "nothing active by default")
section(function()
    local bb = target()
    eq(M.paint(bb, cover, half, { room = 30 }), nil, "default: paint returns nothing")
    eq(#bb.ops, 0, "default: nothing painted")
    eq(#texts, 0, "default: no text")
end)
store[M.BAR_SETTING] = "nonsense"
eq(M.barStyle(), "off", "an unknown bar value reads as off")

-- ── Bar A: under the cover ──────────────────────────────────────────────
-- Bar A is painted as masks over its box (from `r` rows above the seam to
-- its bottom): the white seam, the edge in the fill color, then the body,
-- its read columns in the fill and the rest in the light track.
local function underOps(bb)
    local all = bb.ops
    local ops = { all = all, seam = all[1], edge = all[2] }
    for k = 3, #all do
        local op = all[k]
        if op.ox == 0 and all[2] and rgb(op.rgb) == rgb(all[2].rgb) then ops.fill = op else ops.track = op end
    end
    return ops
end
local SEAM, EDGE, BODY = M.SEAM, M.EDGE, M.BODY
local SAGE_TRACK = "#e8efec" -- #176343 mixed 90 % toward white
reset()
store[M.BAR_SETTING] = "under"
section(function()
    local bb = target()
    local drawn = M.paint(bb, cover, half, { room = 30 })
    local l = drawn.under
    eq(l.x, 100, "A: left edge on the cover's")
    eq(l.y, 518, "A: touches the cover's bottom edge")
    eq(l.w, 212, "A: the cover's full width")
    eq(l.h, 8, "A: 8 px tall, seam and edge included")
    eq(l.r, 0, "A: square under a square cover")
    eq(#bb.ops, 4, "A: seam, edge, fill and track")
    local ops = underOps(bb)
    eq(rgb(ops.seam and ops.seam.rgb), "#ffffff", "A: a white seam first")
    eq(ops.seam and (ops.seam.x .. "," .. ops.seam.y .. "," .. ops.seam.w .. "," .. ops.seam.h), "100,518,212,8",
        "A: the seam blit covers the bar's box")
    local full = true
    for i = 0, 211 do
        if not (ops.seam and ops.seam.mask:get(i, 0) == 255) then full = false end
    end
    check(full, "A: the seam is the bar's whole top row, touching the cover")
    eq(ops.seam and ops.seam.mask:get(50, 1), 0, "A: the seam is 1 px")
    -- The edge: 1 px on the bar's outside (bottom and both sides), in the fill.
    eq(rgb(ops.edge and ops.edge.rgb), "#176343", "A: the edge in the fill color")
    eq(ops.edge and (ops.edge.x .. "," .. ops.edge.w .. "," .. ops.edge.ox), "100,212,0", "A: the edge spans the whole bar")
    local bottom, sides = true, true
    for i = 0, 211 do
        if not (ops.edge and ops.edge.mask:get(i, 7) == 255) then bottom = false end
    end
    for j = 1, 6 do
        if not (ops.edge and ops.edge.mask:get(0, j) == 255 and ops.edge.mask:get(211, j) == 255) then sides = false end
    end
    check(bottom, "A: the edge is the bar's whole bottom row")
    check(sides, "A: the edge runs down both sides under the seam")
    eq(ops.edge and ops.edge.mask:get(0, 0), 0, "A: the seam keeps the top corners")
    eq(ops.edge and ops.edge.mask:get(50, 6), 0, "A: the edge is 1 px")
    eq(ops.fill and (ops.fill.x .. "," .. ops.fill.w .. "," .. ops.fill.ox), "100,106,0", "A: fill columns at 50 %")
    eq(ops.track and (ops.track.x .. "," .. ops.track.w .. "," .. ops.track.ox), "206,106,106", "A: track after the fill")
    eq(ops.fill and ops.fill.mask:get(10, 1), 255, "A: the body starts under the seam")
    eq(ops.fill and ops.fill.mask:get(10, 0), 0, "A: the body leaves the seam alone")
    eq(ops.fill and ops.fill.mask:get(10, 6), 255, "A: the body reaches the edge")
    eq(ops.fill and ops.fill.mask:get(10, 7), 0, "A: the body leaves the edge alone")
    eq(ops.fill and ops.fill.mask:get(0, 3), 0, "A: the body leaves the side edge alone")
    eq(rgb(ops.fill and ops.fill.rgb), "#176343", "A: fill green (no theme loaded)")
    eq(rgb(ops.track and ops.track.rgb), SAGE_TRACK, "A: the track is the fill mixed 90 % toward white")
    eq(#texts, 0, "A: no text")
    check(drawn.inside == nil and drawn.bubble == nil, "A: nothing else")

    bb = target()
    M.paint(bb, cover, { part = 0, done = false }, { room = 30 })
    ops = underOps(bb)
    eq(ops.fill, nil, "A at 0 %: no fill")
    eq(ops.track and ops.track.w, 212, "A at 0 %: full-width track")
    check(ops.edge ~= nil, "A at 0 %: the edge outlines the empty track")
    bb = target()
    M.paint(bb, cover, { part = 0.001, done = false }, { room = 30 })
    eq(underOps(bb).fill and underOps(bb).fill.w, 1, "A just started: at least 1 px of fill")
    bb = target()
    M.paint(bb, cover, { part = 1, done = true }, { room = 30 })
    ops = underOps(bb)
    eq(ops.fill and ops.fill.w, 212, "A at 100 %: full-width fill")
    eq(ops.track, nil, "A at 100 %: no track")
    check(rgb(ops.seam and ops.seam.rgb) == "#ffffff", "A at 100 %: the seam still parts the fill from the cover")
    eq(#texts, 0, "A done: no text")

    eq(M.underLayout(cover, 0.5, 5).h, 5, "A: takes the room there is under the cover")
    eq(M.underLayout(cover, 0.5, 5).y, 518, "A: still under the cover")
    local tight = M.underLayout(cover, 0.5, 0)
    eq(tight.y, 510, "A: with no room it sits on the cover's bottom edge")
    eq(M.underLayout({ x = 0, y = 0, w = 286, h = 429 }, 0.5, 30).h, 8, "A: 8 px on a 4 x 3 cover")
    eq(M.underLayout({ x = 0, y = 0, w = 106, h = 159 }, 0.5, 30).h, 4, "A: half as tall on a half-width cover")
    local small = M.underClasses(20, 3, 0)
    eq(small[0][10] .. "," .. small[1][10] .. "," .. small[2][10], SEAM .. "," .. BODY .. "," .. EDGE,
        "A at its 3 px least: seam, body, edge")

    -- Under a rounded cover: the cover's cleared corners are filled in the
    -- bar's colors, the seam follows the corner's arc, the edge follows the
    -- outside, and the bar's own bottom corners are rounded with the same
    -- radius (capped at its height).
    local round = M.underLayout(cover, 0.5, 30, 9)
    eq(round.r, 9, "A rounded: the cover's radius")
    eq(round.y, 518, "A rounded: still touches the cover's bottom edge")
    local class = M.underClasses(round.w, round.h, round.r)
    eq(class[8][0], EDGE, "A rounded: the cleared corner's outer column is the edge")
    eq(class[8][1], BODY, "A rounded: inside the cleared corner, the bar's body")
    eq(class[8][5], SEAM, "A rounded: the seam follows the corner's arc")
    eq(class[8][6], nil, "A rounded: the cover's own pixels stay")
    eq(class[0][0], nil, "A rounded: above the corner's arc nothing is painted")
    eq(class[9][100], SEAM, "A rounded: the seam under the cover's straight edge")
    eq(class[9][0], EDGE, "A rounded: the edge goes on down the bar's side")
    eq(class[12][100], BODY, "A rounded: the body in the middle")
    eq(class[16][0], nil, "A rounded: the bar's bottom-left corner is rounded")
    eq(class[16][211], nil, "A rounded: the bar's bottom-right corner is rounded")
    eq(class[16][5], EDGE, "A rounded: the bar's bottom row is the edge")
    local arc = true
    for j = 9, 16 do
        for i = 0, 211 do
            local c = class[j][i]
            local out = (i == 0 or class[j][i - 1] == nil) or (i == 211 or class[j][i + 1] == nil)
                or (j == 16 or class[j + 1][i] == nil)
            if c == BODY and out then arc = false end
        end
    end
    check(arc, "A rounded: no body pixel touches the outside (the edge follows the rounded corners)")
    eq(class[8][211], EDGE, "A rounded: the right corner is filled too, its outer column the edge")
    bb = target()
    drawn = M.paint(bb, cover, half, { room = 30, radius = 9 })
    ops = underOps(bb)
    eq(ops.seam and (ops.seam.y .. "," .. ops.seam.h), "509,17", "A rounded: the masks start r rows above the seam")
    eq(drawn.under.y, 518, "A rounded: the bar itself starts at the cover's bottom edge")
    eq(M.underLayout(cover, 0.5, 0, 9).r, 0, "A on the cover (no room): no corner work")
end)

-- ── Bar B: inside the cover ─────────────────────────────────────────────
reset()
store[M.BAR_SETTING] = "inside"
section(function()
    local bb = target()
    local drawn = M.paint(bb, cover, half, {})
    local l = drawn.inside
    eq(l.x, 116, "B: 16 px from the left")
    eq(l.w, 180, "B: 16 px from both sides")
    eq(l.h, 10, "B: 10 px tall")
    eq(l.y + l.h, 518 - 16, "B: 16 px above the cover's bottom")
    eq(l.edge .. "," .. l.inset .. "," .. l.core, "1,1,6", "B: 1 px edge, 1 px inset, 6 px fill")
    eq(l.fill, 88, "B: fill is half of the 176 px inside")
    eq(#bb.ops, 3, "B: edge, frost, fill")
    eq(#texts, 0, "B: no text")
    local edge, frost, fill = bb.ops[1], bb.ops[2], bb.ops[3]
    for _, op in ipairs(bb.ops) do
        check(op.kind == "blit" and op.x == 116 and op.y == 492 and op.w == 180 and op.h == 10, "B: blit at the pill box")
    end
    eq(rgb(edge.rgb), "#000000", "B: edge black")
    eq(rgb(frost.rgb), "#ffffff", "B: frost white")
    eq(rgb(fill.rgb), "#176343", "B: fill green")
    eq(edge.mask:get(90, 0), math.floor(0.60 * 255 + 0.5), "B: edge is black at 60 % on the top row")
    eq(edge.mask:get(90, 5), 0, "B: no edge inside the track")
    eq(frost.mask:get(90, 0), 0, "B: the frost stays inside the edge")
    eq(frost.mask:get(90, 5), math.floor(0.78 * 255 + 0.5), "B: frost is white at 78 %")
    eq(fill.mask:get(40, 4), 255, "B: fill solid inside")
    eq(fill.mask:get(40, 1), 0, "B: fill 1 px inside the track (top)")
    eq(fill.mask:get(40, 8), 0, "B: fill 1 px inside the track (bottom)")
    eq(fill.mask:get(100, 4), 0, "B: fill stops at 50 %")
    check((fill.mask:get(2, 2) or 0) < 255, "B: the fill's left end is rounded")
    check((edge.mask:get(0, 0) or 0) < (edge.mask:get(90, 0) or 0), "B: the outer pill's ends are rounded")

    bb = target()
    M.paint(bb, cover, { part = 0, done = false }, {})
    eq(#bb.ops, 2, "B at 0 %: edge and frost only")
    eq(M.insideLayout(cover, 0.01).fill, 6, "B just started: the fill is at least a round dot")
    eq(M.insideLayout(cover, 1).fill, 176, "B at 100 %: the whole inside")
    eq(M.insideLayout({ x = 0, y = 0, w = 20, h = 30 }, 0.5), nil, "B: no bar on a tiny cover")
    local small = M.insideLayout({ x = 0, y = 0, w = 106, h = 159 }, 0.5)
    eq(small.x .. "," .. small.h .. "," .. small.core, "8,7,3", "B on a half-width cover: 8 px margin, 3 px fill, 1 px edge and inset")
    bb = target()
    M.paint(bb, cover, half, { selecting = true })
    eq(#bb.ops, 0, "B: hidden while selecting books")
end)

-- ── Colors ──────────────────────────────────────────────────────────────
local function hasColor(bb, hex)
    for _, op in ipairs(bb.ops) do if rgb(op.rgb) == hex then return true end end
    return false
end
reset()
store[M.BAR_SETTING] = "under"
section(function()
    screen.night_mode = true
    local bb = target()
    M.paint(bb, cover, half, { room = 30 })
    check(hasColor(bb, "#e89cbc"), "night: the fill is painted as its complement")
    eq(rgb(bb.ops[1].rgb), "#000000", "night: the white seam is painted as its complement")
    eq(rgb(bb.ops[2].rgb), "#e89cbc", "night: the edge is painted as the fill's complement")
    check(hasColor(bb, "#171013"), "night: the light track is painted as its complement")
    screen.night_mode, screen.color = false, false
    bb = target()
    M.paint(bb, cover, half, { room = 30 })
    local grays = {}
    for _, op in ipairs(bb.ops) do grays[op.gray and op.gray.gray or -1] = true end
    check(grays[math.floor(0.299 * 0x17 + 0.587 * 0x63 + 0.114 * 0x43 + 0.5)], "grayscale: the fill's luma")
    check(grays[255], "grayscale: the seam stays white")
    check(grays[math.floor(0.299 * 0xe8 + 0.587 * 0xef + 0.114 * 0xec + 0.5)], "grayscale: the light track's luma")
    screen.color = true

    M._setTile({ badgeFill = function(a) return { a[1], a[2], a[3] } end })
    mods.kobo_theme = { resolved = function() return { accent = { 0x63, 0x17, 0x3a } } end }
    store[M.BAR_SETTING] = "inside"
    bb = target()
    M.paint(bb, cover, half, {})
    eq(rgb(bb.ops[3].rgb), "#63173a", "the fill follows the Fern palette by default (the badge's rule)")
    store[M.BAR_SETTING] = "under"
    bb = target()
    M.paint(bb, cover, half, { room = 30 })
    check(hasColor(bb, "#63173a"), "A: the fill follows the palette by default")
    check(hasColor(bb, "#efe8eb"), "A: the track is the palette's fill mixed 90 % toward white")
    store[M.COLORS_SETTING] = "palette"
    bb = target()
    M.paint(bb, cover, half, { room = 30 })
    check(hasColor(bb, "#63173a"), "the saved value palette: the accent")
    store[M.COLORS_SETTING] = "green"
    bb = target()
    M.paint(bb, cover, half, { room = 30 })
    check(hasColor(bb, "#176343") and not hasColor(bb, "#63173a"), "the hidden value green: the fixed greens")
    store[M.COLORS_SETTING] = nil
    mods.kobo_theme = nil
    bb = target()
    M.paint(bb, cover, half, { room = 30 })
    check(hasColor(bb, "#176343"), "palette without a theme: the fixed greens")
    M._setTile(nil)
    eq(table.concat(M.mix({ 0x17, 0x63, 0x43 }, 0.60), ","), "162,193,180", "the fill mixed 60 % toward white")
end)

-- ── Percentage bubble ───────────────────────────────────────────────────
reset()
store[M.BUBBLE_SETTING] = true
section(function()
    eq(M.active(), true, "percentage on: active")
    local bb = target()
    local drawn = M.paint(bb, cover, { part = 0.47, done = false }, { room = 30 })
    local l = drawn.bubble
    check(drawn.under == nil and drawn.inside == nil, "bubble alone: no bar")
    eq(l.h, 24, "bubble: 24 px tall")
    eq(l.x, 116, "bubble: 16 px from the cover's left")
    eq(l.y + l.h, 518 - 16, "bubble: 16 px from the cover's bottom")
    eq(l.w, 24 + 18, "bubble: the text plus 9 px each side")
    eq(#texts, 1, "bubble: one text")
    eq(texts[1].text, "47%", "bubble: the percentage")
    eq(texts[1].x, 116 + 9, "bubble: text after the 9 px padding")
    eq(texts[1].baseline, l.y + math.floor((24 + 11) / 2 + 0.5), "bubble: digits centered")
    eq(texts[1].color.gray, 255, "bubble: white text")
    eq(texts[1].bold, true, "bubble: bold")
    eq(texts[1].size, 15, "bubble: 15 px text")
    eq(#bb.ops, 2, "bubble: halo and fill")
    eq(rgb(bb.ops[1].rgb), "#ffffff", "bubble: white halo")
    eq(bb.ops[1].mask:get(20, 0), math.floor(0.9 * 255 + 0.5), "bubble: halo at 90 %")
    eq(rgb(bb.ops[2].rgb), "#176343", "bubble: green fill")
    eq(bb.ops[2].mask:get(20, 0), 0, "bubble: fill 1 px inside the halo")
    eq(bb.ops[2].mask:get(20, 12), 255, "bubble: fill solid inside")

    texts = {}
    bb = target()
    drawn = M.paint(bb, cover, { part = 1, done = true }, { room = 30 })
    eq(#texts, 0, "finished: no text")
    check(drawn.bubble.check, "finished: a check mark")
    eq(#bb.ops, 3, "finished: halo, fill and check")
    eq(rgb(bb.ops[3].rgb), "#ffffff", "finished: white check")
    eq(drawn.bubble.w, 12 + 18, "finished: a 12 px check plus padding")

    eq(M.label({ part = 0, done = false }), "0%", "label at 0 %")
    eq(M.label({ part = 0.999, done = false }), "99%", "never 100% before the book is done")
    eq(M.label({ part = 0.29, done = false }), "29%", "label: 29 % is not shown as 28 %")
    eq(M.label({ part = 0.57, done = false }), "57%", "label: 57 % is not shown as 56 %")
    eq(M.label({ part = 0.58, done = false }), "58%", "label: 58 % is not shown as 57 %")
    eq(M.label({ part = 0.4799, done = false }), "47%", "label: still rounded down")
    eq(M.label({ part = 1, done = true }), nil, "no label when done")

    store[M.BAR_SETTING] = "inside"
    texts = {}
    bb = target()
    drawn = M.paint(bb, cover, { part = 0.47, done = false }, {})
    eq(drawn.bubble.x, drawn.inside.x, "with B: aligned to the bar's left edge")
    eq(drawn.bubble.y + drawn.bubble.h, drawn.inside.y - 6, "with B: 6 px above the bar")
    eq(#texts, 1, "with B: the bubble's text only")

    store[M.BAR_SETTING] = "under"
    bb = target()
    drawn = M.paint(bb, cover, { part = 0.47, done = false }, { room = 30 })
    eq(drawn.bubble.y + drawn.bubble.h, 518 - 16, "with A: the bubble stays 16 px from the bottom")

    texts = {}
    bb = target()
    drawn = M.paint(bb, cover, half, { room = 30, selecting = true })
    check(drawn.under and not drawn.bubble, "selecting: bar A stays, the bubble hides")
    eq(#texts, 0, "selecting: no text")

    screen.night_mode = true
    texts = {}
    M.paint(target(), cover, half, { room = 30 })
    eq(texts[1].color.gray, 0, "night: the text is painted as its complement")
    screen.night_mode = false
    eq(M.bubbleLayout({ x = 0, y = 0, w = 50, h = 75 }, 40), nil, "no bubble that does not fit")
end)

-- ── Progress: painted from the cache, misses read after the paint ───────
reset()
section(function()
    infos = {
        ["/books/new.epub"] = { been_opened = false },
        ["/books/half.epub"] = { been_opened = true, percent_finished = 0.47, status = "reading" },
        ["/books/done.epub"] = { been_opened = true, percent_finished = 0.83, status = "complete" },
        ["/books/end.epub"] = { been_opened = true, percent_finished = 1, status = "reading" },
        ["/books/none.epub"] = { been_opened = true, status = "reading" },
    }
    local function get(path) return BookList.getBookInfo(path) end
    eq(M.progressOf("/books/new.epub", get), nil, "never opened: no marks")
    local p = M.progressOf("/books/half.epub", get)
    eq(p.part .. "," .. tostring(p.done), "0.47,false", "reading: the sidecar percent")
    p = M.progressOf("/books/done.epub", get)
    eq(p.part .. "," .. tostring(p.done), "1,true", "status complete: finished")
    eq(M.progressOf("/books/end.epub", get).done, true, "100 %: finished")
    eq(M.progressOf("/books/none.epub", get).part, 0, "opened with no percent: 0 %")
    eq(M.progressOf(nil, get), nil, "no path: nothing")

    -- A Home tile whose book the list has already read (stock update reads it).
    BookList.book_info_cache = {}
    BookList.getBookInfo("/books/half.epub")
    reads = 0
    store[M.BAR_SETTING] = "under"
    local tile_rect = { x = 100, y = 200, w = 212, h = 318 }
    local item = {
        entry = { is_file = true, path = "/books/half.epub" },
        menu = { name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true, path = "/books/",
            getBookInfo = get, _library_row_gap = 30, ui = {}, show_parent = { dithered = true }, page = 1 },
        _underline_container = { { { dimen = { x = 100, y = 200, w = 212, h = 318 } } } },
        dimen = tile_rect,
    }
    item[1] = item._underline_container
    item[1].dimen = tile_rect
    local bb = target()
    local drawn = M.paintItem(item, bb)
    check(drawn and drawn.under, "Home tile: bar painted from the cached book info")
    M.paintItem(item, target())
    eq(reads, 0, "Home tile: painting never reads the book's metadata")
    eq(drawn.under.y, 518, "Home tile: under its cover frame")
    eq(#UI.tasks, 0, "Home tile in the cache: nothing left to read")

    -- Bar A reaches below the tile: the refresh region a late cover uses
    -- (stock covermenu: item.refresh_dimen) covers the bar's old and new place.
    local rd = item.refresh_dimen
    check(rd and rd.y <= 200 and rd.y + rd.h >= 526 and rd.x <= 100 and rd.x + rd.w >= 312,
        "Home tile: the refresh region covers the tile and bar A under it")
    item._underline_container[1][1].dimen = { x = 110, y = 233, w = 192, h = 288 }
    item._fern_progress = nil
    M.paintItem(item, target())
    rd = item.refresh_dimen
    check(rd and rd.x <= 100 and rd.x + rd.w >= 312 and rd.y <= 200 and rd.y + rd.h >= 526,
        "Home tile after a new cover: the refresh region still covers the old bar")
    check(rd and rd.y + rd.h >= 521 + M.underHeight(192) and rd.x <= 110,
        "Home tile after a new cover: and the new bar")

    -- A rounded cover (ImageWidget, rounded by the grid patch): bar A rounds with it.
    item._underline_container[1][1] = { dimen = { x = 100, y = 200, w = 212, h = 318 }, setmetatable({}, ImageWidget) }
    item._fern_progress = nil
    drawn = M.paintItem(item, target())
    eq(drawn.under.r, M.homeRadius(), "Home tile, rounded cover: bar A takes the grid's corner radius")
    check(drawn.under.r > 0, "Home tile, rounded cover: the radius is set by default")
    store.library_grid_radius = 0
    item._fern_progress = nil
    eq(M.paintItem(item, target()).under.r, 0, "Home tile, radius 0: square")
    store.library_grid_radius = nil

    -- A local Storyteller tile skips stock update: its book is not in the
    -- cache yet. It paints without marks, the read waits for after the paint.
    local storyteller = {
        entry = { is_file = true, path = "/books/done.epub", storyteller_book = {}, storyteller_local = true },
        menu = item.menu, _storyteller_frame = { dimen = cover }, _underline_container = {}, dimen = tile_rect,
    }
    storyteller[1] = storyteller._underline_container
    reads = 0
    eq(M.paintItem(storyteller, target()), nil, "local Storyteller book, not cached: no marks in this paint")
    eq(reads, 0, "local Storyteller book, not cached: nothing read during the paint")
    eq(#UI.tasks, 1, "local Storyteller book: one read scheduled for after the paint")
    tick()
    eq(reads, 1, "local Storyteller book: read after the paint")
    eq(#UI.dirty, 1, "local Storyteller book: its tile repaints once read")
    eq(UI.dirty[1] and UI.dirty[1].widget, item.menu.show_parent, "local Storyteller book: Home repaints")
    check(M.paintItem(storyteller, target()) ~= nil, "local Storyteller book: marks once read")
    eq(reads, 1, "local Storyteller book: read only once")

    local remote = {
        entry = { is_file = true, path = "/books/remote-x", storyteller_book = {} },
        menu = item.menu, _storyteller_frame = { dimen = cover }, _underline_container = {},
    }
    reads = 0
    eq(M.paintItem(remote, target()), nil, "remote Storyteller book: no marks")
    eq(reads + #UI.tasks, 0, "remote Storyteller book: nothing read or scheduled")
    local folder = { entry = { path = "/books/sub" }, is_directory = true, menu = item.menu,
        _underline_container = { { dimen = cover } } }
    eq(M.paintItem(folder, target()), nil, "folder tile on Home: no marks")

    item.menu.ui.selected_files = {}
    store[M.BAR_SETTING] = "inside"
    item._fern_progress = nil
    eq(next(M.paintItem(item, target()) or {}), nil, "selecting on Home: nothing inside the cover")
    item.menu.ui.selected_files = nil

    -- The hooks: the tile class and the folder grid.
    local painted = 0
    local Item = { paintTo = function() painted = painted + 1; return "base" end }
    M.hookItem(Item)
    M.hookItem(Item)
    store[M.BAR_SETTING], store[M.BUBBLE_SETTING] = nil, nil
    item._fern_progress, reads, UI.tasks = nil, 0, {}
    item._underline_container[1][1] = { dimen = cover }
    bb = target()
    eq(Item.paintTo(item, bb), "base", "hooked tile returns the base result")
    eq(painted, 1, "hooked once")
    eq(#bb.ops + reads + #UI.tasks, 0, "settings off: a hooked tile paints, reads and schedules nothing")
    store[M.BAR_SETTING] = "under"
    bb = target()
    Item.paintTo(item, bb)
    check(#bb.ops >= 3, "hooked tile on Home paints its bar")
    local other = setmetatable({ menu = setmetatable({ path = "/books/sub" }, { __index = item.menu }) },
        { __index = item })
    bb = target()
    Item.paintTo(other, bb)
    eq(#bb.ops, 0, "a grid outside Home gets no marks")
end)

-- ── The floating Home folder: a cold cache never reads in the paint ──────
reset()
section(function()
    store[M.BAR_SETTING] = "under"
    local items = {}
    for i = 1, 20 do
        local path = "/books/sub/book-" .. i .. ".epub"
        -- Every other book has been opened.
        if i % 2 == 0 then infos[path] = { been_opened = true, percent_finished = i / 40, status = "reading" } end
        items[i] = { is_file = true, path = path,
            _fern_bounds = { x = 10 + ((i - 1) % 5) * 130, y = 20 + math.floor((i - 1) / 5) * 200, w = 120, h = 180 } }
    end
    items[21] = { is_file = false, path = "/books/sub/more", _fern_bounds = { x = 0, y = 0, w = 120, h = 180 } }
    local panel = { visible = true }
    local Grid = { paintTo = function() return "grid" end, pageItems = function() return 1, 21 end,
        screenTile = function(self, index) return { x = 10, y = 20, w = 120, h = 180 } end }
    M.hookGrid(Grid)
    local grid = setmetatable({ items = items, grid = { row_gap = 17 }, s = 0.6, manager = {}, panel = panel,
        page = 1, radius = 5, has_cover = true }, { __index = Grid })
    local bb = target()
    eq(Grid.paintTo(grid, bb), "grid", "hooked folder grid returns the base result")
    eq(reads, 0, "folder, cold cache: the paint reads no book's metadata")
    eq(#bb.ops, 0, "folder, cold cache: no marks in the first paint")
    eq(#UI.tasks, 1, "folder, cold cache: the reads are scheduled once")
    local ticks, most = 0, 0
    while #UI.tasks > 0 and ticks < 50 do
        local before = reads
        tick()
        ticks = ticks + 1
        most = math.max(most, reads - before)
    end
    eq(reads, 20, "folder: every book read once, after the paint")
    check(most <= M.READ_BATCH and M.READ_BATCH <= 5, "folder: read in small batches (" .. most .. " at most)")
    check(ticks >= 4, "folder: the batches yield between ticks (" .. ticks .. " ticks)")
    eq(#UI.dirty, 10, "folder: the opened books' tiles repaint once read")
    eq(UI.dirty[1] and UI.dirty[1].widget, panel, "folder: the folder's panel repaints")
    bb = target()
    reads = 0
    Grid.paintTo(grid, bb)
    eq(reads, 0, "folder, warm cache: no reads")
    eq(#UI.tasks, 0, "folder, warm cache: nothing scheduled")
    local seams = 0
    for _, op in ipairs(bb.ops) do if rgb(op.rgb) == "#ffffff" then seams = seams + 1 end end
    eq(seams, 10, "folder: the opened books get their bar, unopened books and the subfolder none")
    local first = items[2]._fern_bar
    check(first and first.y == 200 and first.h == 5, "folder: bar under the scaled cover, scaled (120 / 212 of 8 px)")
    local r = UI.dirty[1].region
    check(r and r.y + r.h >= first.y + first.h, "folder: the repaint region includes the bar under the tile")

    -- Late covers refresh Grid:screenTile; with bar A it reaches under the tile.
    local tile = grid:screenTile(2)
    eq(tile.h, 180 + 5, "folder: a tile's refresh region includes bar A's place")
    store[M.BAR_SETTING] = "inside"
    eq(grid:screenTile(2).h, 180, "folder, bar B: the tile's own region")

    -- A folder whose page turned before its reads finished repaints nothing.
    reset()
    store[M.BAR_SETTING] = "under"
    infos["/books/sub/book-2.epub"] = { been_opened = true, percent_finished = 0.5, status = "reading" }
    for _, item in ipairs(items) do item._fern_progress = nil end
    Grid.paintTo(grid, target())
    grid.page = 2
    while #UI.tasks > 0 do tick() end
    eq(#UI.dirty, 0, "folder turned away: no repaint for the old page")
end)

-- ── Room under every row (zero cover spacing) ───────────────────────────
reset()
section(function()
    local function base(self)
        self.item_margin, self._library_row_gap = 0, 0
        self.item_width, self.item_height = 212, 360
        self.item_dimen = { w = 212, h = 360 }
        self._library_grid_top = 0
    end
    local mosaic = { _updateItemsBuildUI = function() end, _recalculateDimen = base }
    local chooser = setmetatable({ name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true,
        path = "/books", inner_dimen = { w = 1264, h = 1500 }, others_height = 0, nb_rows = 4, nb_cols = 5 },
        { __index = mosaic })
    M.hookRecalc(mosaic)
    M.hookRecalc(mosaic)
    chooser:_recalculateDimen()
    eq(chooser._library_row_gap, 0, "bar off: Home's spacing as set")
    store[M.BAR_SETTING] = "under"
    chooser:_recalculateDimen()
    eq(chooser._library_row_gap, 8, "bar A with zero spacing: room for the bar under every row")
    -- 1500 - 2 x 26 (clearance) - 3 x 8 = 1424 over 4 rows = 356.
    eq(chooser.item_height, 356, "bar A with zero spacing: rows shrink to keep the grid on the page")
    eq(chooser.item_dimen.h, 356, "bar A with zero spacing: the tile size follows")
    eq(chooser._library_grid_top, math.floor((1500 - 4 * 356 - 3 * 8) / 2), "bar A with zero spacing: centered")
    store[M.BAR_SETTING] = "inside"
    chooser:_recalculateDimen()
    eq(chooser._library_row_gap, 0, "bar B: spacing unchanged")
    chooser.path = "/books/sub"
    store[M.BAR_SETTING] = "under"
    chooser:_recalculateDimen()
    eq(chooser._library_row_gap, 0, "outside Home: spacing unchanged")
end)

-- ── Mask cache ──────────────────────────────────────────────────────────
reset()
section(function()
    store[M.BAR_SETTING], store[M.BUBBLE_SETTING] = "inside", true
    M.clearMasks()
    local covers = {}
    for i = 1, 20 do covers[i] = { x = 0, y = 0, w = 150 + i * 3, h = 318 } end
    local function page()
        for i, c in ipairs(covers) do M.paint(target(), c, { part = i / 23, done = false }, {}) end
    end
    page()
    local first = BB.allocated
    page()
    eq(BB.allocated, first, "mask cache: an identical repaint builds no mask")
    eq(M.MASK_LIMIT, 256, "mask cache: 256 masks")
    M.clearMasks()
    local before = BB.allocated
    local m1 = M._mask("a", 2, 2, function() return 1 end)
    for i = 2, 256 do M._mask("k" .. i, 2, 2, function() return 1 end) end
    M._mask("a", 2, 2, function() return 1 end) -- used again: the newest
    M._mask("new", 2, 2, function() return 1 end)
    eq(m1.freed, nil, "mask cache: a mask used lately is kept")
    eq(BB.allocated - before, 257, "mask cache: one mask over the limit")
    M._mask("k2", 2, 2, function() return 1 end)
    eq(BB.allocated - before, 258, "mask cache: the least recently used mask was dropped")
    M.clearMasks()
end)

-- ── Install and menu ────────────────────────────────────────────────────
reset()
section(function()
    -- The cover grid patch wraps the builder: the class is an upvalue of an upvalue.
    local MosaicMenuItem = { paintTo = function() end }
    local Item = MosaicMenuItem
    local function base() return MosaicMenuItem end
    local function wrapped() return base() end
    mods.mosaicmenu = { _updateItemsBuildUI = wrapped }
    local Grid = { paintTo = function() end }
    local function open() return Grid end
    mods.fern_library_folder = { open = open }
    local updated = 0
    local ui = { file_chooser = { updateItems = function() updated = updated + 1 end } }
    local plugin = { ui = ui, addToMainMenu = function(self, items) items.library_grid_layout = {} end }
    registered[1].fn(plugin)
    registered[1].fn(plugin)
    check(Item._fern_progress_hooked, "install: hooks the tile class found through the wrapper")
    check(Grid._fern_progress_hooked, "install: hooks the floating folder's grid")
    local items = {}
    plugin:addToMainMenu(items)
    check(items.library_grid_layout ~= nil, "menu: the other items stay")
    local menu = items.library_reading_progress
    eq(menu and menu.text, "Reading progress", "menu: Reading progress in Settings › Library")
    local bar, percent = menu.sub_item_table[1], menu.sub_item_table[2]
    eq(#menu.sub_item_table, 2, "menu: two settings")
    eq(bar.text, "Bar", "menu: Bar")
    eq(bar.mandatory_func(), "Off", "menu: Bar shows Off by default")
    eq(#bar.sub_item_table, 3, "menu: three bar choices")
    eq(bar.sub_item_table[1].text .. "|" .. bar.sub_item_table[2].text .. "|" .. bar.sub_item_table[3].text,
        "Off|Under the cover|Inside the cover", "menu: bar choices")
    check(bar.sub_item_table[1].radio and bar.sub_item_table[1].checked_func(), "menu: Off checked by default")
    bar.sub_item_table[3].callback()
    eq(store[M.BAR_SETTING], "inside", "menu: Inside the cover is saved")
    eq(bar.mandatory_func(), "Inside the cover", "menu: Bar shows the choice")
    eq(updated, 1, "menu: Home redraws with the new choice")
    eq(percent.text, "Percentage", "menu: Percentage")
    eq(percent.checked_func(), false, "menu: Percentage off by default")
    percent.callback()
    eq(store[M.BUBBLE_SETTING], true, "menu: Percentage on is saved")
    percent.callback()
    eq(store[M.BUBBLE_SETTING], false, "menu: Percentage off is saved")
    eq(updated, 3, "menu: Home redraws after each change")
    local reader = { addToMainMenu = function() end }
    registered[1].fn(reader)
    local reader_items = {}
    reader:addToMainMenu(reader_items)
    eq(reader_items.library_reading_progress, nil, "menu: not in the reader")
end)

print(("fern-home-progress: %d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
