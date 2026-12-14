-- LuaJIT tests/fern-home-progress.lua <patches directory>
-- run-host: {patches}
-- Reading progress on Home and in the Home folder view. Record the actual
-- layer masks, writes, scheduled reads and refresh regions.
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
local store, writes = {}, 0
G_reader_settings = {
    readSetting = function(_, key, default)
        if store[key] == nil then return default end
        return store[key]
    end,
    saveSetting = function(_, key, value) store[key], writes = value, writes + 1 end,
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
local function target()
    local t = { ops = {} }
    function t:colorblitFromRGB32(m, x, y, ox, oy, w, h, c)
        self.ops[#self.ops + 1] = { kind = "blit", mask = m, x = x, y = y, ox = ox, oy = oy, w = w, h = h, rgb = c }
    end
    function t:colorblitFrom(m, x, y, ox, oy, w, h, c)
        self.ops[#self.ops + 1] = { kind = "blit", mask = m, x = x, y = y, ox = ox, oy = oy, w = w, h = h, gray = c }
    end
    return t
end

local Tile = dofile(patches .. "storyteller-home/StorytellerHomeTile.lua")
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

-- ── The checkbox defaults on and inherits saved choices ─────────────────
reset()
eq(M.active(), true, "on by default")
section(function()
    local bb = target()
    check(M.paint(bb, cover, half), "the default paints the ribbon")
    store.fern_home_progress_bar = "off"
    eq(M.active(), false, "saved Bar off with no Percentage choice")
    store.fern_home_progress_bar = nil
    store.fern_home_progress_bubble = false
    eq(M.active(), false, "saved Percentage off with no Bar choice")
    for _, old in ipairs{ "off", "inside", "under", "invalid" } do
        for _, percent in ipairs{ false, true } do
            store.fern_home_progress_bar, store.fern_home_progress_bubble = old, percent
            eq(M.active(), old == "inside" or old == "under" or percent, "inherit either choice")
        end
    end
    eq(writes, 0, "reading the old choices writes nothing")
end)

-- ── Ribbon and seal ─────────────────────────────────────────────────────
reset()
store[M.SETTING] = true
section(function()
    local bb = target()
    local box = M.paint(bb, cover, { part = 0.47 })
    eq(box.text, "47%", "percentage only")
    eq(box.x + box.w, cover.x + cover.w, "right aligned")
    eq(box.y, cover.y, "touches top")
    eq(box.w, 90, "fixed drawing area including shadow")
    eq(#texts, 1, "one label")
    eq(texts[1].text, "47%", "percentage rendered")
    eq(texts[1].x, 33, "text centered")
    eq(texts[1].baseline, 41, "baseline matches the design")
    check(texts[1].bold, "bold digits")
    eq(#bb.ops, 6, "only shadow, paper, edge, fold, light and text")
    eq(rgb(bb.ops[2].rgb), "#fff8de", "ivory paper")
    eq(rgb(bb.ops[6].rgb), "#193b31", "dark text")
    local shadow, paper = bb.ops[1].mask, bb.ops[2].mask
    eq(paper:get(13, 30), 0, "paper starts 14 px in")
    eq(paper:get(14, 30), 255, "paper left edge")
    eq(paper:get(75, 30), 255, "paper right edge")
    eq(paper:get(76, 30), 0, "14 px right inset")
    eq(paper:get(45, 66), 0, "notch")
    eq(paper:get(20, 66), 255, "tail")
    check(shadow:get(79, 40) > shadow:get(82, 40) and shadow:get(82, 40) > 0, "soft shadow")
    check(bb.ops[4].mask:get(45, 0) > bb.ops[4].mask:get(45, 6), "fold")
    check(bb.ops[5].mask:get(45, 5) > bb.ops[5].mask:get(45, 14), "fold highlight")
    local large = M.paint(target(), { x = 1, y = 2, w = 310, h = 445 }, { part = 0.09 })
    eq(large.w, box.w, "single digit on a larger cover keeps the size")
    local small = M.paint(target(), { x = 0, y = 0, w = 120, h = 60 }, half)
    eq(small.h, 60, "short covers contain the shadow")
    local renderer = mods["ui/rendertext"]
    local measure = renderer.sizeUtf8Text
    renderer.sizeUtf8Text = function(_, _, _, face) return face and { x = face.size * 2.1 } end
    M.paint(target(), { x = 0, y = 0, w = 36, h = 64 }, { part = 0.88 })
    eq(texts[#texts].text, "88%", "the narrowest ribbon still shows the label")
    check(texts[#texts].x >= 7, "wide digits leave padding on narrow ribbons")
    renderer.sizeUtf8Text = measure
    eq(M.paint(target(), { x = 0, y = 0, w = 30, h = 45 }, half), nil, "skip unusable sizes")

    bb, texts = target(), {}
    local done = M.paint(bb, cover, { part = 1, done = true })
    check(done.check and not done.text and #texts == 0, "seal replaces the label")
    eq(done.w, box.w, "finished ribbon keeps its size")
    eq(rgb(bb.ops[6].rgb), "#193b31", "dark seal")
    eq(rgb(bb.ops[7].rgb), "#fff8de", "ivory check")
    local seal, mark = bb.ops[6].mask, bb.ops[7].mask
    check(seal:get(65, 32) > 200 and seal:get(64, 37) < 30, "scalloped outline")
    check(mark:get(35, 32) == 255 and mark:get(42, 39) == 255 and mark:get(56, 24) == 255,
        "both strokes of the check")
    check(mark:get(42, 40) == 255 and mark:get(42, 42) == 0, "heavy rounded stroke")

    eq(M.label({ part = 0, done = false }), "TO\nREAD", "label at 0%")
    eq(M.label({ part = 0.004, done = false }), "0%", "small nonzero positions still display as a percentage")
    local unread = M.paint(target(), cover, { part = 0, done = false })
    eq(unread.text, "TO\nREAD", "zero-progress ribbon uses the approved label")
    eq(texts[1].text .. "\n" .. texts[2].text, "TO\nREAD", "the label is drawn in two lines")
    eq(texts[1].baseline, 30, "first line baseline")
    eq(texts[2].baseline, 47, "second line baseline")
    eq(M.label({ part = 0.999, done = false }), "99%", "never 100% before the book is done")
    eq(M.label({ part = 0.29, done = false }), "29%", "label: 29 % is not shown as 28 %")
    eq(M.label({ part = 0.57, done = false }), "57%", "label: 57 % is not shown as 56 %")
    eq(M.label({ part = 0.58, done = false }), "58%", "label: 58 % is not shown as 57 %")
    eq(M.label({ part = 0.4799, done = false }), "47%", "label: still rounded down")
    eq(M.label({ part = 1, done = true }), nil, "no label when done")

end)

-- ── Palette, Night mode and grayscale ───────────────────────────────────
reset()
store[M.SETTING] = true
section(function()
    local bb = target()
    screen.night_mode = true
    M.paint(bb, cover, half)
    eq(rgb(bb.ops[2].rgb), "#000721", "Night mode complements the paper")
    eq(rgb(bb.ops[6].rgb), "#e6c4ce", "Night mode complements the ink")
    screen.night_mode, screen.color = false, false
    bb = target()
    M.paint(bb, cover, half)
    eq(bb.ops[2].gray.gray, 247, "paper luma")
    eq(bb.ops[6].gray.gray, 48, "ink luma")
    screen.color = true
    mods.kobo_theme = { resolved = function() return { accent = { 0x63, 0x17, 0x3a } } end }
    bb = target()
    M.paint(bb, cover, half)
    local ink = rgb(bb.ops[6].rgb)
    check(ink ~= "#193b31", "the same label repaints in the new palette")
    local finished = target()
    M.paint(finished, cover, { part = 1, done = true })
    eq(rgb(finished.ops[6].rgb), ink, "seal follows the palette too")
    eq(rgb(finished.ops[7].rgb), "#fff8de", "check stays ivory")
    store[M.COLORS_SETTING] = "green"
    bb = target()
    M.paint(bb, cover, half)
    eq(rgb(bb.ops[6].rgb), "#193b31", "legacy fixed green")
    mods.kobo_theme = nil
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
    eq(M.label(M.progressOf("/books/new.epub", get)), "TO\nREAD", "never opened: To read")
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
    store[M.SETTING] = true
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
    eq(drawn.text, "47%", "Home tile uses cached book info")
    M.paintItem(item, target())
    eq(reads, 0, "painting never reads metadata")
    eq(#UI.tasks, 0, "warm cache schedules nothing")
    local region = { x = 100, y = 200, w = 212, h = 318 }
    item.refresh_dimen = region
    item._underline_container[1][1].dimen = { x = 110, y = 225, w = 192, h = 288 }
    drawn = M.paintItem(item, target())
    eq(drawn.x + drawn.w, 302, "late artwork moves the ribbon to the new right edge")
    eq(drawn.y, 225, "late artwork moves the ribbon to the new top")
    eq(item.refresh_dimen, region, "the existing refresh region stays intact")
    eq(region.h, 318, "no extra space below the cover")

    -- A local Storyteller tile skips stock update: its book is not in the
    -- cache yet. It paints without marks, the read waits for after the paint.
    local linked = {
        entry = { is_file = true, path = "/books/done.epub", storyteller_book = {}, storyteller_local = true },
        menu = item.menu, _storyteller_frame = { dimen = cover }, _underline_container = {}, dimen = tile_rect,
    }
    linked[1] = linked._underline_container
    reads = 0
    eq(M.paintItem(linked, target()), nil, "local Storyteller book, not cached: no marks in this paint")
    eq(reads, 0, "local Storyteller book, not cached: nothing read during the paint")
    eq(#UI.tasks, 1, "local Storyteller book: one read scheduled for after the paint")
    tick()
    eq(reads, 1, "local Storyteller book: read after the paint")
    eq(#UI.dirty, 1, "local Storyteller book: its tile repaints once read")
    eq(UI.dirty[1] and UI.dirty[1].widget, item.menu.show_parent, "local Storyteller book: Home repaints")
    eq(UI.dirty[1].region, tile_rect, "only the tile repaints")
    check(UI.dirty[1].dither, "the tile retains dithering")
    check(M.paintItem(linked, target()).check, "local Storyteller book gets a seal once read")
    eq(reads, 1, "local Storyteller book: read only once")
    linked.entry.path, linked._fern_progress = "/books/new.epub", nil
    eq(M.paintItem(linked, target()), nil, "unopened tile waits for its first cache read")
    tick()
    eq(M.paintItem(linked, target()).text, "TO\nREAD", "unopened local tile gets To read")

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
    item._fern_progress = nil
    eq(M.paintItem(item, target()), nil, "selection hides the ribbon on Home")
    item.menu.ui.selected_files = nil

    -- The hooks: the tile class and the folder grid.
    local painted = 0
    local Item = { paintTo = function() painted = painted + 1; return "base" end }
    M.hookItem(Item)
    M.hookItem(Item)
    store[M.SETTING] = false
    item._fern_progress, reads, UI.tasks = nil, 0, {}
    item._underline_container[1][1] = { dimen = cover }
    bb = target()
    eq(Item.paintTo(item, bb), "base", "hooked tile returns the base result")
    eq(painted, 1, "hooked once")
    eq(#bb.ops + reads + #UI.tasks, 0, "settings off: a hooked tile paints, reads and schedules nothing")
    store[M.SETTING] = true
    bb = target()
    Item.paintTo(item, bb)
    check(#bb.ops >= 3, "hooked tile on Home paints its ribbon")
    local featured = { entry = item.entry, menu = item.menu, dimen = { x = 0, y = 100, w = 1100, h = 490 },
        _fern_current_painted = true, _underline_container = item._underline_container }
    local face = { x = 800, y = 120, w = 212, h = 318 }
    store[M.SETTING] = false
    eq(M.paintCurrentBook(featured, target(), face), nil, "current book respects off")
    store[M.SETTING] = true
    local mark = M.paintCurrentBook(featured, target(), face)
    eq(mark.text, "47%", "current book gets its percentage")
    eq(mark.x + mark.w, face.x + face.w, "current book uses the visible cover")
    local sample = {
        entry = item.entry, menu = item.menu, _storyteller_frame = { dimen = cover },
        _fern_progress = { part = 0.47, done = false },
    }
    local before = M.paintItem(sample, target())
    store.library_grid_radius = 18
    item.menu._fern_hardcover = {}
    local square = M.paintItem(sample, target())
    eq(square.x, before.x, "legacy rounding does not move the square cover ribbon")
    eq(square.w, before.w, "Hardcover keeps the same ribbon size")
    item.menu._fern_hardcover = nil
    for _, size in ipairs{ { 78, 142 }, { 130, 57 }, { 44, 44 } } do
        local bounds = { x = 7, y = 11, w = size[1], h = size[2] }
        local r = math.min(18, math.floor(math.min(bounds.w, bounds.h) / 2))
        local target_bb = target()
        M.paint(target_bb, bounds, half, { radius = 18 })
        local outside = 0
        for _, op in ipairs(target_bb.ops) do
            for row = 0, op.h - 1 do
                local dy = math.max(0, r - math.min(row, bounds.h - 1 - row) - 0.5)
                local cut = math.floor(r - math.sqrt(r*r - dy*dy) + 0.5)
                for col = 0, op.w - 1 do
                    local pos = op.x + col - bounds.x
                    if pos < cut or pos >= bounds.w - cut then outside = outside + op.mask:get(col, row) end
                end
            end
        end
        check(#target_bb.ops > 0 and outside == 0, "small ribbon stays within both rounded edges")
    end
    store.library_grid_radius = nil
    bb = target()
    Item.paintTo(featured, bb)
    eq(#bb.ops, 0, "the ordinary tile hook never duplicates the ribbon")
    item.menu.ui.selected_files = {}
    eq(M.paintCurrentBook(featured, target(), face), nil, "selection hides the ribbon")
    item.menu.ui.selected_files = nil
    eq(M.paintCurrentBook(remote, target(), face), nil, "remote current book has no ribbon")
    local other = setmetatable({ menu = setmetatable({ path = "/books/sub" }, { __index = item.menu }) },
        { __index = item })
    bb = target()
    Item.paintTo(other, bb)
    eq(#bb.ops, 0, "a grid outside Home gets no marks")
end)

-- ── Home folder view: a cold cache never reads in the paint ──────
reset()
section(function()
    store[M.SETTING] = true
    local items = {}
    for i = 1, 20 do
        local path = "/books/sub/book-" .. i .. ".epub"
        -- Every other book has been opened.
        if i % 2 == 0 then infos[path] = { been_opened = true, percent_finished = i / 40, status = "reading" } end
        items[i] = { is_file = true, path = path,
            _fern_bounds = { x = 10 + ((i - 1) % 5) * 130, y = 20 + math.floor((i - 1) / 5) * 200, w = 120, h = 180 } }
    end
    items[21] = { is_file = false, path = "/books/sub/more", _fern_bounds = { x = 0, y = 0, w = 120, h = 180 } }
    items[22] = { is_file = true, path = "/remote", storyteller_book = {}, _fern_bounds = cover }
    local panel = { visible = true }
    local Grid = { paintTo = function() return "grid" end, pageItems = function() return 1, 22 end,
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
    eq(#UI.dirty, 20, "folder: all local book tiles repaint once read")
    eq(UI.dirty[1] and UI.dirty[1].widget, panel, "folder: the folder's panel repaints")
    bb = target()
    reads = 0
    Grid.paintTo(grid, bb)
    eq(reads, 0, "folder, warm cache: no reads")
    eq(#UI.tasks, 0, "folder, warm cache: nothing scheduled")
    local ribbons = 0
    for _, op in ipairs(bb.ops) do
        if rgb(op.rgb) == "#fff8de" then ribbons = ribbons + 1 end
    end
    eq(ribbons, 20, "every local book in the folder gets a percentage")
    local r = UI.dirty[1].region
    eq(r, items[1]._fern_bounds, "refresh only the affected tile")
    eq(grid:screenTile(2).h, 180, "late covers keep their own refresh area")
    grid.manager.selected_files = {}
    bb = target()
    Grid.paintTo(grid, bb)
    eq(#bb.ops, 0, "selection in a folder hides the ribbons")
    grid.manager.selected_files = nil

    -- A folder whose page turned before its reads finished repaints nothing.
    reset()
    store[M.SETTING] = true
    infos["/books/sub/book-2.epub"] = { been_opened = true, percent_finished = 0.5, status = "reading" }
    for _, item in ipairs(items) do item._fern_progress = nil end
    Grid.paintTo(grid, target())
    grid.page = 2
    while #UI.tasks > 0 do tick() end
    eq(#UI.dirty, 0, "folder turned away: no repaint for the old page")
end)

-- ── Mask cache ──────────────────────────────────────────────────────────
reset()
section(function()
    store[M.SETTING] = true
    local covers = {}
    for i = 1, 20 do covers[i] = { x = 0, y = 0, w = 150 + i * 3, h = 318 } end
    local function page()
        for i, c in ipairs(covers) do M.paint(target(), c, { part = i / 23, done = false }, {}) end
    end
    page()
    local first = BB.allocated
    page()
    eq(BB.allocated, first, "mask cache: an identical repaint builds no mask")
    eq(Tile.RIBBON_MASK_LIMIT, 256, "mask cache: 256 masks")
    Tile.clearRibbonMasks()
    local before = BB.allocated
    local m1 = Tile._ribbonMask("a", 2, 2, function() return 1 end)
    for i = 2, 256 do Tile._ribbonMask("k" .. i, 2, 2, function() return 1 end) end
    Tile._ribbonMask("a", 2, 2, function() return 1 end) -- used again: the newest
    Tile._ribbonMask("new", 2, 2, function() return 1 end)
    eq(m1.freed, nil, "mask cache: a mask used lately is kept")
    eq(BB.allocated - before, 257, "mask cache: one mask over the limit")
    Tile._ribbonMask("k2", 2, 2, function() return 1 end)
    eq(BB.allocated - before, 258, "mask cache: the least recently used mask was dropped")
    Tile.clearRibbonMasks()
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
    check(Grid._fern_progress_hooked, "install: hooks the Home folder view")
    local items = {}
    plugin:addToMainMenu(items)
    check(items.library_grid_layout ~= nil, "menu: the other items stay")
    local menu = items.library_reading_progress
    eq(menu and menu.text, "Reading progress", "menu: Reading progress in Settings › Library")
    eq(menu.sub_item_table, nil, "single checkbox")
    eq(menu.checked_func(), true, "checked by default")
    store.fern_home_progress_bar = "under"
    eq(menu.checked_func(), true, "old choice checked")
    eq(writes, 0, "no writes on read")
    menu.callback()
    eq(store[M.SETTING], false, "explicit off overrides old choices")
    eq(menu.checked_func(), false, "checkbox clears")
    eq(updated, 1, "Home redraws immediately")
    menu.callback()
    eq(store[M.SETTING], true, "explicit on saved")
    eq(menu.checked_func(), true, "checkbox checks")
    eq(updated, 2, "Home redraws after each toggle")
    eq(writes, 2, "one write per toggle")
    local reader = { addToMainMenu = function() end }
    registered[1].fn(reader)
    local reader_items = {}
    reader:addToMainMenu(reader_items)
    eq(reader_items.library_reading_progress, nil, "menu: not in the reader")
end)

print(("fern-home-progress: %d checks, %d failures"):format(checks, failures))
os.exit(failures == 0 and 0 or 1)
