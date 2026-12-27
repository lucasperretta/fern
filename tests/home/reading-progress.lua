-- run-host:
-- covers: patches/2-fern-home-progress.lua patches/storyteller-home/StorytellerHomeTile.lua
-- tier: everyday
-- Reading progress on Home, on the current book and in Home folder view: which books get a ribbon, where its
-- numbers come from, and when a tile is painted again. A paint reads no book: what the book list does not hold
-- yet is read after it, a few books at a time. The ribbon itself is in ribbon.lua.
local T = dofile((arg[0]:match(".*/") or "./") .. "../support/fern.lua")
-- The clock moves at every look, so a task planned by a running task waits for the next tick.
local clock = 1000 * 1000000
-- This Kobo had turned off the marks before the ribbon; the patch takes that over as it loads.
local k = T.koreader({ now = function() clock = clock + 1; return clock end,
    settings = { fern_home_progress_bar = "off", fern_home_progress_colors = "green" } })
local ui, screen, settings = k.ui, k.screen, k.settings
screen.waveform_color_reagl = false -- the color refresh that uses it is the last part of this test
local R = T.use("ribbons")
local registry = T.use("registry")
T.module("kobo_reader_chrome", { homePath = function() return "/books" end })

-- The book list's cache for this session, as stock's ui/widget/booklist keeps it.
local infos, reads = {}, 0
local BookList = T.module("ui/widget/booklist", { book_info_cache = {} })
function BookList.hasBookInfoCache(path)
    local info = BookList.book_info_cache[path]
    return info ~= nil and (info.been_opened == false or info.status ~= nil)
end
function BookList.getBookInfo(path)
    reads = reads + 1
    if not BookList.hasBookInfoCache(path) then BookList.book_info_cache[path] = infos[path] or { been_opened = false } end
    return BookList.book_info_cache[path]
end

local M = R.Progress
T.eq(package.loaded.fern_home_progress, M, "other patches find the module")
T.eq(table.concat(registry.names, " "), "coverbrowser", "it waits for the Cover browser plugin")

-- ── The setting ─────────────────────────────────────────────────────────
T.check(settings[M.SETTING] == false and not M.active(), "an Off of the earlier marks is kept as the patch loads")
T.check(settings.fern_home_progress_bar == nil and settings.fern_home_progress_colors == nil, "and their settings are gone")
settings[M.SETTING] = nil
T.eq(M.active(), true, "Reading progress is on at first")
for _, value in ipairs({ false, true }) do
    settings[M.SETTING] = value
    T.eq(M.active(), value, "and follows its switch")
end
settings[M.SETTING] = nil

-- The marks before the ribbon had settings of their own. Their Off is taken over, once.
local OLD = { "fern_home_progress_bar", "fern_home_progress_bubble", "fern_home_progress_colors" }
local function start(bar, percentage, colors, switch)
    settings[OLD[1]], settings[OLD[2]], settings[OLD[3]], settings[M.SETTING] = bar, percentage, colors, switch
    M.retireOldMarks(G_reader_settings)
    local left = 0
    for _, key in ipairs(OLD) do if settings[key] ~= nil then left = left + 1 end end
    return settings[M.SETTING], left
end
for _, case in ipairs({
    { "off", false, off = true }, { "off", nil, off = true }, { nil, false, off = true }, { "invalid", false, off = true },
    { "under", false }, { "inside", false }, { "off", true }, { "under", true }, { "under", nil }, { nil, true }, { "invalid", nil },
}) do
    local bar, percentage = case[1], case[2]
    local name = ("earlier marks, Bar %s and Percentage %s: "):format(tostring(bar), tostring(percentage))
    local saved, left = start(bar, percentage, "green")
    if case.off then T.eq(saved, false, name .. "their Off is kept") else T.eq(saved, nil, name .. "the switch keeps its default") end
    T.eq(M.active(), not case.off, name .. "the ribbon follows")
    T.eq(left, 0, name .. "their settings are gone")
    settings[M.SETTING] = true
    M.retireOldMarks(G_reader_settings)
    T.eq(settings[M.SETTING], true, name .. "the next start changes nothing")
end
local saved, left = start("off", false, "green", true)
T.check(saved == true and left == 0, "a choice made on the switch wins over an earlier Off")
saved, left = start("under", true, nil, false)
T.check(saved == false and left == 0, "and over an earlier On")
do -- A Kobo that never had the earlier marks: nothing is written.
    local writes, save, del = 0, G_reader_settings.saveSetting, G_reader_settings.delSetting
    function G_reader_settings.saveSetting(...) writes = writes + 1; return save(...) end
    function G_reader_settings.delSetting(...) writes = writes + 1; return del(...) end
    T.eq(start(), nil, "without earlier marks nothing is saved")
    T.check(M.active() and writes == 0, "Reading progress is on, and the settings stay untouched")
    G_reader_settings.saveSetting, G_reader_settings.delSetting = save, del
end
settings[M.SETTING] = nil

local updated = 0
local home_ui = { file_chooser = { updateItems = function() updated = updated + 1 end } }
-- The cover grid's patch wraps the builder, so the tile class is one function further.
local MosaicMenuItem = { paintTo = function() return "tile" end }
local function build() return MosaicMenuItem end
T.module("mosaicmenu", { _updateItemsBuildUI = function() return build() end })
local Grid = { paintTo = function() return "grid" end, pageItems = function() return 1, 22 end }
T.module("fern_library_folder", { open = function() return Grid end })
local plugin = { ui = home_ui, addToMainMenu = function(_, rows) rows.library_grid_layout = {} end }
registry.run("coverbrowser", plugin)
registry.run("coverbrowser", plugin)
local rows = {}
plugin:addToMainMenu(rows)
T.check(rows.library_grid_layout, "the plugin's own rows stay")
local row = rows.library_reading_progress
T.check(row.text == "Reading progress" and not row.sub_item_table, "one checkbox")
T.eq(row.checked_func(), true, "checked at first")
local writes, saveSetting = 0, G_reader_settings.saveSetting
function G_reader_settings.saveSetting(...) writes = writes + 1; return saveSetting(...) end
row.callback()
T.eq(writes, 1, "a tap saves the setting once")
T.check(settings[M.SETTING] == false and not row.checked_func(), "a tap turns it off")
T.eq(updated, 1, "and Home is drawn again at once")
row.callback()
T.check(settings[M.SETTING] == true and row.checked_func() and updated == 2, "another tap turns it on")
T.eq(writes, 2, "saved once too, and looking at it saves nothing")
G_reader_settings.saveSetting = saveSetting
local reader = { addToMainMenu = function() end }
registry.run("coverbrowser", reader)
rows = {}
reader:addToMainMenu(rows)
T.eq(rows.library_reading_progress, nil, "in a book the row is not offered")

-- ── Where the number comes from ─────────────────────────────────────────
infos = {
    ["/books/new.epub"] = { been_opened = false },
    ["/books/half.epub"] = { been_opened = true, percent_finished = 0.47, status = "reading" },
    ["/books/done.epub"] = { been_opened = true, percent_finished = 0.83, status = "complete" },
    ["/books/end.epub"] = { been_opened = true, percent_finished = 1, status = "reading" },
    ["/books/none.epub"] = { been_opened = true, status = "reading" },
}
for name, want in pairs({ new = "0 false", half = "0.47 false", done = "1 true", ["end"] = "1 true", none = "0 false" }) do
    local progress = M.progressOf("/books/" .. name .. ".epub")
    T.eq(progress.part .. " " .. tostring(progress.done), want, "the progress of a book, " .. name)
end
T.eq(M.progressOf(nil), nil, "no book, no progress")

-- ── A tile of Home ──────────────────────────────────────────────────────
local home_window = { dithered = true }
local menu = { name = "filemanager", display_mode_type = "mosaic", _do_cover_images = true, path = "/books/",
    ui = {}, show_parent = home_window, page = 1 }
local function tile(name, fields)
    local cover = { dimen = { x = 100, y = 200, w = 212, h = 318 } }
    local item = { entry = { is_file = true, path = "/books/" .. name }, menu = menu, _underline_container = { { cover } } }
    item[1] = item._underline_container
    item[1].dimen = { x = 90, y = 190, w = 240, h = 340 }
    for key, value in pairs(fields or {}) do item[key] = value end
    return item, cover
end
-- What a paint of the tile draws: the label, "seal", or nothing.
local function paint(item)
    local canvas = R.canvas()
    R.texts = {}
    T.eq(MosaicMenuItem.paintTo(item, canvas, 0, 0), "tile", "the tile's own paint goes first")
    local text = {}
    for i, line in ipairs(R.texts) do text[i] = line.text end
    if #canvas.layers == 0 then return "nothing", canvas.layers end
    return #text > 0 and table.concat(text, " ") or "seal", canvas.layers
end
local function waiting() return #ui.manager._task_queue end
-- Refreshes asked for since the last look, resolved as the UI manager would after the paint.
local function refreshes()
    local list = {}
    for i, sent in ipairs(ui.refreshes) do
        local mode, region, dither = sent.mode, sent.region, nil
        if type(mode) == "function" then mode, region, dither = mode() end
        list[i] = { widget = sent.widget, mode = mode, region = region, dither = dither }
        ui.refreshes[i] = nil
    end
    return list
end

reads = 0
local item, cover = tile("half.epub")
T.eq(paint(item), "47%", "a book the list knows gets its ribbon at once")
T.eq(reads + waiting(), 0, "without reading anything")
-- Stock refreshes a late cover through the tile's refresh_dimen, which the ribbon must leave as it is.
cover.dimen = { x = 110, y = 225, w = 192, h = 288 }
local area = { x = 100, y = 200, w = 212, h = 318 }
item.refresh_dimen = area
local _, layers = paint(item)
T.check(layers[1].x + layers[1].w == 302 and layers[1].y == 225, "a cover that arrives late moves the ribbon to its corner")
T.check(item.refresh_dimen == area and area.x == 100 and area.y == 200 and area.w == 212 and area.h == 318,
    "the area stock refreshes for that cover stays the same, to the pixel")

-- A Storyteller book on the Kobo skips stock's own look at the book.
BookList.book_info_cache["/books/done.epub"] = nil
local linked = tile("done.epub")
linked.entry.storyteller_book, linked.entry.storyteller_local = {}, true
T.eq(paint(linked), "nothing", "a book the list does not know yet is painted without a ribbon")
T.check(reads == 0 and waiting() == 1, "and read after the paint")
ui.tick()
T.eq(reads, 1, "once")
local sent = refreshes()
T.check(#sent == 1 and sent[1].widget == home_window and sent[1].mode == "ui", "then Home paints again")
T.eq(sent[1].region, linked[1].dimen, "only that tile")
T.eq(sent[1].dither, true, "still dithered")
T.eq(paint(linked), "seal", "a finished book gets the seal")
T.eq(reads, 1, "and is not read again")
BookList.book_info_cache["/books/new.epub"] = nil
local new = tile("new.epub")
paint(new)
ui.tick()
refreshes()
T.eq(paint(new), "TO READ", "a book never opened says so")

reads = 0
local remote = tile("remote.epub")
remote.entry.storyteller_book = {}
T.eq(paint(remote), "nothing", "a book only on the server has no Reading progress")
T.eq(paint(tile("sub", { is_directory = true })), "nothing", "nor has a folder")
menu.path = "/books/sub"
T.eq(paint(item), "nothing", "nor any tile outside Home")
menu.path = "/books/"
T.eq(reads + waiting(), 0, "and nothing is read for them")
menu.ui.selected_files = {}
T.eq(paint(item), "nothing", "Select books hides the ribbons")
menu.ui.selected_files = nil
settings[M.SETTING] = false
T.eq(paint(tile("half.epub")), "nothing", "without Reading progress a tile has none")
T.eq(reads + waiting(), 0, "and nothing is read")
settings[M.SETTING] = true

-- The rounding of an older version does not move the ribbon on Hardcover's square covers.
local before = select(2, paint(item))
settings.library_grid_radius, menu._fern_hardcover = 18, {}
local after = select(2, paint(item))
T.check(after[1].x == before[1].x and after[1].w == before[1].w, "Hardcover's square covers keep the ribbon in their corner")
settings.library_grid_radius, menu._fern_hardcover = nil, nil

-- A tile left behind by a page turn is not painted again.
BookList.book_info_cache["/books/end.epub"] = nil
paint(tile("end.epub"))
menu.page = 2
ui.tick()
T.eq(#refreshes(), 0, "a page turned before its books were read paints nothing again")
menu.page = 1

-- ── The current book ────────────────────────────────────────────────────
-- It has a row of its own; the marks belong to the cover in it.
local current = tile("half.epub", { _fern_current_painted = true })
local face = { x = 800, y = 120, w = 212, h = 318 }
local box = M.paintCurrentBook(current, R.canvas(), face)
T.check(box.text == "47%" and box.x + box.w == 1012, "the current book has its ribbon on the visible cover")
T.eq(paint(current), "nothing", "and not a second one as a tile")
settings[M.SETTING] = false
T.eq(M.paintCurrentBook(current, R.canvas(), face), nil, "it follows the setting")
settings[M.SETTING] = true
menu.ui.selected_files = {}
T.eq(M.paintCurrentBook(current, R.canvas(), face), nil, "and Select books")
menu.ui.selected_files = nil
T.eq(M.paintCurrentBook(remote, R.canvas(), face), nil, "a book only on the server has none here either")

-- ── Home folder view ────────────────────────────────────────────────────
local books = {}
for i = 1, 20 do
    local path = "/books/sub/book-" .. i .. ".epub"
    if i % 2 == 0 then infos[path] = { been_opened = true, percent_finished = i / 40, status = "reading" } end
    books[i] = { is_file = true, path = path,
        _fern_bounds = { x = 10 + (i - 1) % 5 * 130, y = 20 + math.floor((i - 1) / 5) * 200, w = 120, h = 180 } }
end
books[21] = { is_file = false, path = "/books/sub/more", _fern_bounds = { x = 0, y = 0, w = 120, h = 180 } }
books[22] = { is_file = true, path = "/remote", storyteller_book = {}, _fern_bounds = { x = 0, y = 0, w = 120, h = 180 } }
local panel = { visible = true }
local grid = setmetatable({ items = books, manager = {}, panel = panel, page = 1, has_cover = true }, { __index = Grid })
local function ribbons()
    local canvas, count = R.canvas(), 0
    T.eq(Grid.paintTo(grid, canvas), "grid", "the folder's own paint goes first")
    for _, layer in ipairs(canvas.layers) do if R.color(layer) == "#fff8de" then count = count + 1 end end
    return count
end
reads = 0
T.eq(ribbons(), 0, "a folder seen for the first time is painted without ribbons")
T.check(reads == 0 and waiting() == 1, "its books are read after the paint")
local ticks, most = 0, 0
while waiting() > 0 and ticks < 50 do
    local count = reads
    ui.tick()
    ticks, most = ticks + 1, math.max(most, reads - count)
end
T.eq(reads, 20, "each once")
T.check(most <= M.READ_BATCH and M.READ_BATCH <= 5 and ticks >= 4, ("a few at a time: %d in one tick, %d ticks"):format(most, ticks))
sent = refreshes()
T.check(#sent == 20 and sent[1].widget == panel, "then the folder paints them again")
T.eq(sent[1].region, books[1]._fern_bounds, "each only its cover")
reads = 0
T.eq(ribbons(), 20, "every book on the Kobo has a ribbon")
T.eq(reads + waiting(), 0, "from the list now")
grid.manager.selected_files = {}
T.eq(ribbons(), 0, "Select books hides them here too")
grid.manager.selected_files = nil
BookList.book_info_cache = {}
for _, book in ipairs(books) do book._fern_progress = nil end
ribbons()
grid.page = 2
while waiting() > 0 do ui.tick() end
T.eq(#refreshes(), 0, "a folder turned to another page paints nothing again")

-- ── Late updates in color ───────────────────────────────────────────────
-- What arrives after a paint joins in one color partial refresh, where the screen can do one.
local Geom = require("ui/geometry")
local radio, late = Geom:new{ x = 322, y = 0, w = 110, h = 116 }, Geom:new{ x = 52, y = 152, w = 1160, h = 402 }
local avoided = false
ui.manager.avoidFlashOnNextRepaint = function() avoided = true end
ui.manager:show(home_window)
refreshes()
local function queue(region) return M.queueHomeColorRefresh(menu, home_window, function() return region end) end
T.check(not queue(radio), "a screen without the color waveform keeps stock's refresh")
screen.hw_dithering, screen.waveform_color_reagl = true, 11
T.check(queue(radio) and queue(late), "the status bar's icon and a late cover are taken together")
T.eq(#ui.refreshes, 1, "in one refresh")
sent = refreshes()[1]
T.check(sent.widget == home_window and sent.mode == "partial" and sent.dither, "a dithered partial one of Home")
T.eq(tostring(sent.region), tostring(Geom:new{ x = 52, y = 0, w = 1160, h = 554 }), "over both")
T.check(avoided, "that never becomes a flash")
avoided = false
queue(radio)
local dialog = {}
ui.manager:show(dialog)
sent = refreshes()[1]
T.check(sent.mode == "ui" and not avoided, "a window opened before the paint makes it an ordinary refresh")
T.check(not queue(radio), "and under a window it is not used")
ui.manager:close(dialog)
settings.avoid_flashing_ui = true
T.check(not queue(radio), "nor with Avoid mandatory black flashes in UI")
settings.avoid_flashing_ui = nil
screen.night_mode = true
T.check(not queue(radio), "nor in Night mode")
T.finish()
