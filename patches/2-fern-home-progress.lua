-- Reading progress on Home, the current book and books in the Home folder view.
-- Local books get an ivory ribbon with a percentage or a seal when finished.
-- Paint from the book list's cache. Read misses in batches after painting and
-- refresh only the affected tiles. The raised ribbon overlaps the binding.
local Device = require("device")
local _ = require("gettext")
local Screen = Device.screen

local floor, max, min = math.floor, math.max, math.min
local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"

local M = {}
M.SETTING = "fern_home_progress"
local sage = { 0x17, 0x63, 0x43 }
M.READ_BATCH = 4        -- books read per UI tick after a paint

-- ── Settings ────────────────────────────────────────────────────────────
local function setting(key)
    return G_reader_settings and G_reader_settings:readSetting(key)
end

function M.active()
    local enabled = setting(M.SETTING)
    return enabled == nil or enabled == true
end

-- The settings of the marks before the ribbon. Where they were turned off, Reading progress is
-- turned off once, so the ribbon doesn't appear; on is its default. Then they are deleted.
function M.retireOldMarks(settings)
    local bar = settings:readSetting("fern_home_progress_bar")
    local percentage = settings:readSetting("fern_home_progress_bubble")
    local shown = bar == "under" or bar == "inside" or percentage == true
    if settings:readSetting(M.SETTING) == nil and not shown and (bar == "off" or percentage == false) then
        settings:saveSetting(M.SETTING, false)
    end
    for _, key in ipairs({ "fern_home_progress_bar", "fern_home_progress_bubble", "fern_home_progress_colors" }) do
        if settings:readSetting(key) ~= nil then settings:delSetting(key) end
    end
end
if G_reader_settings then M.retireOldMarks(G_reader_settings) end

-- ── Colors in use ───────────────────────────────────────────────────────
local tile_module
local function tile()
    if tile_module == nil then
        tile_module = false
        local load = loadfile(patch_dir .. "storyteller-home/StorytellerHomeTile.lua")
        local ok, module = pcall(function() return load and load() end)
        if ok and type(module) == "table" and module.paintRibbon then tile_module = module end
    end
    return tile_module or nil
end
-- For Reading progress and the loading bar.
function M.colors()
    local t = tile()
    if t then return t.ribbonFill() end
    return sage
end

-- ── A Reading status the reader chose ───────────────────────────────────
-- Kept inside the sidecar's own summary, in the same write as the status, and in
-- the book list's cache. Without this patch the mark means nothing to KOReader.
M.CHOSEN = "fern_status_chosen"
local choosing = false -- a status row was tapped; its save comes next
local last_saved = {}  -- the last save: which book, and whether it has the mark

local function openBook(file)
    local reader = package.loaded["apps/reader/readerui"]
    local ui = type(reader) == "table" and reader.instance
    return ui and ui.document and ui.document.file == file and ui.doc_settings or nil
end

-- The Home book sheet, while it is open.
local function homeBookSheet()
    local manager = package.loaded["apps/filemanager/filemanager"]
    local ui = type(manager) == "table" and manager.instance
    local home = ui and ui.file_chooser and ui.file_chooser._storyteller_home
    return home and home.book_popup
end

local function atStart(doc)
    return tonumber((doc:readSetting("percent_finished"))) == 0
        and doc:readSetting("last_xpointer") == nil and doc:readSetting("last_page") == nil
end

function M.hookBookList(BookList)
    if type(BookList) ~= "table" or BookList._fern_status_hooked or not BookList.hasBookInfoCache
            or not BookList.setBookInfoCache or not BookList.setBookInfoCacheProperty then return end
    BookList._fern_status_hooked = true
    local setInfo, setProperty = BookList.setBookInfoCache, BookList.setBookInfoCacheProperty
    function BookList.setBookInfoCache(file, doc, ...)
        local known = BookList.hasBookInfoCache(file)
        setInfo(file, doc, ...)
        local summary = doc:readSetting("summary")
        local chosen = type(summary) == "table" and summary.status == "reading" and summary[M.CHOSEN] == true
        -- Reset reading progress hands over the sidecar it just saved: the book
        -- starts over, with Reading set by the reset and not by the reader.
        if chosen and known and homeBookSheet() and atStart(doc) then
            summary[M.CHOSEN] = nil
            -- Not saved: the sidecar still has the mark, so the ribbon goes by it now
            -- too. The reset was saved, and its row is gone: no error to show there.
            if doc:flush(nil, true) then chosen = false end
        end
        BookList.book_info_cache[file][M.CHOSEN] = chosen or nil
    end
    -- KOReader calls this with "status" only after the reader chose one.
    function BookList.setBookInfoCacheProperty(file, name, value, ...)
        setProperty(file, name, value, ...)
        if name ~= "status" then return end
        local doc, chosen = openBook(file), false
        local summary = doc and doc:readSetting("summary")
        if type(summary) == "table" then -- in the open book, saved when it closes
            chosen = value == "reading"
            summary[M.CHOSEN] = chosen or nil
        elseif last_saved.file == file then
            chosen = last_saved.chosen
        end
        BookList.book_info_cache[file][M.CHOSEN] = chosen or nil
    end
end

-- A summary is also saved for a rating or a review: then no status was chosen.
local function statusChanged(BookList, doc, summary)
    if choosing then return true end
    local stored = type(doc) == "table" and doc:readSetting("summary")
    if not stored then return true end
    if stored ~= summary then return stored.status ~= summary.status end
    local info = BookList.book_info_cache[doc:readSetting("doc_path")]
    return info ~= nil and info.status ~= nil and info.status ~= summary.status
end

function M.hookStatusActions(util, BookList)
    if type(util) ~= "table" or util._fern_status_hooked or not (BookList and BookList._fern_status_hooked)
            or not util.saveSummary or not util.genStatusButtonsRow then return end
    util._fern_status_hooked = true
    local saveSummary, genStatusButtonsRow = util.saveSummary, util.genStatusButtonsRow
    function util.saveSummary(doc, summary, ...)
        if summary.status ~= "reading" then
            summary[M.CHOSEN] = nil
        elseif statusChanged(BookList, doc, summary) then
            summary[M.CHOSEN] = true
        end
        choosing = false
        last_saved.file = type(doc) == "table" and doc:readSetting("doc_path") or doc
        last_saved.chosen = summary[M.CHOSEN] == true
        return saveSummary(doc, summary, ...)
    end
    function util.genStatusButtonsRow(doc, ...)
        local row = genStatusButtonsRow(doc, ...)
        for _, button in ipairs(row) do
            local callback = button.callback
            button.callback = callback and function(...)
                choosing = true
                return callback(...)
            end
        end
        -- KOReader disables the status a book has, and Reset reading progress sets
        -- Reading. On the Home book sheet that row stays open to a tap while the
        -- book says To read, so that the reader can choose Reading after a reset.
        local reading = row[1]
        if reading and reading.enabled == false and type(doc) == "table" and M.active() and homeBookSheet() then
            local summary = doc:readSetting("summary")
            if type(summary) == "table" and summary.status == "reading" and not summary[M.CHOSEN]
                    and (tonumber((doc:readSetting("percent_finished"))) or 0) <= 0 then
                reading.enabled = true
            end
        end
        return row
    end
end

-- ── Progress ────────────────────────────────────────────────────────────
local function bookList()
    local ok, BookList = pcall(require, "ui/widget/booklist")
    if ok and type(BookList) == "table" then return BookList end
end

-- A known unopened book displays zero without writing any reading state.
function M.progressFrom(info)
    if type(info) ~= "table" or info.been_opened == nil then return end
    if not info.been_opened then return { part = 0, done = false } end
    local part = max(0, min(1, tonumber(info.percent_finished) or 0))
    local done = info.status == "complete" or part >= 1
    if done then part = 1 end
    -- On hold is always the reader's choice. Reading is also what KOReader itself
    -- gives every book it opens, so that one counts only with the mark below.
    local chosen = info.status == "abandoned" or info.status == "reading" and info[M.CHOSEN] == true
    return { part = part, done = done, chosen = chosen }
end

-- Reads the book's info (the sidecar when the cache lacks it): never in a paint.
function M.progressOf(path, getBookInfo)
    if type(path) ~= "string" or path == "" then return end
    if not getBookInfo then
        local BookList = bookList()
        getBookInfo = BookList and BookList.getBookInfo
    end
    if not getBookInfo then return end
    local ok, info = pcall(getBookInfo, path)
    if not ok then return end
    return M.progressFrom(info)
end

-- The book list's cached info for a path, or nil when it would take a read
-- (stock BookList.hasBookInfoCache: known unopened, or opened with a status).
function M.cachedInfo(path)
    local BookList = bookList()
    local cache = BookList and BookList.book_info_cache
    local info = type(cache) == "table" and cache[path]
    if type(info) ~= "table" then return end
    if BookList.hasBookInfoCache then
        if not BookList.hasBookInfoCache(path) then return end
    elseif not (info.been_opened == false or info.status ~= nil) then
        return
    end
    return info
end

-- Books to read after the paint: a few per UI tick. Once the results are
-- available, repaint the affected tiles together.
local reads = { list = {}, by_path = {}, repaints = {}, scheduled = false }
local function uimanager()
    local ok, UIManager = pcall(require, "ui/uimanager")
    if ok and type(UIManager) == "table" then return UIManager end
end
local scheduleReads
local function readBatch()
    reads.scheduled = false
    local n = 0
    while n < M.READ_BATCH and reads.list[1] do
        local job = table.remove(reads.list, 1)
        reads.by_path[job.path] = nil
        if M.progressOf(job.path) then
            for _, repaint in pairs(job.repaints) do reads.repaints[#reads.repaints + 1] = repaint end
        end
        n = n + 1
    end
    if reads.list[1] then return scheduleReads() end
    local repaints = reads.repaints
    reads.repaints = {}
    for _, repaint in ipairs(repaints) do
        local ok, err = pcall(repaint)
        if not ok then M._warn(err) end
    end
end
scheduleReads = function()
    if reads.scheduled then return end
    local UIManager = uimanager()
    if not (UIManager and UIManager.nextTick) then return end
    reads.scheduled = true
    UIManager:nextTick(readBatch)
end
-- Queue a read; `key` (the tile) keeps one repaint per tile.
function M.queueRead(path, key, repaint)
    local job = reads.by_path[path]
    if not job then
        job = { path = path, repaints = {} }
        reads.by_path[path] = job
        reads.list[#reads.list + 1] = job
    end
    if key and repaint then job.repaints[key] = repaint end
    scheduleReads()
end

-- Use a two-line label at zero until the reader chooses a Reading status. Keep
-- nonzero progress rounded down, even when it is under 1%. The epsilon fixes
-- floating-point rounding at whole percentages.
function M.label(progress)
    if progress.done then return nil end
    if progress.part == 0 and not progress.chosen then return _("TO\nREAD") end
    return ("%d%%"):format(min(99, floor(progress.part * 100 + 1e-9)))
end

function M.paint(bb, bounds, progress, options)
    if not progress or not M.active() then return end
    local t = tile()
    if not t then return end
    return t.paintRibbon(bb, bounds, progress.done and "finished" or M.label(progress), M.colors(), options)
end

-- ── Home tiles ──────────────────────────────────────────────────────────
local function homePath()
    local chrome = package.loaded.kobo_reader_chrome
    if chrome and chrome.homePath then return chrome.homePath() end
    local ok, util = pcall(require, "apps/filemanager/filemanagerutil")
    return ok and util.getHomeFolder() or nil
end

function M.isHomeGrid(menu)
    if not (menu and menu.name == "filemanager" and menu.display_mode_type == "mosaic"
            and menu._do_cover_images and menu.path) then
        return false
    end
    local home = homePath()
    return home ~= nil and menu.path:gsub("/+$", "") == home:gsub("/+$", "")
end

-- Combine late Home updates before sending the color waveform. Resolve
-- the regions after paint, when the ribbon and its tile have their bounds.
local color_updates = {}
function M.queueHomeColorRefresh(menu, parent, get_region, status_update)
    local UIManager = uimanager()
    if not (Device.model == "Kobo_monza" and Screen.hw_dithering and Screen:isColorEnabled()
            and Screen.waveform_color_reagl and not Screen.night_mode
            and not setting("avoid_flashing_ui") and M.isHomeGrid(menu)
            and UIManager and UIManager.avoidFlashOnNextRepaint
            and UIManager:getTopmostVisibleWidget() == parent) then return false end
    local regions = color_updates[parent]
    if regions then
        regions[#regions + 1] = get_region
        regions.status_update = status_update or regions.status_update
        return true
    end
    color_updates[parent] = {get_region, status_update = status_update}
    UIManager:setDirty(parent, function()
        local pending = color_updates[parent]
        color_updates[parent] = nil
        local Geom = require("ui/geometry")
        local bounds = {}
        for _, get in ipairs(pending) do
            bounds[#bounds + 1] = get()
        end
        local region = Geom.boundingBox(bounds)
        if region then
            if UIManager:getTopmostVisibleWidget() ~= parent then
                return "ui", region, parent.dithered
            end
            -- Let the status bar recognize this rectangle after KOReader merges other updates.
            if pending.status_update then pending.status_update(region) end
            UIManager:avoidFlashOnNextRepaint()
            return "partial", region, true
        end
    end)
    return true
end

-- A tile's progress. A paint uses only the book list's cache, so a new status shows
-- in the next one, also in the Home folder view, which keeps its tiles. While the
-- cache has no answer, as after Undo in Select books, the tile shows what it showed
-- last (false: no marks). The miss is read after the paint, and `repaint(tile)`
-- gives the repaint to run when the book's info is available.
function M.tileProgress(tile_item, path, repaint)
    local info = M.cachedInfo(path)
    if info then
        tile_item._fern_progress = M.progressFrom(info) or false
    elseif type(path) == "string" and path ~= "" then
        M.queueRead(path, tile_item, repaint and repaint(tile_item))
    end
    return tile_item._fern_progress or nil
end

function M._warn(err)
    if M._warned then return end
    M._warned = true
    local ok, logger = pcall(require, "logger")
    if ok then logger.warn("Home reading progress:", err) end
end
local warnOnce = M._warn

local function coverFrame(item)
    local container = item._underline_container and item._underline_container[1]
    return item._storyteller_frame or (container and container[1])
end

local function tileRect(item)
    local container = item[1]
    if container and container.dimen and container.dimen.x then return container.dimen end
    return item.dimen
end

local function ribbonRegion(region, cover, rise)
    if not (region and cover and cover.y and rise) then return region end
    local top = max(0, cover.y - rise)
    if top >= region.y then return region end
    return require("ui/geometry"):new{
        x = region.x, y = top, w = region.w, h = region.h + region.y - top,
    }
end

-- After a read, repaint the tile if Home still shows its page.
local function homeRepaint(item)
    local menu = item.menu
    local page, path = menu and menu.page, menu and menu.path
    return function()
        if not (menu and menu.page == page and menu.path == path and M.isHomeGrid(menu)) then return end
        local UIManager, parent = uimanager(), menu.show_parent
        if not (UIManager and parent) then return end
        local function region()
            local frame = coverFrame(item)
            return ribbonRegion(tileRect(item), frame and frame.dimen, item._fern_ribbon_rise)
        end
        if M.queueHomeColorRefresh(menu, parent, region) then return end
        UIManager:setDirty(parent, function()
            return "ui", region(), parent.dithered
        end)
    end
end

local function localBook(entry)
    return entry and entry.is_file and not entry.is_directory
        and (not entry.storyteller_book or entry.storyteller_local)
end

local function paintCover(item, bb, bounds, hardcover_rise)
    local entry, menu = item.entry, item.menu
    if item.is_directory or not localBook(entry) or not M.active() or not M.isHomeGrid(menu) then return end
    if menu.ui and menu.ui.selected_files ~= nil then return end
    local frame = coverFrame(item)
    local t = tile()
    if not t then return end
    bounds = bounds or frame and frame.dimen
    if not (bounds and bounds.x and bounds.y) then return end
    local options = hardcover_rise and { hardcover_rise = hardcover_rise }
    return M.paint(bb, bounds, M.tileProgress(item, entry.path or item.filepath, homeRepaint), options)
end

function M.paintItem(item, bb)
    if item._fern_current_painted then return end
    return paintCover(item, bb, nil, item._fern_ribbon_rise)
end

-- The current book has a full row to tap, but its marks belong to the
-- visible cover. Keep the same cache, style and percentage as other books.
function M.paintCurrentBook(item, bb, bounds, hardcover_rise)
    return paintCover(item, bb, bounds, hardcover_rise)
end

function M.hookItem(Item)
    if not Item or Item._fern_progress_hooked then return end
    Item._fern_progress_hooked = true
    local paintTo = Item.paintTo
    function Item:paintTo(bb, x, y)
        local result = paintTo(self, bb, x, y)
        local ok, err = pcall(M.paintItem, self, bb)
        if not ok then warnOnce(err) end
        return result
    end
end

-- ── Home folder view ────────────────────────────────────────────────────
local function folderRepaint(grid)
    local page, panel = grid.page, grid.panel
    return function(item)
        return function()
            if not (panel and panel.visible ~= false and grid.page == page) then return end
            local UIManager = uimanager()
            if not UIManager then return end
            UIManager:setDirty(panel, function()
                return "ui", ribbonRegion(item._fern_bounds, item._fern_bounds, item._fern_ribbon_rise),
                    grid.has_cover or nil
            end)
        end
    end
end

function M.paintFolder(grid, bb)
    local first, last = grid:pageItems()
    if grid.manager and grid.manager.selected_files ~= nil then return end
    local repaint = folderRepaint(grid)
    for index = first, last do
        local item = grid.items[index]
        if localBook(item) and item._fern_bounds then
            local options = item._fern_ribbon_rise and { hardcover_rise = item._fern_ribbon_rise }
            M.paint(bb, item._fern_bounds, M.tileProgress(item, item.path, repaint), options)
        end
    end
end

function M.hookGrid(Grid)
    if not Grid or Grid._fern_progress_hooked or not Grid.paintTo then return end
    Grid._fern_progress_hooked = true
    local paintTo = Grid.paintTo
    function Grid:paintTo(bb, x, y)
        local result = paintTo(self, bb, x, y)
        if M.active() then
            local ok, err = pcall(M.paintFolder, self, bb)
            if not ok then warnOnce(err) end
        end
        return result
    end
end

-- ── Settings › Library ──────────────────────────────────────────────────
function M.menu(ui)
    return {
        text = _("Reading progress"),
        checked_func = M.active,
        callback = function()
            G_reader_settings:saveSetting(M.SETTING, not M.active())
            local chooser = ui and ui.file_chooser
            if chooser and chooser.updateItems then chooser:updateItems() end
        end,
    }
end

-- ── Hooks ───────────────────────────────────────────────────────────────
local function upvalue(fn, name, depth)
    if type(fn) ~= "function" then return end
    local i, nested = 1, {}
    while true do
        local key, value = debug.getupvalue(fn, i)
        if not key then break end
        if key == name then return value end
        if type(value) == "function" then nested[#nested + 1] = value end
        i = i + 1
    end
    if depth > 0 then
        for _, f in ipairs(nested) do
            local found = upvalue(f, name, depth - 1)
            if found then return found end
        end
    end
end
M._upvalue = upvalue

function M.install(plugin)
    local ok_util, util = pcall(require, "apps/filemanager/filemanagerutil")
    if ok_util then M.hookStatusActions(util, bookList()) end
    local ok_mosaic, mosaic = pcall(require, "mosaicmenu")
    if ok_mosaic and mosaic then
        M.hookItem(upvalue(mosaic._updateItemsBuildUI, "MosaicMenuItem", 3))
    end
    local folder = package.loaded.fern_library_folder
    if folder and folder.open then M.hookGrid(upvalue(folder.open, "Grid", 1)) end
    if plugin and plugin.addToMainMenu and not plugin._fern_progress_menu then
        plugin._fern_progress_menu = true
        local addToMainMenu = plugin.addToMainMenu
        function plugin:addToMainMenu(menu_items)
            addToMainMenu(self, menu_items)
            if self.ui and self.ui.file_chooser then menu_items.library_reading_progress = M.menu(self.ui) end
        end
    end
end

M.hookBookList(bookList()) -- before a book or a list fills the cache
package.loaded.fern_home_progress = M
local ok_patch, userpatch = pcall(require, "userpatch")
if ok_patch and userpatch and userpatch.registerPatchPluginFunc then
    userpatch.registerPatchPluginFunc("coverbrowser", M.install)
end
return M
