--[[
Fern floating Home folder (Decision: "A folder on Home floats over Home like an
iOS folder: opaque background, the Home grid scaled down to fit the same aspect
ratio").

Tapping a folder tile on Home's cover grid opens the folder as a floating Home
sheet (2-kobo-home-sheets.lua: the same paper, outline, shadow, serif title, ×
and header rule) over Home, which stays as it was around it. Inside, the folder
shows Home's grid scaled down with the same columns, rows, gaps and crop.
Every length uses one scale factor, so the grid keeps Home's aspect ratio.
- A tap opens a book (or toggles it while selecting); a hold opens Home's book
  sheet, or the folder sheet for a subfolder.
- A subfolder opens as the next level of the file browser above Home; floating
  panels never stack.
- ×, a tap outside and the Back key close it; Home returns on the same page.
  Opening a book closes it with Home's other sheets (closeAll).
- It is not modal: a window one of its sheets opens (Book information,
  Rename, Open with…) shows above it, and the folder is still there after.
- Books Home has not indexed yet get their covers extracted in the
  background, as on Home; each tile repaints alone ("ui") when its cover
  is in, as Home's tiles do.
- Swipes and the page buttons turn the folder's pages; "n / m" shows under the
  grid when the folder has more than one page.

Refresh: one regional update opens the panel or turns a page. It takes
Home's "full" with dithering when the page shows covers and "ui" otherwise.
A page turn updates the grid and pager together, leaving the header alone.
A late cover repaints its own tile with "ui". A rename, delete or move
in the open folder takes the panel's one update too (panel:reload). Closing takes
Home's own close cleanup. The only timer is the
cover extraction check, which runs while an extraction this panel started is
going and stops when the panel closes.

Delete this file to restore the stock folder screen.
]]
local BB = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local FileChooser = require("ui/widget/filechooser")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local T = require("ffi/util").template
local _ = require("gettext")
local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end
local Screen = Device.screen

local patch_dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local M = {}
local has_binding, Hardcover = pcall(dofile, patch_dir .. "FernHardcover.lua")

local function sheets() return package.loaded.kobo_home_sheets end

local function setting(key, default)
    local value = G_reader_settings:readSetting(key)
    if Screen:getWidth() > Screen:getHeight() then
        local landscape = G_reader_settings:readSetting(key .. "_landscape")
        if landscape ~= nil then value = landscape end
    end
    return tonumber(value) or default
end

local function homePath()
    local chrome = package.loaded.kobo_reader_chrome
    if chrome and chrome.homePath then return chrome.homePath() end
    return require("apps/filemanager/filemanagerutil").getHomeFolder()
end

local function isHomeGrid(chooser)
    if chooser.name ~= "filemanager" or chooser.display_mode_type ~= "mosaic" or not chooser.path then
        return false
    end
    local home = homePath()
    return home ~= nil and chooser.path:gsub("/+$", "") == home:gsub("/+$", "")
end
M.isHomeGrid = isHomeGrid

-- Home's grid as the cover-grid patch lays it out (2-clean-library-grid.lua),
-- read from the live chooser; the defaults only serve a chooser that has not
-- measured yet.
function M.homeGrid(chooser)
    local inner = chooser.inner_dimen or Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    local w, h = inner.w, inner.h - (chooser.others_height or 0)
    local cols, rows = chooser.nb_cols or 4, chooser.nb_rows or 3
    local gap = chooser.item_margin or Screen:scaleBySize(setting("library_grid_gap", 8))
    local margin = Screen:scaleBySize(setting("library_grid_side_margin", 16))
    local iw = chooser.item_width or math.floor((w - 2 * margin - (cols - 1) * gap) / cols)
    local ih = chooser.item_height or math.floor(iw * 3 / 2)
    local row_gap = chooser._library_row_gap or gap
    return {
        w = w, h = h, cols = cols, rows = rows, gap = gap, row_gap = row_gap, iw = iw, ih = ih,
        left = chooser._library_grid_left or math.floor((w - cols * iw - (cols - 1) * gap) / 2),
        top = chooser._library_grid_top or math.max(0, math.floor((h - rows * ih - (rows - 1) * row_gap) / 2)),
        radius = 0,
        tolerance = math.max(0, math.min(30, setting("library_grid_crop_tolerance", 12))),
    }
end

-- ── Covers ──────────────────────────────────────────────────────────────
local function coverOf(path)
    local ok, manager = pcall(require, "bookinfomanager")
    if not ok or not manager then return end
    local found, info = pcall(manager.getBookInfo, manager, path, true)
    if found and info and info.cover_bb and not info.ignore_cover then return info.cover_bb, info end
    return nil, found and info or nil
end

-- The cover cropped to the tile within the crop tolerance, else fitted, as on Home.
local function scaledCover(image, w, h, tolerance)
    local RenderImage = require("ui/renderimage")
    local iw, ih = image:getWidth(), image:getHeight()
    local scale = math.max(w / iw, h / ih)
    local sw, sh = math.max(w, math.floor(iw * scale + 0.5)), math.max(h, math.floor(ih * scale + 0.5))
    local keep = 1 - tolerance / 100
    if w / sw < keep or h / sh < keep then
        scale = math.min(w / iw, h / ih)
        local fw, fh = math.max(1, math.floor(iw * scale + 0.5)), math.max(1, math.floor(ih * scale + 0.5))
        return RenderImage:scaleBlitBuffer(image, fw, fh, false), 0, 0
    end
    local scaled = RenderImage:scaleBlitBuffer(image, sw, sh, false)
    return scaled, math.floor((sw - w) / 2), math.floor((sh - h) / 2)
end

local function fillRoundedRect(bb, x, y, w, h, color, r)
    if BB.isColor8(color) then bb:paintRoundedRect(x, y, w, h, color, r)
    else bb:paintRoundedRectRGB32(x, y, w, h, color, r) end
end

-- ── The grid inside the panel ───────────────────────────────────────────
local Grid = InputContainer:extend{}
local Hills

function Grid:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = self.width, h = self.height }
    local range = function() return self.dimen end
    self.ges_events = {
        Tap = { GestureRange:new{ ges = "tap", range = range } },
        Hold = { GestureRange:new{ ges = "hold", range = range } },
        Swipe = { GestureRange:new{ ges = "swipe", range = range } },
    }
    self.cache, self.recent_pages = {}, {}
    if has_binding and G_reader_settings:nilOrTrue("library_hardcover") then
        self.binding = Hardcover
    end
end

function Grid:getSize() return Geom:new{ w = self.width, h = self.height } end

function Grid:tileRect(index)
    local g, s = self.grid, self.s
    local slot = (index - 1) % (g.cols * g.rows)
    local col, row = slot % g.cols, math.floor(slot / g.cols)
    local x = self.ox + math.floor((g.left + col * (g.iw + g.gap)) * s + 0.5)
    local y = self.oy + math.floor((g.top + row * (g.ih + g.row_gap)) * s + 0.5)
    return Geom:new{ x = x, y = y, w = self.tw, h = self.th }
end

function Grid:pageItems()
    local per = self.grid.cols * self.grid.rows
    local first = (self.page - 1) * per + 1
    return first, math.min(#self.items, first + per - 1)
end

function Grid:free()
    for __, entry in pairs(self.cache) do
        if entry.bb then entry.bb:free() end
    end
    self.cache = {}
end

-- `size` is in device pixels; Font:getFace scales its size for the screen, so
-- the size passed is unscaled first, as the sheets do (Sheet:box).
function Grid:text(text, size, width, color, serif, bold, lines)
    local font_scale = Screen:scaleBySize(100) / 100
    local px = math.max(8, math.floor(size / font_scale + 0.5))
    local face = serif and Font:getFace(sheets() and sheets().serifFile and sheets().serifFile() or "cfont", px)
        or Font:getFace("cfont", px)
    return TextBoxWidget:new{ text = text, face = face, width = width, fgcolor = color, bold = bold,
        bgcolor = self.colors and self.colors.paper or nil,
        alignment = "center", height = lines and lines * math.floor(1.2 * size), height_adjust = lines ~= nil,
        height_overflow_show_ellipsis = lines ~= nil }
end

-- Tile text keeps the type floors: 22 px for a name, 20 px for the count.
-- A count that does not fit one line at 20 px is left out; the name stays.
local NAME_PX, DETAIL_PX = 22, 20

function Grid:fits(text, size, width)
    local font_scale = Screen:scaleBySize(100) / 100
    local probe = TextWidget:new{ text = text, padding = 0,
        face = Font:getFace("cfont", math.max(8, math.floor(size / font_scale + 0.5))) }
    local w = probe:getSize().w
    probe:free()
    return w <= width
end

function Grid:paintPlaceholder(bb, r, item, colors)
    local line = math.max(1, math.floor(self.unit + 0.5))
    fillRoundedRect(bb, r.x, r.y, r.w, r.h, colors.paper, self.radius)
    bb:paintBorder(r.x, r.y, r.w, r.h, line, colors.edge, self.radius)
    local pad = math.floor(r.w / 10)
    local s = sheets()
    local px = math.floor(r.w / 3)
    local glyph = s and s.rowGlyph and s.rowGlyph("folder", px)
    if glyph then
        glyph:paintTo(bb, r.x + math.floor((r.w - px) / 2), r.y + math.floor(r.h / 2) - px)
        glyph:free()
    end
    local name = self:text(item.text, math.max(NAME_PX, r.w / 10), r.w - 2 * pad, colors.ink, false, false, 2)
    name:paintTo(bb, r.x + pad, r.y + math.floor(r.h / 2) + math.floor(px / 4))
    name:free()
    local count_px = math.max(DETAIL_PX, r.w / 12)
    if item.count and self:fits(item.count, count_px, r.w - 2 * pad) then
        local count = self:text(item.count, count_px, r.w - 2 * pad, colors.muted, false, false, 1)
        local top = r.y + r.h - pad - count:getSize().h
        count:paintTo(bb, r.x + pad, top)
        count:free()
    end
end

function Grid:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    self.has_cover = false
    local colors = self.colors
    local first, last = self:pageItems()
    -- Keep generated covers of the last three pages. Extraction replaces any
    -- that gets a picture. The series grid still retries catalog covers.
    local recent = self.recent_pages
    if recent[1] ~= self.page then
        for index, page in ipairs(recent) do
            if page == self.page then table.remove(recent, index); break end
        end
        table.insert(recent, 1, self.page)
        local oldest = table.remove(recent, 4)
        for path, cached in pairs(self.cache) do
            if cached.none and (cached.page == oldest or self.cover_of) then
                cached.bb:free()
                self.cache[path] = nil
            end
        end
    end
    for index = first, last do
        local item = self.items[index]
        item._fern_ribbon_rise = nil
        local r = self:tileRect(index)
        r.x, r.y = r.x + x, r.y + y
        local cached = self.cache[item.path]
        if cached == nil and item.is_file then
            local image, owned, info
            if self.cover_of then image, owned = self.cover_of(item) end
            if not image and (not item.storyteller_book or item.storyteller_local) then
                image, info = coverOf(item.path)
                owned = nil
            end
            local depth, rise = 0, 0
            if self.binding then depth, rise = self.binding.depth(r.w, r.h) end
            if image then
                local ok, scaled, dx, dy = pcall(scaledCover, image, r.w - depth, r.h - rise, self.grid.tolerance)
                if ok and scaled then
                    cached = { bb = scaled, dx = dx, dy = dy, depth = depth, rise = rise }
                end
                if owned and scaled ~= image then image:free() end
            end
            if not cached then
                Hills = package.loaded.fern_hills or Hills or dofile(patch_dir .. "FernHills.lua")
                cached = { none = true, dx = 0, dy = 0, depth = depth, rise = rise,
                    bb = Hills.grid(item, info, r.w - depth, r.h - rise) }
            end
            cached.page = self.page
            self.cache[item.path] = cached
        end
        if cached and cached.bb then
            local depth, rise = cached.depth, cached.rise
            local cw = math.min(r.w - depth, cached.bb:getWidth())
            local ch = math.min(r.h - rise, cached.bb:getHeight())
            -- Center the complete binding and keep its foot on the tile's bottom edge.
            local cx, cy = r.x + math.floor((r.w - cw - depth) / 2), r.y + r.h - ch
            local binding = depth > 0 and rise > 0 and self.binding
            if binding then item._fern_ribbon_rise = rise end
            if binding then binding.back(bb, cx, cy, cw, ch, depth, rise) end
            bb:blitFrom(cached.bb, cx, cy, cached.dx, cached.dy, cw, ch)
            -- Night mode inverts the whole screen: inverted once more, a cover keeps its
            -- colors, as on Home (KOReader's image widget does the same).
            if (self.night_covers or cached.none) and Screen.night_mode then bb:invertRect(cx, cy, cw, ch) end
            if binding then binding.front(bb, cx, cy, cw, ch, depth, rise) end
            item._fern_bounds = Geom:new{ x = cx, y = cy, w = cw, h = ch }
            self.has_cover = true
        else
            self:paintPlaceholder(bb, r, item, colors)
            item._fern_bounds = r
        end
        if self.badges and item.storyteller_book and self.tile_painter and self.tile_painter.paintBadge then
            self.tile_painter.paintBadge({ entry = item, _storyteller_frame = { dimen = item._fern_bounds },
                _fern_ribbon_rise = item._fern_ribbon_rise }, self.badges, bb)
        end
        if item.is_file and self.manager.selected_files and self.manager.selected_files[item.path] then
            local tile = self.tile_painter
            if tile and tile.paintSelection then
                tile.paintSelection({ _underline_container = {}, dimen = item._fern_bounds }, bb)
            end
        end
    end
    if self.pages > 1 then self:paintPager(bb, x, y) end
end

-- The one list pager (KoboPopup.pagerMetrics): "← n / m →", the count in
-- the muted UI sans, the panel's back and skip arrows either side. A tap on
-- the pager's left half turns back, on its right half forward (onTap).
function Grid:paintPager(bb, x, y)
    local Popup = package.loaded.kobo_popup
    local m = Popup and Popup.pagerMetrics and Popup.pagerMetrics()
    local text = Popup and Popup.pagerText and Popup.pagerText(self.page, self.pages)
        or T("%1 / %2", self.page, self.pages)
    local font_scale = Screen:scaleBySize(100) / 100
    local px = m and math.max(8, math.floor(m.size / font_scale + 0.5)) or 17
    local label = TextWidget:new{ text = text, face = Font:getFace("cfont", px),
        fgcolor = m and m.color or self.colors.ink, padding = 0 }
    local size = label:getSize()
    local parts, total = { label }, size.w
    if m then
        local ok, IconWidget = pcall(require, "ui/widget/iconwidget")
        if ok and IconWidget then
            local prev = IconWidget:new{ icon = m.prev, width = m.glyph, height = m.glyph, alpha = true }
            local next_ = IconWidget:new{ icon = m.next, width = m.glyph, height = m.glyph, alpha = true }
            parts = { prev, m.gap, label, m.gap, next_ }
            total = 2 * m.glyph + 2 * m.gap + size.w
        end
    end
    local band_y = y + self.height - self.pager_h
    local cx = x + math.floor((self.width - total) / 2)
    for __, part in ipairs(parts) do
        if type(part) == "number" then
            cx = cx + part
        else
            local h = part == label and size.h or m.glyph
            part:paintTo(bb, cx, band_y + math.floor((self.pager_h - h) / 2))
            cx = cx + (part == label and size.w or m.glyph)
            if part ~= label and part.free then part:free() end
        end
    end
    label:free()
end

function Grid:itemAt(pos)
    local first, last = self:pageItems()
    for index = first, last do
        local r = self:tileRect(index)
        r.x, r.y = r.x + self.dimen.x, r.y + self.dimen.y
        if r:contains(pos) then return self.items[index] end
    end
end

-- The screen rect of the whole grid (every row and column of a page), and
-- of one tile, as last painted.
function Grid:gridRect()
    local g = self.grid
    local first = self:tileRect(1)
    local last = self:tileRect(g.cols * g.rows)
    return Geom:new{ x = self.dimen.x + first.x, y = self.dimen.y + first.y,
        w = last.x + last.w - first.x, h = last.y + last.h - first.y }
end

function Grid:screenTile(index)
    local r = self:tileRect(index)
    r.x, r.y = r.x + self.dimen.x, r.y + self.dimen.y
    return r
end

function Grid:onTap(_, ges)
    local pos = ges and ges.pos
    if pos and self.pages > 1 and self.dimen.x and pos.y >= self.dimen.y + self.height - self.pager_h then
        return self.panel:turn(pos.x < self.dimen.x + math.floor(self.width / 2) and -1 or 1)
    end
    local item = pos and self:itemAt(pos)
    if item then self.panel:select(item) end
    return true
end

function Grid:onHold(_, ges)
    local item = ges and self:itemAt(ges.pos)
    if item then self.panel:hold(item) end
    return true
end

function Grid:onSwipe(_, ges)
    local dir = ges and ges.direction
    if dir == "west" or dir == "north" then return self.panel:turn(1) end
    if dir == "east" or dir == "south" then return self.panel:turn(-1) end
    return true
end

-- ── The floating panel ─────────────────────────────────────────────────
-- Names and counts as the file browser shows them (2-fern-library-browser.lua):
-- "Vol.2.epub" → "Vol.2", "2 folders · 3 books", "Empty".
local function browserText()
    local browser = package.loaded.fern_library_browser
    if browser then return browser end
    return {
        displayName = function(name, is_file)
            name = (name or ""):gsub("/$", "")
            local ext = is_file and name:match("%.([%w]+)$")
            if ext and ext:find("%a") and #name > #ext + 1 then name = name:sub(1, -(#ext + 2)) end
            return name
        end,
        folderDetail = function(chooser, path)
            local found, dirs, files = pcall(chooser.getList, chooser, path)
            if not found then return end
            local n, d = #(files or {}), #(dirs or {})
            if n == 0 and d == 0 then return _("Empty") end
            local parts = {}
            if d > 0 then parts[#parts + 1] = T(N_("1 folder", "%1 folders", d), d) end
            if n > 0 then parts[#parts + 1] = T(N_("1 book", "%1 books", n), n) end
            return table.concat(parts, " · ")
        end,
    }
end

local function listFolder(chooser, path)
    local ok, items = pcall(chooser.genItemTableFromPath, chooser, path)
    local list = {}
    if not ok or type(items) ~= "table" then return list end
    local text = browserText()
    for __, item in ipairs(items) do
        if not item.is_go_up and item.path and item.path:sub(-2) ~= "/." then
            local copy = {}
            for k, v in pairs(item) do copy[k] = v end
            -- The chooser's own row name may already be shortened; start from the file name.
            local base = copy.path:gsub("/+$", ""):match("([^/]+)$") or copy.text
            copy.text = text.displayName(base, copy.is_file)
            if not copy.is_file then copy.count = text.folderDetail(chooser, copy.path) end
            list[#list + 1] = copy
        end
    end
    return list
end

-- A book whose extraction is still to come or still running: the worker writes an
-- unfinished row first (in_progress > 0), and the whole row when it is done.
local function unfinished(info)
    return info == nil or (tonumber(info.in_progress) or 0) > 0
end

-- Books the cover cache does not have yet: extract them in the background, as
-- Home's grid does for its own page, at Home's tile size so Home reuses them.
-- Returns the extraction list and the manager (nil without the Cover Browser).
local function missingCovers(items, grid)
    local ok, manager = pcall(require, "bookinfomanager")
    if not ok or not manager or not manager.extractInBackground then return end
    local DocumentRegistry = require("document/documentregistry")
    local missing = {}
    for __, item in ipairs(items) do
        if item.is_file and DocumentRegistry:hasProvider(item.path) then
            local found, info = pcall(manager.getBookInfo, manager, item.path, false)
            if found and unfinished(info) then
                missing[#missing + 1] = { filepath = item.path,
                    cover_specs = { max_cover_w = grid.iw, max_cover_h = grid.ih } }
            end
        end
    end
    return missing, manager
end

-- Watch Ignore cover and Ignore metadata at their source in Cover browser so
-- the open folder follows the change. One wrapper, installed once.
local open_folder -- forget(path) of the folder on screen, nil when none is open
local function watchCoverSettings()
    local ok, bim = pcall(require, "bookinfomanager")
    if not ok or type(bim) ~= "table" or rawget(bim, "_fern_folder_covers")
            or type(bim.setBookInfoProperties) ~= "function" then
        return
    end
    bim._fern_folder_covers = true
    local set = bim.setBookInfoProperties
    bim.setBookInfoProperties = function(self, path, props, ...)
        local result = set(self, path, props, ...)
        if open_folder and type(props) == "table" and (props.ignore_cover ~= nil or props.ignore_meta ~= nil) then
            open_folder(path, props.ignore_cover == nil)
        end
        return result
    end
end

-- Runs a list refresh of `window` and holds back the screen refreshes it asks
-- for on that window. Returns the function that asks for them after all.
local function holdRefreshes(window, fn, ...)
    local held, setDirty, active = {}, UIManager.setDirty, true
    local function hold(um, widget, ...)
        if not (active and widget == window) then return setDirty(um, widget, ...) end
        held[#held + 1] = { ... }
    end
    UIManager.setDirty = hold
    local ok, result = pcall(fn, ...)
    -- Another wrapper put on setDirty meanwhile stays; ours only passes through.
    active = false
    if UIManager.setDirty == hold then UIManager.setDirty = setDirty end
    local function release()
        for __, call in ipairs(held) do UIManager:setDirty(window, unpack(call, 1, 3)) end
    end
    if not ok then
        release()
        error(result, 0)
    end
    return release, result
end

local function signature(items)
    local names = {}
    for i, item in ipairs(items) do names[i] = item.path end
    return table.concat(names, "\n")
end

-- Adds Home's grid, scaled down to fit, to the page a sheet is building. The
-- Home folder view and a book sheet's More in this series page share it.
-- spec: title, items, page, manager and grid (M.homeGrid), and optionally back
-- (the header has Back in place of a glyph), cover_of(item) → image, owned (a
-- cover that is not in the cover cache; owned: free it after use) and badges
-- (the controller paintBadge asks, for books that are not on the Kobo) and
-- night_covers (covers keep their colors in Night mode).
local function addGrid(p, spec)
    local grid, items = spec.grid, spec.items
    local tile_loader = loadfile(patch_dir .. "storyteller-home/StorytellerHomeTile.lua")
    local tile_ok, tile_painter = pcall(function() return tile_loader and tile_loader() end)
    -- The header as the sheet draws it: one or two title lines.
    local border = math.max(1, p:u(1.5))
    local width = math.min(math.floor(p.dimen.w * 0.85 + 0.5), p:u(425), p.dimen.w - 2 * p:u(8)) - 2 * border
    local lead = spec.back and p:u(2) + p:u(48) or p:u(14) + p:u(31)
    local title_width = width - lead - p:u(46) - math.floor((p:u(47) - p:u(40)) / 2)
    local probe = p:box(spec.title, 21, title_width, true, nil, 2, nil, true)
    local header_h = math.max(p:u(52), probe:getSize().h + p:u(20))
    probe:free()
    local per = grid.cols * grid.rows
    local pages = math.max(1, math.ceil(#items / per))
    -- The pager row is a 9 mm target (a tap on either half turns the page).
    local pager_h = pages > 1 and p:u(42) or 0
    local room = p.band.h - p:u(8) - header_h - p:hairline() - 2 * border - pager_h - 2
    local scale = math.min(p.body_width / grid.w, room / grid.h)
    local gw, gh = math.floor(grid.w * scale), math.floor(grid.h * scale)
    local view = Grid:new{
        width = p.body_width, height = gh + pager_h, pager_h = pager_h,
        grid = grid, s = scale, ox = math.floor((p.body_width - gw) / 2), oy = 0,
        tw = math.max(1, math.floor(grid.iw * scale)), th = math.max(1, math.floor(grid.ih * scale)),
        radius = math.floor(Screen:scaleBySize(4) * scale + 0.5), unit = p:u(1),
        -- `p`, not the caller's panel: a sheet builds its first page inside new.
        items = items, page = math.min(spec.page or 1, pages), pages = pages, panel = p, manager = spec.manager,
        colors = p.colors, tile_painter = tile_ok and tile_painter or nil,
        cover_of = spec.cover_of, badges = spec.badges, night_covers = spec.night_covers,
    }
    p:add(view, nil, 0)
    return view
end
M.addGrid = addGrid

-- A screen update has one waveform and dither flag for the whole rectangle.
-- Keep the covers' waveform and update the adjoining pager in the same call.
-- grid_only: a page turn, the grid and the pager. `old`: the sheet's bounds
-- before a rebuild, refreshed with the new ones.
local function refreshGrid(panel, view, grid_only, old)
    UIManager:setDirty(panel, function()
        local bounds = panel:bounds()
        if grid_only and view and view.dimen and view.dimen.x then
            local top = math.max(bounds.y, view:gridRect().y)
            bounds = Geom:new{ x = bounds.x, y = top, w = bounds.w, h = bounds.y + bounds.h - top }
        end
        if old then bounds = bounds:combine(old) end
        if view and view.has_cover then return "full", bounds, true end
        return "ui", bounds
    end)
end
M.refreshGrid = refreshGrid

function M.open(chooser, entry)
    local s = sheets()
    if not (s and s.Sheet) or not entry or not entry.path then return false end
    local path = entry.path:gsub("/+$", "")
    if lfs.attributes(path, "mode") ~= "directory" then return false end
    local manager = chooser.ui
    local items = listFolder(chooser, path)
    local grid = M.homeGrid(chooser)
    local name = path:match("([^/]+)$") or path
    local panel
    local window = chooser.show_parent or manager -- Home's, under the panel
    local state = { page = 1 }
    panel = s.Sheet:new{
        title = name,
        header_icon = "folder",
        fern_folder = true,
        -- Not modal: windows its sheets open (Book information, Rename) show above it.
        modal = false,
        context = { ui = manager },
        build = function(p)
            if state.view then state.view:free() end
            state.view = addGrid(p, { title = name, items = items, page = state.page, manager = manager, grid = grid,
                night_covers = true })
            state.page = state.view.page
        end,
        closed = function()
            if open_folder == state.forget then open_folder = nil end
            if state.view then state.view:free() end
            if state.extracting then UIManager:unschedule(state.extracting); state.extracting = nil end
            if manager._fern_folder == panel then manager._fern_folder = nil end
            state.releaseHome()
            -- Take back the refresh hook if nothing wrapped it since.
            if rawget(chooser, "refreshPath") == state.refresh_hook then chooser.refreshPath = state.own_refresh end
        end,
    }
    local function refreshPanel(grid_only, old) refreshGrid(panel, state.view, grid_only, old) end
    function panel:onShow()
        self.visible = true
        refreshPanel(false)
        return true
    end
    -- A page turn changes the grid and the pager only.
    function panel:repaintGrid()
        if not self.visible then return end
        refreshPanel(true)
    end
    function panel:turn(delta)
        local view = state.view
        if not view then return true end
        local page = view.page + delta
        if page < 1 then page = view.pages elseif page > view.pages then page = 1 end
        if page == view.page then return true end
        view.page, state.page = page, page
        self:repaintGrid()
        return true
    end
    function panel:select(item)
        if not item.is_file then
            -- A subfolder is the next level of the file browser; panels never stack.
            self:close()
            chooser:changeToPath(item.path)
            return
        end
        if manager.selected_files then
            local selected = manager.selected_files
            selected[item.path] = (not selected[item.path]) and true or nil
            -- The footer's "N selected" follows; only the footer strip repaints.
            if chooser.updatePageInfo then chooser:updatePageInfo() end
            local footer = chooser._kobo_bottom_panel
            if footer and footer.height and footer.width then
                UIManager:setDirty(manager, "ui", Geom:new{ x = 0, y = Screen:getHeight() - footer.height,
                    w = footer.width, h = footer.height })
            end
            local cached = state.view and state.view.cache[item.path]
            UIManager:setDirty(self, "ui", item._fern_bounds, cached and cached.bb and true or nil)
            return
        end
        self:close()
        require("apps/filemanager/filemanagerutil").openFile(manager, item.path)
    end
    function panel:hold(item)
        -- Home's own hold: the book sheet for a book, the folder sheet for a folder.
        chooser:onMenuHold(item)
    end
    -- The books in the folder, for a book sheet's More in this series.
    function panel:books() return items end
    function panel:selectAllFiles()
        local selected = manager.selected_files
        for _, item in ipairs(items) do
            if item.is_file then selected[item.path] = true end
        end
        if chooser.updatePageInfo then chooser:updatePageInfo() end
        self:repaintGrid()
    end
    -- A book sheet that changed the folder (rename, delete, move) leaves fresh
    -- tiles. Returns whether it did.
    --
    -- One update, the panel's own. UIManager merges every refresh of a frame that
    -- touches another one into one rectangle with the strongest waveform:
    -- - Home's list refresh asks for "full" on the whole screen (the cover grid)
    --   and "ui" on the list (Cover Browser). Either would stretch the panel's
    --   "full" over the screen, so the hook below leaves both out. Home is only
    --   painted, under the panel; the cover grid refreshes it when the panel closes.
    -- - The dialog, keyboard and sheet that led here close in the same frame.
    --   Their areas join the panel's update, so nothing here may drain the queue
    --   early (forceRePaint): the panel would refresh over them a second time.
    -- - A smaller panel uncovers strips of Home that touch it. They would merge
    --   with it as well, so its update covers the old bounds from the start.
    function panel:reload()
        local fresh = listFolder(chooser, path)
        if signature(fresh) == signature(items) then return false end
        items = fresh
        -- A rebuild queues a refresh of its own only while the panel is visible.
        local old = self:bounds()
        self.visible = false
        self:rebuild()
        self.visible = true
        UIManager:setDirty(window)
        refreshPanel(false, old)
        -- On the next tick, after the extraction Home's list refresh may start then.
        state.queueCovers(true)
        return true
    end
    -- Page buttons turn the folder's pages; Back still closes.
    if Device:hasKeys() then
        panel.key_events.FolderNext = { { Device.input.group.PgFwd } }
        panel.key_events.FolderPrev = { { Device.input.group.PgBack } }
    end
    function panel:onFolderNext() return self:turn(1) end
    function panel:onFolderPrev() return self:turn(-1) end
    -- What changes the folder (delete, rename, move, a status) refreshes the
    -- file manager's list; the folder re-lists then, and only then.
    state.own_refresh = rawget(chooser, "refreshPath")
    state.refresh_hook = function(c, ...)
        local fn = state.own_refresh or FileChooser.refreshPath
        if manager._fern_folder ~= panel or not panel.visible then return fn(c, ...) end
        local release, result = holdRefreshes(window, fn, c, ...)
        -- The folder did not change: Home takes the refreshes it asked for.
        if not (manager._fern_folder == panel and panel.visible and panel:reload()) then release() end
        return result
    end
    chooser.refreshPath = state.refresh_hook
    -- Covers Home has not extracted yet: each tile repaints alone, with "ui"
    -- (dithered, as Home's late covers), when its cover is in. A cover for
    -- another page shows when that page is turned to.
    -- One extraction at a time, since starting another stops the one that runs:
    -- the folder waits for a running one, and Home's request waits as well.
    -- Runs when the folder opens and again after a reload: covers are known by
    -- path, so a renamed book needs its cover extracted again.
    function state.queueCovers(next_tick)
        if state.extracting then UIManager:unschedule(state.extracting); state.extracting = nil end
        local missing, bim = missingCovers(items, grid)
        if not missing then return end
        local waiting = {}
        for __, entry in ipairs(missing) do waiting[entry.filepath] = true end
        -- Repaints the tiles whose covers are in.
        -- Save battery while the worker runs. An unseen tile reads its
        -- cover on first paint. A cached placeholder needs invalidating
        -- even off the page. Check everything before either job starts.
        local function settle(all)
            local view, visible = state.view, {}
            if view then
                local first, last = view:pageItems()
                for index = first, last do visible[view.items[index].path] = index end
            end
            for file in pairs(waiting) do
                local index = visible[file]
                if not all and not index and not (view and view.cache[file]) then goto continue end
                local found, info = pcall(bim.getBookInfo, bim, file, false)
                if found and not unfinished(info) then
                    waiting[file] = nil
                    -- A page turn may already have painted the finished cover.
                    local cached = view and view.cache[file]
                    if cached and cached.none and ((info.has_cover and not info.ignore_cover)
                            or (not info.ignore_meta and (info.title or info.authors))) then
                        cached.bb:free()
                        view.cache[file] = nil
                        if index and panel.visible then
                            UIManager:setDirty(panel, function()
                                return "ui", view:screenTile(index), true
                            end)
                        end
                    end
                end
                ::continue::
            end
        end
        local asked
        local function step(opening)
            state.extracting = nil
            if manager._fern_folder ~= panel then return end
            local running = bim:isExtractingInBackground()
            -- The synchronous opening scan just found every missing cover.
            if not opening or running then settle(not running) end
            if not running then
                if asked or not next(waiting) then return state.askForHome() end
                asked = true
                local list = {}
                for __, entry in ipairs(missing) do
                    if waiting[entry.filepath] then list[#list + 1] = entry end
                end
                local ok_launch, launched = pcall(bim.extractInBackground, bim, list)
                if not ok_launch or launched == false then return state.askForHome() end
            elseif not next(waiting) and not state.home_files then
                return
            end
            state.extracting = step
            UIManager:scheduleIn(1, step)
        end
        state.step = step
        if next_tick then
            state.extracting = step
            UIManager:nextTick(step)
        else
            step(true)
        end
    end
    -- Home asks on the tick after its list refresh. While an extraction runs, keep
    -- its request for later; `askForHome` sends it and has Home look for the covers.
    local bim_ok, bim = pcall(require, "bookinfomanager")
    local extract = bim_ok and type(bim) == "table" and bim.extractInBackground
    -- Any other list's request (an image picker's) goes straight through.
    local function hold(self, files)
        local first, own = files[1], chooser.items_to_update and chooser.items_to_update[1]
        -- Home's request carries the cover_specs tables of its own waiting tiles.
        if not (first and own and first.filepath == own.filepath and first.cover_specs == own.cover_specs)
                or not self:isExtractingInBackground() then
            return extract(self, files)
        end
        state.home_files = files
        if state.step and not state.extracting then
            state.extracting = state.step
            UIManager:scheduleIn(1, state.step)
        end
        return true
    end
    if extract then bim.extractInBackground = hold end
    function state.askForHome()
        local files, poll = state.home_files, chooser.items_update_action
        state.home_files = nil
        -- Home drops `poll` when it needs nothing more or closes for a book.
        if not (files and poll) then return end
        extract(bim, files)
        UIManager:unschedule(poll)
        UIManager:scheduleIn(1, poll)
    end
    function state.releaseHome()
        if extract and bim.extractInBackground == hold then bim.extractInBackground = extract end
        if state.home_files then UIManager:nextTick(state.askForHome) end
    end
    -- Invalidate kept covers on any page. Only a tile on the current page needs a refresh.
    state.forget = function(file, metadata_only)
        local view = state.view
        if manager._fern_folder ~= panel or not view then return end
        local cached = view.cache[file]
        if metadata_only and not (cached and cached.none) then return end
        if cached and cached.bb then cached.bb:free() end
        view.cache[file] = nil
        if not panel.visible then return end
        local first, last = view:pageItems()
        for index = first, last do
            if view.items[index] and view.items[index].path == file then
                UIManager:setDirty(panel, function()
                    local now = view.cache[file]
                    return "ui", view:screenTile(index), now and now.bb and true or nil
                end)
            end
        end
    end
    watchCoverSettings()
    open_folder = state.forget
    manager._fern_folder = panel
    state.queueCovers()
    UIManager:show(panel)
    return true
end

-- A Home folder tile opens the floating folder; everything else is unchanged.
local select = FileChooser.onMenuSelect
function FileChooser:onMenuSelect(item, ...)
    if item and not item.is_file and not item.is_go_up and item.path and isHomeGrid(self)
            and item.path:sub(-2) ~= "/." and M.open(self, item) then
        return true
    end
    return select(self, item, ...)
end

local select_all = FileChooser.selectAllFilesInFolder
if select_all then
    function FileChooser:selectAllFilesInFolder(do_select, ...)
        local manager = self.ui
        local folder = manager and manager._fern_folder
        if do_select and folder and folder.visible and manager.selected_files then
            return folder:selectAllFiles()
        end
        return select_all(self, do_select, ...)
    end
end

package.loaded.fern_library_folder = M
return M
