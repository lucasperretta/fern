--[[
Fern's file windows, file lists and arrangement lists.

Stock keeps doing the work: every window here takes the callbacks of the
stock dialog it stands for, and every list drives the stock Menu, PathChooser
or SortWidget that opened it. Only what is drawn is Fern's, with the shared
window parts (FernWindow.lua).

Loading this file changes nothing. 2-fern-library-browser.lua installs the
file windows and 2-fern-export-forms.lua those of Export highlights. A stock
dialog is recognized by its own text (a gettext id) or by the method that
opens it. When neither fits, for example after an upstream change, the stock
dialog opens.

For other patches (package.loaded.fern_file_actions):
    F.choose{ select_file =, select_directory =, onConfirm = , … }
        the folder or file list; takes PathChooser's fields, and
        fern_kind = "audio" or "image" for a list of audio files or covers
    F.chooseBook{ title =, subtitle =, files =, onChoose = function(file) }
        the book list, Recently opened when `files` is left out
    F.arrange{ title =, item_table =, callback = , … }
        the arrangement list; takes SortWidget's fields
    F.window{ title =, icon =, blocks = function(win) return {…} end, actions = }
        a window of rows, checks, text and book cards, not shown yet
    F.buttons(spec, options)
        the same window from a stock ButtonDialog's fields
    F.rule(kind, id, build)
        kind is "confirm", "info", "choice" or "input"; build(spec, …) gets
        the stock fields and the texts that stand for %1, %2 …
    F.opening(owner, method, build, class)
        the ButtonDialog (or `class`) that `method` opens
]]
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local BlockBox = require("ui/widget/textboxwidget")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local ffiUtil = require("ffi/util")
local time = require("ui/time")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local _ = require("gettext")
local N_ = type(_) == "table" and _.ngettext or function(one, many, n) return n == 1 and one or many end
local T = ffiUtil.template
local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil

local F = { ctx = {} }

local function ink(name) return dir .. "kobo-menu-icons/ink/" .. name .. ".svg" end

-- ── Names ───────────────────────────────────────────────────────────────
local function base(path) return (path or ""):gsub("/+$", ""):match("([^/]+)$") or "/" end
F.base = base

local function homeFolder()
    local home = require("apps/filemanager/filemanagerutil").getHomeFolder()
    return home and (home:gsub("/+$", "")) or nil
end

local function trim(path) return path == "/" and path or (path:gsub("/+$", "")) end

-- "books › Field Notes": the folder, from the Home folder's own name on.
function F.place(path)
    path = trim(path or "/")
    local home = homeFolder()
    if home and home ~= "" and (path == home or path:sub(1, #home + 1) == home .. "/") then
        path = base(home) .. path:sub(#home + 1)
    else
        path = path:gsub("^/mnt/onboard/", "")
    end
    local parts = {}
    for part in path:gmatch("[^/]+") do parts[#parts + 1] = part end
    return #parts > 0 and table.concat(parts, " › ") or "/"
end

local function folderOf(path) return path:match("^(.*)/[^/]*$") or "/" end

local function isFolder(path) return lfs.attributes(path, "mode") == "directory" end

-- The folder itself, or the closest one above it that is still there.
local function nearest(path)
    path = trim(path)
    while path ~= "" and path ~= "/" and not isFolder(path) do path = folderOf(path) end
    return path ~= "" and path or "/"
end

-- The folders from Home (or from the root, outside it) down to `path`.
local function ancestors(path)
    path = trim(path or "/")
    local home, list = homeFolder(), {}
    local at, rest
    if home and (path == home or path:sub(1, #home + 1) == home .. "/") then
        list[1], at, rest = { label = _("Home"), path = home }, home, path:sub(#home + 1)
    else
        list[1], at, rest = { label = "/", path = "/" }, "", path
    end
    for part in rest:gmatch("[^/]+") do
        at = at .. "/" .. part
        list[#list + 1] = { label = part, path = at }
    end
    return list
end

local function count(files)
    local n = util.tableSize(files or {})
    return T(N_("1 file", "%1 files", n), n)
end
local function bookCount(files)
    local n = util.tableSize(files or {})
    return T(N_("1 book", "%1 books", n), n)
end

-- Title, author and, when it is kept already, the cover of a book.
local function bookInfo(file, with_cover)
    local ok, manager = pcall(require, "bookinfomanager")
    local info
    if ok and type(manager) == "table" and manager.getBookInfo then
        local found, result = pcall(manager.getBookInfo, manager, file, with_cover)
        info = found and result or nil
    end
    local title = info and not info.ignore_meta and info.title
    local authors = info and not info.ignore_meta and info.authors
    local browser = package.loaded.fern_library_browser
    if not title or title == "" then
        title = browser and browser.displayName(base(file), true) or base(file)
    end
    return title, authors and authors:gsub("\n", ", ") or nil,
        info and not info.ignore_cover and info.cover_bb or nil
end
F.bookInfo = bookInfo

-- ── Drawing parts ───────────────────────────────────────────────────────
local function face(size, bold)
    return Font:getFace(bold and "tfont" or "cfont", max(8, floor(size * 100 / Screen:scaleBySize(100) + 0.5)))
end

-- At most `lines` lines; what does not fit ends in "…".
local function label(win, text, size, width, options)
    options = options or {}
    local lines = options.lines or 1
    local color, paper = win:color(options.fg or "ink"), win:color(options.bg or "paper")
    local f = face(size, options.bold)
    if lines == 1 then
        -- A TextWidget cuts a long text, but draws it gray: what fits is a box, in its color.
        local line = TextWidget:new{ text = text, face = f, max_width = width, fgcolor = color,
            truncate_left = options.left }
        local w = line:getSize().w
        if line:isTruncated() then return line end
        line:free()
        -- Some room over: a box may break a line a few pixels sooner.
        return BlockBox:new{ text = text, face = f, width = min(width, w + 16), line_height = 0.2, alignment = options.align or "left",
            fgcolor = color, bgcolor = paper }
    end
    local probe = BlockBox:new{ text = "A", face = f, width = width, line_height = 0.2 }
    local line = probe:getLineHeight()
    probe:free()
    return BlockBox:new{ text = text, face = f, width = width, line_height = 0.2, height = lines * line,
        height_adjust = true, height_overflow_show_ellipsis = true, fgcolor = color, bgcolor = paper }
end

local function put(win, widget, x, y, h)
    win:place(widget, x, y + floor((h - widget:getSize().h) / 2))
    return widget:getSize().w
end

local function cover(win, file, bb, x, y, w, h, title, author)
    if bb then
        local ok, image = pcall(function()
            local RenderImage = require("ui/renderimage")
            local scale = min(w / bb:getWidth(), h / bb:getHeight())
            local scaled = RenderImage:scaleBlitBuffer(bb, max(1, floor(bb:getWidth() * scale)),
                max(1, floor(bb:getHeight() * scale)), true)
            return require("ui/widget/imagewidget"):new{ image = scaled, image_disposable = true, alpha = false }
        end)
        if ok then
            local size = image:getSize()
            win:place(image, x + (w - size.w) / 2, y + (h - size.h) / 2)
            return
        end
        logger.warn("Fern files: no cover for", file, image)
    end
    local face = dofile(dir .. "FernHills.lua").face(title, author, w, h, nil, file)
    win:place(require("ui/widget/imagewidget"):new{ image = face, image_disposable = true }, x, y)
end

local CHECK_ROW, ROW = 88, 109

-- One row: { icon, cover, label, sub, value, chevron, selected, indent,
-- enabled, run, hold, arrows = { up, down }, check = { on, enabled, run } }.
local function rowHeight(row)
    if row.height then return row.height end
    if row.cover then return 179 end
    if row.arrows then return 127 end
    return row.sub and 137 or ROW
end

-- `id` ends in the row's number, which its arrows take too: "up3", "down3".
local function drawRow(win, id, row, x, y, width, options)
    options = options or {}
    local h = rowHeight(row)
    local active = row.enabled ~= false
    local fg = active and not row.dim and "ink" or "disabled"
    local bg = row.selected and "warning" or "paper" -- the lighter tint
    local bleed = options.bleed or 0
    if row.selected then win:rect(x - bleed, y, width + 2 * bleed, h, "warning") end
    local left, right = x + 8 + (row.indent or 0) * 46, x + width - 8
    if row.check then
        win:icon(ink(row.check.on and "boxcheck" or "box"), 50, left, y + (h - 50) / 2,
            row.check.enabled == false and "disabled" or "icon")
        left = left + 50 + 26
    end
    if row.cover then
        cover(win, row.cover, row.cover_bb, left, y + 13, 100, 150, row.label, row.sub)
        left = left + 126
    elseif row.icon then
        win:icon(row.icon, 46, left, y + (h - 46) / 2, active and "icon" or "disabled")
        left = left + 46 + 26
    end
    if row.arrows then
        for i, way in ipairs{ "down", "up" } do
            local run = row.arrows[way]
            local bx = right - i * 96 - (i - 1) * 14 + 8
            win:rect(bx, y + (h - 88) / 2, 96, 88, run and "edge" or "rule", 18, 3)
            win:icon("chevron-" .. way, 44, bx + 26, y + (h - 44) / 2, run and "ink" or "disabled")
            win:target(way .. id:match("%d+"), bx - 7, y, 110, h, run or function() end, run ~= nil)
        end
        right = right - 2 * 96 - 14
    end
    if row.selected then
        win:icon("book-action-check", 44, right - 44, y + (h - 44) / 2)
        right = right - 44 - 20
    elseif row.chevron then
        win:icon("chevron-right", 40, right - 40, y + (h - 40) / 2, "muted")
        right = right - 40 - 20
    end
    if row.value and row.value ~= "" then
        local value = label(win, row.value, 33, floor(width * 0.45), { fg = "muted", bg = bg, align = "right" })
        right = right - value:getSize().w
        put(win, value, right, y, h)
        right = right - 20
    end
    local room = max(60, right - left)
    local lines = win:textWidth(row.label, 38) > room and 2 or 1
    local name = label(win, row.label, lines == 2 and 32 or 38, room, { fg = fg, bg = bg, lines = lines })
    if row.sub then
        local sub = label(win, row.sub, 31, room, { fg = "muted", bg = bg, left = row.sub_left })
        local nh, sh = name:getSize().h, sub:getSize().h
        local top = y + floor((h - nh - sh - 2) / 2)
        win:place(name, left, top)
        win:place(sub, left, top + nh + 2)
    else
        put(win, name, left, y, h)
    end
    if not options.last then win:rect(x, y + h - 3, width, 3, "rule") end
    local run = row.run
    if run or row.hold then
        win:target(id, x - bleed, y, (row.arrows and right - x or width) + 2 * bleed, h, function()
            if run then run() end
        end, active, row.hold)
    end
    return h
end

-- ── Windows ─────────────────────────────────────────────────────────────
-- Stock starts these checks in lowercase.
local CHECKS = {
    [_("document settings, progress, bookmarks, highlights, notes")] = _("Settings, progress, bookmarks, highlights and notes"),
    [_("custom cover image")] = _("Custom cover image"), [_("custom book metadata")] = _("Custom metadata"),
    [_("save book metadata to archive")] = _("Save book metadata to archive"),
    [_("overwrite existing files")] = _("Overwrite existing files"),
}

-- A block: { text =, size =, fg =, bold = }, { row = }, { check = } (a stock
-- CheckButton), { book = file }, { picture = file }.
local function picture(win, file, width)
    local ok, image = pcall(function()
        local RenderImage = require("ui/renderimage")
        local bb = RenderImage:renderImageFile(file, false)
        if not bb then return end
        local scale = min((width - 40) / bb:getWidth(), 520 / bb:getHeight())
        return require("ui/widget/imagewidget"):new{ alpha = false, image_disposable = true,
            image = RenderImage:scaleBlitBuffer(bb, max(1, floor(bb:getWidth() * scale)), max(1, floor(bb:getHeight() * scale)), true) }
    end)
    if not (ok and image) then
        if not ok then logger.warn("Fern files: no picture of", file, image) end
        local box = win:box(_("This image cannot be shown."), 38, width - 16, { fg = "muted" })
        return box:getSize().h + 12, function(x, y) win:place(box, x + 8, y) end, box
    end
    local size = image:getSize()
    return size.h + 28, function(x, y)
        local left = x + floor((width - size.w) / 2)
        win:place(image, left, y + 6)
        win:rect(left - 3, y + 3, size.w + 6, size.h + 6, "edge", 0, 3)
    end, image
end

local function measure(win, spec, block, width)
    if block.text then
        local box = win:box(block.text, block.size or 38, width - 16, { fg = block.fg, bold = block.bold })
        return box:getSize().h + (block.gap or 12), function(x, y) win:place(box, x + 8, y) end, box
    elseif block.check then
        local widget, text = block.check, CHECKS[block.check.text] or block.check.text
        local active = widget.enabled ~= false
        local box = win:box(text, 38, width - 16 - 70, { fg = active and "ink" or "disabled" })
        local h = max(CHECK_ROW, box:getSize().h + 24)
        return h, function(x, y, id)
            win:icon(ink(widget.checked and "boxcheck" or "box"), 50, x + 8, y + (h - 50) / 2, active and "icon" or "disabled")
            put(win, box, x + 78, y, h)
            win:target(id, x, y, width, h, function()
                widget.checked = not widget.checked
                if widget.callback then widget.callback() end
                win:refresh()
            end, active)
        end, box
    elseif block.picture then
        return picture(win, block.picture, width)
    elseif block.book then
        local title, author, bb = bookInfo(block.book, true)
        return 176, function(x, y)
            cover(win, block.book, bb, x + 8, y + 10, 100, 150, title, author)
            local name = label(win, title, 38, width - 140, { lines = 2 })
            local by = author and label(win, author, 31, width - 140, { fg = "muted" })
            local nh, bh = name:getSize().h, by and by:getSize().h or 0
            local top = y + floor((170 - nh - bh) / 2)
            win:place(name, x + 132, top)
            if by then win:place(by, x + 132, top + nh) end
        end
    end
    local row = block.row
    return rowHeight(row), function(x, y, id, last)
        local own = row.run and { __index = row }
        local shown = own and setmetatable({ run = function()
            if row.keep then
                row.run()
                return win:refresh()
            end
            win:close("row")
            row.run()
        end }, own) or row
        drawRow(win, id, shown, x, y, width, { last = last, bleed = 20 })
    end
end

local function pager(win, x, y, width, page, pages, go, tap)
    local text = page .. " / " .. pages
    local w = max(120, win:textWidth(text, 33) + 20)
    local box = win:box(text, 33, w, { align = "center", fg = "muted" })
    local center = x + floor(width / 2)
    put(win, box, center - w / 2, y, 96)
    if tap then win:target("pages", center - w / 2, y, w, 96, tap) end
    for i, id in ipairs{ "prev", "next" } do
        local to = page + (i == 1 and -1 or 1)
        local on = to >= 1 and to <= pages
        local bx = i == 1 and center - w / 2 - 100 or center + w / 2 + 4
        win:icon(i == 1 and "book-action-back" or "arrow-right", 46, bx + 25, y + 25, on and "muted" or "disabled")
        win:target(id, bx, y, 96, 96, function() go(to) end, on)
    end
end

local function drawBlocks(win, spec, x, y, width, room)
    local parts, total = {}, 0
    for i, block in ipairs(spec.blocks(win)) do
        local h, draw, box = measure(win, spec, block, width)
        parts[i] = { h = h, draw = draw, box = box, text = not block.row, row = block.row }
        total = total + h
    end
    if #parts == 0 then return 0 end
    local head = parts[1].text and 28 or 0
    local foot = parts[#parts].text and (spec.actions and 4 or 24) or spec.actions and 0 or 14
    local first, last, used = 1, #parts, head + total + foot
    if used > room then
        -- What does not fit goes on the next page, never under the buttons.
        local pages, at = { {} }, 0
        for i, part in ipairs(parts) do
            if at > 0 and at + part.h > room - head - foot - 100 then pages[#pages + 1], at = {}, 0 end
            table.insert(pages[#pages], i)
            at = at + part.h
        end
        win.page = min(max(1, win.page or 1), #pages)
        local list = pages[win.page]
        first, last, used = list[1], list[#list], room
        for i, part in ipairs(parts) do
            if part.box and (i < first or i > last) then part.box:free() end
        end
        pager(win, x, y + room - 98, width, win.page, #pages, function(to)
            win.page = to
            win:refresh()
        end)
    end
    local at = y + head
    for i = first, last do
        local after = parts[i + 1]
        parts[i].draw(x, at, "row" .. i, i == last or (parts[i].row and after and after.text and false))
        at = at + parts[i].h
    end
    return used
end

-- The second tap of a fast double tap falls on the window its first tap opened,
-- before anyone could read it. It answers nothing.
local SETTLE = time.ms(400)
local function settle(win)
    local gesture, paint, shown = win.onGesture, win.paintTo, win.onShow
    local since, painted
    function win:onShow(...)
        since = since or time.now()
        return shown(self, ...)
    end
    function win:paintTo(...)
        paint(self, ...)
        if since and not painted then painted, since = true, time.now() end
    end
    function win:onGesture(ev)
        if since and time.now() - since < SETTLE then return true end
        return gesture(self, ev)
    end
end

function F.window(spec)
    local win
    win = W.frame{ title = spec.title, icon = spec.icon, actions = spec.actions, timeout = spec.timeout,
        parent = spec.parent, width = spec.width, onClose = function(reason)
            if spec.onClose then spec.onClose(reason) end
        end,
        buildBody = function(self, x, y, width, _m, room) return drawBlocks(self, spec, x, y, width, room) end }
    win._fern_files = spec
    settle(win)
    if spec.cancel and not win.cancel then win.cancel = spec.cancel end
    return win
end

local function show(win)
    UIManager:show(win)
    return win
end

local function cancelAction(run, text)
    return { label = text or _("Cancel"), run = run, cancel = true, id = "cancel" }
end
F.cancelAction = cancelAction

-- A stock ConfirmBox as a question. Its checks are added after it is made,
-- as in stock; `design` = { title =, blocks =, ok =, icon =, unchecked = true
-- when they start empty }.
function F.confirm(spec, design)
    local checks = {}
    local win = F.window{ title = design.title, icon = design.icon, onClose = design.onClose,
        blocks = function()
            local list = {}
            for _i, block in ipairs(design.blocks or {}) do list[#list + 1] = block end
            for _i, check in ipairs(checks) do
                list[#list + 1] = { check = check }
            end
            return list
        end,
        actions = { cancelAction(function() if spec.cancel_callback then spec.cancel_callback() end end,
                design.cancel or spec.cancel_text),
            W.primary(design.ok or spec.ok_text or _("OK"), function() if spec.ok_callback then spec.ok_callback() end end) } }
    function win:addWidget(widget)
        if design.unchecked then widget.checked = false end
        checks[#checks + 1] = widget
        self:layout()
    end
    function win.getAddedWidgetAvailableWidth() return 900 end
    if spec.flush_events_on_show then -- a tap made before it was shown answers nothing
        local shown = win.onShow
        function win:onShow(...)
            local result = shown(self, ...)
            require("device").input:inhibitInputUntil(true)
            return result
        end
    end
    -- Stock fields a caller may read.
    win.text, win.ok_text, win.ok_callback, win.cancel_callback = spec.text, spec.ok_text, spec.ok_callback, spec.cancel_callback
    return win
end

-- A stock InfoMessage as a notice; warnings carry the sign and Close.
function F.notice(spec, design)
    local win
    local function closed()
        local done = win and win.dismiss_callback or spec.dismiss_callback
        if done then done() end
    end
    if design.text then
        win = W.frame{ body = design.text, compact = true, icon = design.icon, timeout = design.timeout or spec.timeout,
            tap_close = true, onClose = closed }
    else
        win = F.window{ title = design.title, icon = design.warning and "book-action-warning" or design.icon,
            timeout = design.timeout or spec.timeout, onClose = closed,
            blocks = function() return design.blocks or {} end,
            actions = design.actions or design.warning and { cancelAction(nil, _("Close")) } or nil }
    end
    win.text = spec.text
    return win
end

local function named(name, sub)
    local blocks = {}
    if name and name ~= "" then blocks[1] = { text = name } end
    if sub and sub ~= "" then blocks[#blocks + 1] = { text = sub } end
    return blocks
end
F.named = named

-- A stock ButtonDialog as a list: one row for each button, in order.
-- options = { title =, sub =, map = { [stock label] = { label =, icon =,
-- chevron =, skip =, value = } }, order = true, actions = { [label] = "primary" } }
function F.buttons(spec, options)
    options = options or {}
    local map, rows, actions = options.map or {}, {}, {}
    for _r, line in ipairs(spec.buttons or {}) do
        for _b, button in ipairs(line) do
            local text = button.text_func and button.text_func() or button.text
            local place = map[text] or {}
            if text and not place.skip and text ~= _("Cancel") then
                local function run() if button.callback then return button.callback() end end
                if place.action then
                    actions[#actions + 1] = place.action == "primary" and W.primary(place.label or text, run)
                        or { label = place.label or text, run = run }
                elseif button.checked_func then
                    rows[#rows + 1] = { check = setmetatable({ text = place.label or text, callback = run },
                        { __index = function(_t, key) if key == "checked" then return button.checked_func() end end,
                          __newindex = function() end }), rank = place.rank or 50, index = #rows }
                else
                    local enabled = button.enabled
                    if button.enabled_func then enabled = button.enabled_func() end
                    rows[#rows + 1] = { row = { label = place.label or text, icon = place.icon, chevron = place.chevron,
                        value = place.value, enabled = enabled ~= false, keep = place.keep, run = run, selected = place.selected },
                        rank = place.rank or 50, index = #rows }
                end
            end
        end
    end
    table.sort(rows, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.index < b.index
    end)
    if #actions > 0 and options.cancel then table.insert(actions, 1, cancelAction()) end
    return F.window{ title = options.title or spec.title, icon = options.icon, onClose = options.onClose,
        actions = #actions > 0 and actions or nil,
        blocks = function()
            local list = {}
            for _i, block in ipairs(options.blocks or {}) do list[#list + 1] = block end
            if options.sub then list[#list + 1] = { text = options.sub, size = 34, fg = "muted" } end
            for _i, row in ipairs(rows) do list[#list + 1] = row end
            for _i, block in ipairs(options.after or {}) do list[#list + 1] = block end
            return list
        end }
end

-- ── Pages ───────────────────────────────────────────────────────────────
-- A full-screen list over the stock widget that opened it. `view` answers:
--   head(menu)  { title, sub, crumbs, left = { icon, run, hold }, right = {…} }
--   row(item, menu, index)  the row
--   foot(menu)  { hint, buttons = { { label, icon, primary, run } }, left }
--   empty(menu) { icon, title, text, rows = true when the rows stay }
local SIDE = 44

local function drawHead(win, head)
    local w = Screen:getWidth()
    local x, right = SIDE, w - 28
    local buttons = head.right or {}
    for i = #buttons, 1, -1 do
        local b = buttons[i]
        b.x = right - 88
        right = right - 92
    end
    if head.left then x = 136 end
    local title = label(win, head.title or "", 54, right - x, {})
    title:free()
    title = win:box(head.title or "", 54, right - x, { serif = true, bold = true, height = 78 })
    local h = title:getSize().h + 16 + 30
    local crumbs = head.crumbs
    if crumbs then
        win:place(title, x, 16)
        local top = 16 + title:getSize().h
        h = top + 100
        local parts, used = {}, 0
        for i = #crumbs, 1, -1 do
            local text = label(win, crumbs[i].label, 33, floor((right - x) / 2), { fg = "accent" })
            local tw = text:getSize().w + 48
            if used + tw > right - x - 60 and #parts > 0 then
                text:free()
                -- The first folder left out answers for all of them.
                table.insert(parts, 1, { box = label(win, "…", 33, 60, { fg = "accent" }), run = crumbs[i].run, w = 70 })
                break
            end
            table.insert(parts, 1, { box = text, run = crumbs[i].run, w = tw })
            used = used + tw
        end
        local at = x + 4
        for i, part in ipairs(parts) do
            put(win, part.box, at, top - 6, 86)
            win:target("crumb" .. i, at - 12, top - 6, part.w - 12, 100, part.run)
            if i < #parts then
                win:icon("chevron-right", 26, at + part.w - 40, top - 6 + 30, "muted")
            end
            at = at + part.w
        end
    elseif head.sub then
        local sub = label(win, head.sub, 31, right - x, { fg = "muted", left = true })
        h = max(140, 18 + title:getSize().h + sub:getSize().h + 20)
        local top = floor((h - title:getSize().h - sub:getSize().h) / 2)
        win:place(title, x, top)
        win:place(sub, x, top + title:getSize().h)
    else
        h = max(140, h)
        put(win, title, x, 0, h)
    end
    local function icon(id, b, bx)
        win:icon(b.icon, 50, bx + 19, (h - 50) / 2, "ink")
        win:target(id, bx, 0, 88, h, b.run, true, b.hold)
    end
    if head.left then icon("left", head.left, 24) end
    for i, b in ipairs(buttons) do icon(b.id or "right" .. i, b, b.x) end
    win:rect(0, h - 3, w, 3, "line")
    return h
end

local FOOT = 125
local function drawFoot(win, foot, state)
    local w, h = Screen:getWidth(), Screen:getHeight()
    local y = h - FOOT
    win:rect(0, y, w, 3, "line")
    local right, left = w - 29, 29
    for i = #(foot.buttons or {}), 1, -1 do
        local b = foot.buttons[i]
        local bw = min(floor(w * 0.6), win:textWidth(b.label, 35) + (b.icon and 128 or 76) + (b.primary and 24 or 0))
        local bx = foot.left and left or right - bw
        win:rect(bx, y + 17, bw, 92, b.primary and "fill" or "edge", 18, not b.primary and 3 or nil)
        local tx, tw = bx + 24, bw - 48
        if b.icon then
            win:icon(b.icon, 44, bx + 32, y + 41, b.primary and "paper" or "ink")
            tx, tw = bx + 84, bw - 108
        end
        local text = label(win, b.label, 35, tw, { bold = b.primary, bg = b.primary and "fill" or "paper",
            fg = b.primary and "white" or "ink", align = "center" })
        put(win, text, tx + max(0, floor((tw - text:getSize().w) / 2)), y + 17, 92)
        win:target(b.id or b.primary and "primary" or "foot" .. i, bx, y + 10, bw, 106, b.run)
        if foot.left then left = left + bw + 16 else right = right - bw - 16 end
    end
    if foot.hint then
        left = SIDE - 5 + 8
        local hint = label(win, foot.hint, 36, max(100, right - left), {})
        left = left + put(win, hint, left, y + 3, FOOT - 3) + 16
    end
    if state.pages > 1 then
        local need = 340
        local x, width = left, right - left
        if w / 2 - need / 2 >= left and w / 2 + need / 2 <= right then x, width = w / 2 - need / 2, need end
        pager(win, x, y + 15, width, state.page, state.pages, state.go, state.ask)
    end
end

local function drawEmpty(win, empty, y, h)
    local w = Screen:getWidth()
    local title = win:box(empty.title, 48, w - 160, { serif = true, bold = true, align = "center" })
    local text = empty.text and win:box(empty.text, 38, w - 200, { align = "center", fg = "muted" })
    local th = title:getSize().h
    local all = 96 + 26 + th + (text and 14 + text:getSize().h or 0)
    local top = y + max(0, floor((h - all) / 2))
    win:icon(empty.icon, 96, (w - 96) / 2, top)
    win:place(title, 80, top + 122)
    if text then win:place(text, 100, top + 122 + th + 14) end
end

-- The rows a page holds, so that the last one is never cut.
local function capacity(menu, view, n)
    local head = view.head(menu)
    local probe = W._row(function(win) return Screen:getWidth(), drawHead(win, head) end, menu)
    local top = probe.dimen.h
    probe:free()
    local foot = view.foot and view.foot(menu)
    local room = Screen:getHeight() - top - 10
    local fits = max(1, floor((room - (foot and FOOT or 0)) / view.height))
    if not foot and n > fits then fits = max(1, floor((room - FOOT) / view.height)) end
    return fits
end

local function drawPage(win, menu, view, state)
    local w, h = Screen:getWidth(), Screen:getHeight()
    win:rect(0, 0, w, h, "paper")
    local y = drawHead(win, view.head(menu))
    local foot = view.foot and view.foot(menu)
    if not foot and state.pages > 1 then foot = {} end
    local bottom = foot and h - FOOT or h
    local first = (state.page - 1) * state.per + 1
    for i = first, min(#state.items, first + state.per - 1) do
        local row = view.row(state.items[i], menu, i)
        row.height = view.height
        drawRow(win, "item" .. i, row, SIDE, y, w - 2 * SIDE, { last = i == min(#state.items, first + state.per - 1) })
        y = y + view.height
    end
    local empty = view.empty and view.empty(menu)
    if empty then drawEmpty(win, empty, y, bottom - y) end
    if foot then drawFoot(win, foot, state) end
    return w, h
end

-- Draws a stock Menu (before or after its init) as a page. Its items, taps,
-- holds, page buttons, swipes and closing stay the stock widget's.
function F.page(menu, view)
    menu._fern_view = view
    menu._coverbrowser_overridden = true -- the Cover browser leaves this list alone
    menu.covers_fullscreen, menu.is_borderless, menu.is_popout = true, true, false
    local canvas
    function menu:_recalculateDimen()
        self.perpage = capacity(self, view, #self.item_table)
        self.page_num = max(1, ceil(#self.item_table / self.perpage))
        self.page = min(max(1, self.page or 1), self.page_num)
    end
    function menu:updateItems()
        self:_recalculateDimen()
        self.layout = nil
        for i, item in ipairs(self.item_table) do item.idx = i end
        self.itemnumber = nil
        if canvas then canvas:layout() else
            canvas = W._row(function(win)
                -- After a rotation the page is measured again.
                self:_recalculateDimen()
                return drawPage(win, self, view, { items = self.item_table, page = self.page, pages = self.page_num,
                    per = self.perpage, go = view.pager_go or function(to) self:onGotoPage(to) end,
                    ask = function() self:onShowGotoDialog() end })
            end, self)
        end
        self[1] = canvas
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        UIManager:setDirty(self.show_parent or self, "ui", self.dimen)
    end
    -- Stock measured its swipes against the size it opened with.
    function menu:onSetDimensions() self:updateItems() end
    return menu
end

-- ── Choosing a folder or a file ─────────────────────────────────────────
local function closeButton(menu) return { id = "close", icon = "x", run = function() menu:onClose() end } end

local function chooserView()
    local function crumbs(menu)
        local list = ancestors(menu.path)
        for _i, part in ipairs(list) do part.run = function() menu:changeToPath(part.path) end end
        return list
    end
    local function parentOf(menu)
        for _i, item in ipairs(menu.item_table) do if item.is_go_up then return item end end
    end
    local function counts(menu)
        local folders, files = 0, 0
        for _i, item in ipairs(menu.item_table) do
            if item.is_file then files = files + 1 elseif not item.is_go_up then folders = folders + 1 end
        end
        return folders, files
    end
    local function upText(item)
        local parent = trim(ffiUtil.realpath(item.path) or folderOf(item.path:gsub("/%.%.$", "")))
        return T(_("Up to %1"), parent == homeFolder() and _("Home") or base(parent))
    end
    return {
        height = ROW,
        head = function(menu)
            local left = { icon = "house", run = function() menu:goHome() end, hold = function() menu:showPlusMenu() end }
            if menu.fern_kind then
                left = { icon = "book-action-back", run = function() menu:onClose() end, hold = left.hold }
            end
            return { title = menu.title, crumbs = crumbs(menu), left = left, right = { closeButton(menu) } }
        end,
        row = function(item, menu)
            local function run() menu:onMenuSelect(item) end
            local function hold() menu:onMenuHold(item) end
            if item.is_go_up then return { icon = "arrow-up", label = upText(item), run = run } end
            if not item.is_file then
                return { icon = "book-action-folder", label = (item.text:gsub("/$", "")), chevron = true, run = run, hold = hold }
            end
            return { icon = menu.fern_kind == "image" and "image" or "file", label = item.text, value = item.attr and util.getFriendlySize(item.attr.size or 0),
                run = run, hold = hold }
        end,
        foot = function(menu)
            local foot = { buttons = {} }
            local up = parentOf(menu)
            local hint = menu.fern_kind == "image" and _("Tap an image to see it.") or _("Tap a file to choose it.")
            if menu.select_directory then
                foot.buttons[1] = { label = _("Choose this folder"), icon = "book-action-check", primary = true,
                    run = function() menu:chooseThisFolder() end }
                if menu.select_file then foot.hint = hint end
            else
                local folders, files = counts(menu)
                if folders + files == 0 and up then
                    foot.buttons[1] = { label = upText(up), icon = "arrow-up", primary = true,
                        run = function() menu:onMenuSelect(up) end }
                elseif menu.fern_kind == "audio" and folders > 0 and files == 0 then
                    foot.hint = _("No audio in this folder")
                else
                    foot.hint = hint
                end
            end
            return foot
        end,
        empty = function(menu)
            local folders, files = counts(menu)
            if folders + files > 0 then return end
            if menu.select_directory then
                return { icon = "book-action-folder", title = _("This folder is empty"), text = _("You can still choose it.") }
            elseif menu.fern_kind == "audio" then
                return { icon = "headphones", title = _("No audio in this folder"), text = _("Go up, or choose another folder.") }
            elseif menu.fern_kind == "image" then
                return { icon = "image", title = _("No images in this folder"), text = _("Go up, or choose another folder.") }
            end
            return { icon = "file", title = _("No files to choose here"), text = _("Go up, or choose another folder.") }
        end,
    }
end

function F.installChooser()
    local PathChooser = require("ui/widget/pathchooser")
    if PathChooser._fern_page then return end
    PathChooser._fern_page = true
    local init = PathChooser.init
    function PathChooser:init(...)
        if self.title == true then
            self.title = self.fern_kind == "audio" and _("Choose an audio file")
                or self.fern_kind == "image" and _("Choose a cover")
                or not self.select_file and _("Choose a folder")
                or not self.select_directory and _("Choose a file") or _("Choose a folder or file")
        end
        -- A rotation runs init again.
        if not self._fern_view then
            self._fern_cancelled, F.ctx.cancelled = F.ctx.cancelled, nil
            F.page(self, chooserView())
            -- What is before the last slash of "/" or "/name" is empty.
            if self.path == "" then self.path = "/" end
            if self.path and not lfs.attributes(self.path, "mode") then
                self._fern_missing, self.path = self.path, nearest(self.path)
            end
        end
        return init(self, ...)
    end
    -- A folder that is not there is never chosen: the list says so and shows
    -- the closest one above it.
    local function say(missing, near)
        show(F.notice({}, { title = _("Folder not found"), warning = true,
            blocks = named(base(missing), T(_("Showing %1."), F.place(near))) }))
    end
    local function missing(chooser, path)
        local near = nearest(path)
        chooser:changeToPath(near)
        say(path, near)
        return true
    end
    local shown = PathChooser.onShow
    function PathChooser:onShow(...)
        local result = shown and shown(self, ...)
        if self._fern_missing then
            say(self._fern_missing, self.path)
            self._fern_missing = nil
        end
        return result
    end
    local function there(item)
        local path = ffiUtil.realpath(item.path)
        return path and lfs.attributes(path, "mode") ~= nil
    end
    -- The folder shown is chosen with the button, so its row goes. An empty
    -- list of files keeps only the button that goes up.
    local genItemTable = PathChooser.genItemTable
    function PathChooser:genItemTable(dirs, files, path)
        self.show_current_dir_for_hold = nil
        return genItemTable(self, dirs, files, path)
    end
    -- Stock lists every folder to count what it holds; this list shows none.
    function PathChooser.getMenuItemMandatory() return "" end
    function PathChooser:chooseThisFolder()
        if not isFolder(self.path) then return missing(self, self.path) end
        local path, confirm = ffiUtil.realpath(self.path) or self.path, self.onConfirm
        self._fern_cancelled = nil
        UIManager:close(self)
        if confirm then confirm(path) end
    end
    -- A tap on a file asks, as a hold does in stock, before it is used.
    local select = PathChooser.onMenuSelect
    function PathChooser:onMenuSelect(item)
        if item.is_file and self.select_file then return self:onMenuHold(item) end
        if not item.is_file and not there(item) then return missing(self, (item.path:gsub("/%.%.?$", ""))) end
        return select(self, item)
    end
    local close = PathChooser.onClose
    function PathChooser:onClose(...)
        local back = self._fern_cancelled
        self._fern_cancelled = nil
        local result = close(self, ...)
        if back then back() end
        return result
    end
    -- "Choose this file?" and, on a held folder, "Choose this folder?".
    F.opening(PathChooser, "onMenuHold", function(spec, chooser, item)
        local path = ffiUtil.realpath(item.path) or item.path
        local attr = lfs.attributes(path) or {}
        local is_file = attr.mode == "file"
        local where = F.place(folderOf(path))
        local choose = spec.buttons[1][2]
        local cover_of = is_file and chooser.fern_kind == "image"
        return F.confirm({ ok_callback = function()
            if attr.mode == "directory" and not isFolder(path) then return missing(chooser, path) end
            chooser._fern_cancelled = nil
            -- The list closes first, so what comes next is never under it.
            local confirm = chooser.onConfirm
            UIManager:close(chooser)
            if confirm then confirm(path) end
        end }, { title = cover_of and _("Use this cover?") or is_file and _("Choose this file?") or attr.mode == "directory" and _("Choose this folder?")
                or _("Choose this path?"),
            blocks = cover_of and { { picture = path }, { text = base(path), size = 34, fg = "muted" } }
                or named(base(path), is_file and chooser.detailed_file_info
                    and where .. " · " .. util.getFriendlySize(attr.size) or where),
            ok = cover_of and _("Use") or choose.text })
    end)
    local hold = PathChooser.onMenuHold
    function PathChooser:onMenuHold(item)
        if self.select_directory and not item.is_file and not there(item) then return missing(self, item.path) end
        return hold(self, item)
    end
    F.opening(PathChooser, "showPlusMenu", function(spec)
        return F.buttons(spec, { title = _("Go to or add"), map = {
            [_("Folder shortcuts")] = { icon = "book-action-folder", chevron = true },
            [_("New folder")] = { icon = "plus", chevron = true } } })
    end)
end

function F.choose(options)
    return show(require("ui/widget/pathchooser"):new(options))
end

-- ── Choosing a book ─────────────────────────────────────────────────────
function F.chooseBook(options)
    local Menu = require("ui/widget/menu")
    local files = options.files
    if not files then
        files = {}
        for _i, entry in ipairs(require("readhistory").hist or {}) do
            if not entry.dim then files[#files + 1] = entry.file end
        end
    end
    local items = {}
    for i, file in ipairs(files) do items[i] = { text = base(file), file = file } end
    local menu
    local function choose(file)
        UIManager:close(menu)
        options.onChoose(file)
    end
    local function browse()
        F.choose{ select_directory = false, select_file = true, path = options.path or homeFolder(),
            file_filter = options.file_filter, onConfirm = choose }
    end
    menu = Menu:new{ item_table = {}, covers_fullscreen = true, is_borderless = true, is_popout = false,
        title = options.title or _("Choose a book") }
    function menu.onMenuSelect(_self, item) choose(item.file) return true end
    F.page(menu, { height = 179,
        head = function(self)
            return { title = self.title, sub = options.subtitle or not options.files and _("Recently opened") or nil,
                left = { icon = "book-action-folder", run = browse }, right = { closeButton(self) } }
        end,
        row = function(item, self)
            local title, author, bb = bookInfo(item.file, true)
            return { cover = item.file, cover_bb = bb, label = title, sub = author, run = function() self:onMenuSelect(item) end }
        end,
        foot = function() return { hint = #items > 0 and _("Tap a book to choose it.") or nil } end,
        empty = function()
            if #items == 0 then
                return { icon = "book-action-book", title = _("No books here yet"), text = _("Tap the folder above to find one.") }
            end
        end })
    menu.item_table = items
    menu:updateItems()
    return show(menu)
end

-- ── Arranging ───────────────────────────────────────────────────────────
local TITLES = { ["Manage installed dictionaries"] = _("Manage dictionaries") }

local function arrangeView()
    return {
        height = 127,
        head = function(list)
            local right = {}
            if not list.sort_disabled and #list.item_table > 1 then
                right[1] = { id = "sort", icon = ink("sort"), run = function() list:onShowWidgetMenu() end }
            end
            local title = list.title
            for id, short in pairs(TITLES) do if title == _(id) then title = short end end
            return { title = title, right = right }
        end,
        row = function(item, list, index)
            local row = { label = item.text or "", dim = item.dim, value = item.mandatory }
            if item.checked_func or item.checked ~= nil then
                local on = item.checked
                if item.checked_func then on = item:checked_func() end
                row.check = { on = on and true or false }
            end
            if item.callback and (item.checked_func or list.sort_disabled) then
                row.run = function()
                    item:callback()
                    list:_populateItems()
                end
            end
            if item.hold_callback then
                row.hold = function() item:hold_callback(function() list:_populateItems() end) end
            end
            if not list.sort_disabled then
                row.arrows = { up = index > 1 and function() list:moveRow(index, -1) end or nil,
                    down = index < #list.item_table and function() list:moveRow(index, 1) end or nil }
            end
            return row
        end,
        foot = function(list)
            return { buttons = { { label = _("Cancel"), id = "cancel", run = function() list:onCancelOrClose() end },
                { label = _("Save"), primary = true, run = function() list:onReturn() end } } }
        end,
    }
end

function F.installArrange()
    local SortWidget = require("ui/widget/sortwidget")
    if SortWidget._fern_page then return end
    SortWidget._fern_page = true
    local view = arrangeView()
    -- Stock's own list and footer are built by init; only the page is drawn.
    local init = SortWidget.init
    function SortWidget:init(...)
        self._fern_canvas = nil
        self.covers_fullscreen = true
        local result = init(self, ...)
        self._fern_ready = true
        self:_populateItems()
        return result
    end
    local function fit(self)
        self.items_per_page = capacity(self, view, #self.item_table)
        self.pages = max(1, ceil(#self.item_table / self.items_per_page))
        self.show_page = min(max(1, self.show_page), self.pages)
    end
    local populate = SortWidget._populateItems
    function SortWidget:_populateItems()
        if not self._fern_ready then return populate(self) end
        fit(self)
        if self._fern_canvas then self._fern_canvas:layout() else
            self._fern_canvas = W._row(function(win)
                fit(self)
                return drawPage(win, self, view, { items = self.item_table, page = self.show_page, pages = self.pages,
                    per = self.items_per_page, go = function(to) self:onGoToPage(to) end })
            end, self)
            -- The next page can have no arrow where the last one was tapped.
            local gesture = self._fern_canvas.onGesture
            self._fern_canvas.onGesture = function(canvas, ev)
                local moved = ev.ges == "tap" and self:justMoved()
                local at, x, y = moved and moved.at, ev.pos.x - canvas.dimen.x, ev.pos.y - canvas.dimen.y
                if at and x >= at.x and x < at.x + at.w and y >= at.y and y < at.y + at.h then
                    self:moveAgain(moved)
                    return true
                end
                return gesture(canvas, ev)
            end
        end
        self[1] = self._fern_canvas
        self.layout = {}
        self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
        UIManager:setDirty(self, "ui", self.dimen)
    end
    -- Stock moves the marked row; here each row carries its own arrows.
    local function move(self, index, by)
        fit(self)
        self.marked = index
        self:moveItem(by)
        self.marked = 0
    end
    -- The row leaves its place, so a second tap there would take its neighbor
    -- back. For a second, the same arrow keeps moving the same row.
    function SortWidget:justMoved()
        local moved = self._fern_moved
        return moved and time.now() - moved.time < time.s(1) and moved or nil
    end
    function SortWidget:moveAgain(moved)
        for index, item in ipairs(self.item_table) do
            if item == moved.item then move(self, index, moved.by) break end
        end
        moved.time = time.now()
    end
    function SortWidget:moveRow(index, by)
        local place, moved = (index - 1) % self.items_per_page, self:justMoved()
        if moved and moved.place == place and moved.by == by then return self:moveAgain(moved) end
        local item, at = self.item_table[index], self._fern_canvas:control((by < 0 and "up" or "down") .. index)
        move(self, index, by)
        self._fern_moved = { item = item, by = by, place = place, at = at, time = time.now() }
    end
    -- Stock leaves a row marked after sorting, only to offer its Cancel.
    local sortItems = SortWidget.sortItems
    function SortWidget:sortItems(...)
        sortItems(self, ...)
        self.marked = 0
    end
    function SortWidget:reverseItems()
        if not self.orig_item_table then self.orig_item_table = util.tableDeepCopy(self.item_table) end
        local list = self.item_table
        for i = 1, floor(#list / 2) do list[i], list[#list - i + 1] = list[#list - i + 1], list[i] end
        self.show_page = 1
        self:_populateItems()
    end
    -- Cancel, Back and a swipe down put back the order the list opened with.
    function SortWidget:onCancelOrClose()
        self:onCancel()
        return self:onClose()
    end
    local swipe = SortWidget.onSwipe
    function SortWidget:onSwipe(arg, ges)
        if ges.direction == "south" then return self:onCancelOrClose() end
        return swipe(self, arg, ges)
    end
    function SortWidget:onSetDimensions() self:_populateItems() end
    F.opening(SortWidget, "onShowWidgetMenu", function(spec, list)
        local buttons = {}
        for i, row in ipairs(spec.buttons) do buttons[i] = row end
        buttons[#buttons + 1] = {{ text = _("Reverse the order"), callback = function() list:reverseItems() end }}
        return F.buttons({ buttons = buttons }, { title = _("Sort by") })
    end)
end

function F.arrange(options)
    return show(require("ui/widget/sortwidget"):new(options))
end

-- ── Recognizing stock dialogs ───────────────────────────────────────────
local rules = { confirm = {}, info = {}, choice = {}, input = {} }

-- "Set '%1' as HOME folder?" as a pattern of the translated text, and which
-- %n each capture stands for.
local function pattern(text)
    local out, order, at = "", {}, 1
    while true do
        local from, to, n = text:find("%%(%d)", at)
        out = out .. text:sub(at, (from or 0) - 1):gsub("%p", "%%%0")
        if not from then break end
        out, at = out .. "(.-)", to + 1
        order[#order + 1] = tonumber(n)
    end
    return "^" .. out, order
end
F.pattern = pattern

-- A counted text in all its forms: some languages have three or more.
local function forms(id)
    local list, seen = {}, {}
    for _i, n in ipairs{ 1, 2, 0, 3, 5, 6, 8, 11, 21, 100, 1000000 } do
        local text = N_(id[1], id[2], n)
        if not seen[text] then seen[text], list[#list + 1] = true, text end
    end
    return list
end

-- `id` is a gettext id, { one, many } for a counted one, or { text = } for a
-- text that is translated already. An id that ends in "…*", or any id with
-- `open`, matches a text that goes on after it; the rest is the last value.
function F.rule(kind, id, build, open_end)
    local ids = type(id) ~= "table" and { id } or id.text and { id.text } or forms(id)
    for _i, one in ipairs(ids) do
        local open = open_end
        if type(id) == "string" and one:sub(-#"…*") == "…*" then
            open, one = true, one:sub(1, -#"…*" - 1)
        end
        -- gettext answers "" with the catalog's own header.
        local text = (type(id) == "table" or one == "") and one or _(one)
        local p, order = pattern(text)
        table.insert(rules[kind], { pattern = p .. (open and "(.*)$" or "$"), order = order, open = open, build = build })
    end
end

local function translate(kind, text, spec)
    if type(text) ~= "string" then return end
    for _i, rule in ipairs(rules[kind]) do
        local found = { text:match(rule.pattern) }
        if #found > 0 then
            local values = {}
            for i, n in ipairs(rule.order) do values[n] = found[i] end
            if rule.open then values[#rule.order + 1] = found[#found] end
            local win = rule.build(spec, values[1], values[2])
            if win then return win end
        end
    end
end

-- A stock class answers with Fern's window when `build` returns one. Only
-- the class itself: its subclasses build other windows.
local function intercept(path, build)
    local ok, class = pcall(require, path)
    if not ok or type(class) ~= "table" or type(class.new) ~= "function" or rawget(class, "_fern_files") then return end
    class._fern_files = true
    local new = class.new
    class.new = function(self, spec)
        if self == class and type(spec) == "table" then
            local done, win = pcall(build, spec, new, self)
            if done and win then return win end
            if not done then logger.warn("Fern files: stock window kept:", win) end
        end
        return new(self, spec)
    end
end

function F.installRules()
    intercept("ui/widget/confirmbox", function(spec) return translate("confirm", spec.text, spec) end)
    intercept("ui/widget/infomessage", function(spec) return translate("info", spec.text, spec) end)
    intercept("ui/widget/multiconfirmbox", function(spec) return translate("choice", spec.text, spec) end)
    intercept("ui/widget/inputdialog", function(spec, new, class)
        local change = translate("input", spec.title, spec)
        if not change then return end
        local copy = {}
        for k, v in pairs(spec) do copy[k] = v end
        for k, v in pairs(change) do copy[k] = v end
        local after = copy.fern_ready
        copy.fern_ready = nil
        local dialog = new(class, copy)
        if after then after(dialog) end
        return dialog
    end)
end

-- The first ButtonDialog (or `class`) that a method opens while it runs.
function F.opening(owner, method, build, class_path)
    local native = owner and owner[method]
    if type(native) ~= "function" then return logger.warn("Fern files: no stock", method) end
    owner[method] = function(...)
        local class = require(class_path or "ui/widget/buttondialog")
        local own, args = rawget(class, "new"), table.pack and table.pack(...) or { n = select("#", ...), ... }
        class.new = function(self, spec)
            class.new = own
            if self == class then
                local ok, win = pcall(build, spec or {}, unpack(args, 1, args.n))
                if ok and win then return win end
                if not ok then logger.warn("Fern files: stock window kept:", win) end
            end
            return self:new(spec)
        end
        local result = { pcall(native, ...) }
        class.new = own
        if not result[1] then error(result[2], 0) end
        return unpack(result, 2, table.maxn(result))
    end
end

-- The same for a list (BookList or Menu) that a method opens: it becomes a page.
function F.listing(owner, method, class_path, view)
    local native = owner and owner[method]
    if type(native) ~= "function" then return logger.warn("Fern files: no stock", method) end
    owner[method] = function(...)
        local class = require(class_path)
        local own, args = rawget(class, "new"), { ... }
        class.new = function(self, spec)
            class.new = own
            local paged = {}
            for key, value in pairs(spec) do paged[key] = value end
            local ok, menu = pcall(function() return self:new(F.page(paged, view(unpack(args)))) end)
            if ok then return menu end
            logger.warn("Fern files: stock list kept:", menu)
            return self:new(spec)
        end
        local result = { pcall(native, ...) }
        class.new = own
        if not result[1] then error(result[2], 0) end
        return unpack(result, 2, table.maxn(result))
    end
end

-- Remembers a value for the windows opened while `fn` runs, and for the
-- callbacks those windows run later.
local function with(key, value, fn, ...)
    local before = F.ctx[key]
    F.ctx[key] = value
    local result = { pcall(fn, ...) }
    F.ctx[key] = before
    if not result[1] then error(result[2], 0) end
    return unpack(result, 2, table.maxn(result))
end

-- Runs `run` (a row that opens a field, a list or another window) and calls
-- `back` once everything it opened is closed. A stock field is not modal: the
-- window it was opened from has to be closed first, and comes back after.
function F.after(run, back)
    local function visible()
        for i = #UIManager._window_stack, 1, -1 do
            local widget = UIManager._window_stack[i].widget
            if not widget.toast and not widget.invisible then return widget end
        end
    end
    local below = visible()
    local seen = {}
    for _i, window in ipairs(UIManager._window_stack) do seen[window.widget] = true end
    run()
    local function follow()
        local opened
        for _i, window in ipairs(UIManager._window_stack) do
            local widget = window.widget
            if not seen[widget] and not widget.toast and not widget.invisible then opened = opened or widget end
        end
        if not opened then
            -- The place it was opened from is gone too: nothing to go back to.
            if visible() == below then back() end
            return
        end
        seen[opened] = true
        local closed = opened.onCloseWidget
        opened.onCloseWidget = function(...)
            local result = closed and closed(...)
            seen[opened] = nil
            opened.onCloseWidget = closed
            UIManager:nextTick(follow)
            return result
        end
    end
    follow()
end

-- ── Fields ──────────────────────────────────────────────────────────────
-- The line under a field that says what is wrong with it.
local function errorLine(text, width)
    return W._row(function(win)
        local box = win:box(text, 34, width - 52, { bg = "warning" })
        local h = box:getSize().h + 24
        win:rect(0, 0, width, h, "warning")
        win:rect(0, 0, 8, h, "ink")
        win:place(box, 32, 12)
        return width, h
    end)
end

-- A check row that gives its place to the error line while there is one.
local Slot = require("ui/widget/container/inputcontainer"):extend{}
function Slot:init()
    local line = errorLine("A", self.width)
    self.dimen = Geom:new{ w = self.width, h = max(line.dimen.h, self.check:getSize().h) }
    line:free()
    self[1] = self.check
end
function Slot:getSize() return self.dimen end
function Slot:setError(text)
    if self.text == text then return end
    self.text = text
    if self.line then self.line:free() end
    self.line = text and errorLine(text, self.width) or nil
    self[1] = self.line or self.check
    UIManager:setDirty(self.show_parent, "ui", self.dimen)
end
function Slot:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, require("ffi/blitbuffer").COLOR_WHITE)
    local h = self[1]:getSize().h
    self[1]:paintTo(bb, x, y + floor((self.dimen.h - h) / 2))
end

local function buttonsWith(rows, change)
    local out = {}
    for r, row in ipairs(rows or {}) do
        out[r] = {}
        for b, button in ipairs(row) do
            local copy = {}
            for k, v in pairs(button) do copy[k] = v end
            change(copy)
            out[r][b] = copy
        end
    end
    return out
end
F.buttonsWith = buttonsWith

-- ── The file windows ────────────────────────────────────────────────────
local function installWindows()
    local rule = F.rule
    local warning = function(title, blocks) return function(spec, ...)
        local list = type(blocks) == "function" and blocks(...) or blocks
        return F.notice(spec, { title = title, warning = true, blocks = list })
    end end
    local function nameOf(path) return named(base(path)) end

    -- Deleting.
    for _i, id in ipairs{ "Delete file permanently?", "Delete folder permanently?" } do
        rule("confirm", id .. "…*", function(spec, rest)
            -- The folder too: two books in different folders can share a name.
            local path = util.trim(rest)
            return F.confirm(spec, { title = _(id), blocks = named(base(path), F.place(folderOf(trim(path)))) })
        end)
    end
    rule("confirm", "Delete selected files?\nIf you delete a file, it is permanently lost.…*", function(spec)
        local manager = require("apps/filemanager/filemanager").instance
        return F.confirm(spec, { title = _("Delete selected files?"),
            blocks = named(manager and manager.selected_files and count(manager.selected_files), _("They cannot be recovered.")) })
    end)
    rule("info", "Failed to delete:\n%1", warning(_("Failed to delete"), nameOf))
    rule("info", { "Failed to delete 1 file.", "Failed to delete %1 files." }, function(spec, n)
        return F.notice(spec, { title = _("Failed to delete"), warning = true,
            blocks = named(T(N_("1 file", "%1 files", tonumber(n) or 1), n or 1), _("These files stay selected.")) })
    end)
    rule("info", "File not found:\n%1", warning(_("This file is gone"), nameOf))

    -- Renaming, moving and copying.
    local function exists(spec, name, kind, extra)
        return F.confirm(spec, { title = kind, blocks = named(name, extra) })
    end
    rule("confirm", "File already exists:\n%1\nOverwrite file?", function(spec, name)
        return exists(spec, name, _("File already exists"))
    end)
    rule("confirm", "Folder already exists:\n%1\nMove the folder inside it?", function(spec, name)
        return exists(spec, name, _("Folder already exists"), _("Move the folder inside it?"))
    end)
    rule("confirm", "File already exists:\n%1", function(spec, name) return exists(spec, name, _("File already exists")) end)
    rule("confirm", "Folder already exists:\n%1", function(spec, name) return exists(spec, name, _("Folder already exists")) end)
    local function blocked(title, extra) return function(spec, name)
        return F.notice(spec, { title = title, warning = true, blocks = named(name, extra) })
    end end
    rule("info", "Folder already exists:\n%1\nFile cannot be renamed.", blocked(_("Folder already exists"), _("File cannot be renamed.")))
    rule("info", "File already exists:\n%1\nFolder cannot be renamed.", blocked(_("File already exists"), _("Folder cannot be renamed.")))
    rule("info", "File already exists:\n%1", blocked(_("File already exists")))
    rule("info", "Folder already exists:\n%1", blocked(_("Folder already exists")))
    rule("info", "Failed to rename:\n%1\nto:\n%2", warning(_("Failed to rename"),
        function(from, to) return named(base(from) .. " → " .. base(to)) end))
    for id, title in pairs{ ["Failed to move:\n%1\nto:\n%2"] = _("Failed to move"), ["Failed to copy:\n%1\nto:\n%2"] = _("Failed to copy") } do
        rule("info", id, warning(title, function(from, to) return named(base(from) .. " → " .. base(to)) end))
    end
    for _i, texts in ipairs{ { "1 file was not moved", "%1 files were not moved", _("Failed to move") },
        { "1 file was not copied", "%1 files were not copied", _("Failed to copy") } } do
        rule("info", { texts[1], texts[2] }, function(spec, n)
            return F.notice(spec, { title = texts[3], warning = true,
                blocks = named(T(N_("1 file", "%1 files", tonumber(n) or 1), n or 1), _("These files stay selected.")) })
        end)
    end
    for id, title in pairs{ ["Move selected files?"] = _("Move selected files?"),
        ["Move selected files to the current folder?"] = _("Move selected files?"),
        ["Copy selected files?"] = _("Copy selected files?"),
        ["Copy selected files to the current folder?"] = _("Copy selected files?") } do
        rule("confirm", id, function(spec)
            local at = F.ctx.moving
            -- Stock starts with "overwrite existing files" on.
            return F.confirm(spec, { title = title, unchecked = true, blocks = at and named(count(at.files) .. " → " .. at.folder) })
        end)
    end
    rule("info", "Failed to create folder:\n%1", warning(_("Failed to create folder"), nameOf))

    -- Home, opening and books.
    rule("confirm", "Set '%1' as HOME folder?", function(spec, path)
        return F.confirm(spec, { title = _("Set as Home folder?"), blocks = nameOf(path), ok = _("Set as Home") })
    end)
    rule("confirm", "Open this file?…*", function(spec, rest)
        local file = F.ctx.opening
        return F.confirm(spec, { title = _("Open this file?"),
            blocks = file and { { book = file } } or named(util.trim(rest)) })
    end)
    rule("choice", "Do you want to open %1?", function(spec, name)
        local file = F.ctx.random
        return F.window{ title = _("Open this book?"),
            blocks = function() return file and { { book = file } } or named(name) end,
            actions = { cancelAction(spec.cancel_callback), { label = spec.choice2_text, run = spec.choice2_callback, id = "another" },
                W.primary(spec.choice1_text, spec.choice1_callback) } }
    end)
    rule("info", "File not found", function(spec)
        if not F.ctx.random_open then return end
        return F.notice(spec, { title = _("No book found"), blocks = named(_("This folder has no books.")) })
    end)
    rule("confirm", "Set selected documents status?", function(spec)
        local at = F.ctx.status
        return F.confirm(spec, { title = _("Set selected documents status?"),
            blocks = at and named(bookCount(at.files) .. " → " .. at.status) })
    end)
    rule("info", "File '%1' does not exist.", warning(_("This file is gone"), nameOf))
    rule("info", "File '%1' is not supported.", warning(_("This file is not supported"), nameOf))
    rule("info", "No reader engine for this file or invalid file.", warning(_("This file is not supported"),
        function() return named(F.ctx.reading and base(F.ctx.reading)) end))

    -- Reset.
    local lost = _("What you check is permanently lost. The book file stays.")
    rule("confirm", "Reset this document?…*", function(spec, rest)
        local path = rest:match("^%s*([^\n]+)")
        return F.confirm(spec, { title = _("Reset this document?"), blocks = named((bookInfo(path or "")), lost) })
    end)
    rule("confirm", "Reset selected documents?…*", function(spec)
        return F.confirm(spec, { title = _("Reset selected documents?"), blocks = named(F.ctx.reset and bookCount(F.ctx.reset),
            _("Settings, progress, bookmarks, highlights and notes are permanently lost. The book files stay.")) })
    end)

    -- Open with.
    for id, text in pairs{ ["Always open '%2' with %1?"] = "%1", ["Always open %2 files with %1?"] = _("%1 files") } do
        rule("confirm", id, function(spec, engine, what)
            local again = F.ctx.engines
            local cancelled = spec.cancel_callback
            local back = { ok_callback = spec.ok_callback, ok_text = spec.ok_text, cancel_callback = function()
                if cancelled then cancelled() end
                if again then again() end
            end }
            return F.confirm(back, { title = T(_("Always open with %1?"), engine), blocks = named(T(text, what)) })
        end)
    end

    -- Convert.
    rule("confirm", "Overwrite existing HTML file?", function(spec)
        return F.confirm(spec, { title = _("Overwrite existing HTML file?"), blocks = F.ctx.converting and nameOf(F.ctx.converting .. ".html") })
    end)
    rule("info", "Running %1 script %2…", function(spec, _kind, name) return F.notice(spec, { text = name .. "…" }) end)
    rule("info", "The script exited successfully.", function(spec) return F.notice(spec, { text = _("Script finished") }) end)
    rule("info", "The script returned a non-zero status code: %1!", warning(_("Script failed"),
        function(code) return named(T(_("It ended with code %1."), code)) end))

    -- Shortcuts, File search and collections.
    rule("info", "Shortcut already exists.", function(spec)
        return F.notice(spec, { title = _("Already in Folder shortcuts"), blocks = F.ctx.shortcut and nameOf(F.ctx.shortcut) })
    end)
    rule("confirm", "No results for '%1'.…*", function(spec) return F.noResults(spec) end)
    rule("confirm", { "1 book has been skipped.", "%1 books have been skipped." }, function(spec, n)
        n = tonumber(n) or 1
        return F.confirm(spec, { title = _("Some books were skipped"),
            blocks = named(T(N_("The metadata of 1 book is not extracted yet.", "The metadata of %1 books is not extracted yet.", n), n),
                _("Extract it now to search in it.")) })
    end, true)
    rule("info", "No books added to collection", function(spec) return F.notice(spec, { text = _("No books added") }) end)
    rule("info", { "1 book added to collection", "%1 books added to collection" }, function(spec)
        return F.notice(spec, { text = spec.text })
    end)

    -- Archive viewer.
    -- Stock says "extracted" whatever happened; F.ctx.extracted counts what did.
    rule("info", "Extracted to %1", function(spec, path)
        local at = F.ctx.extracted
        if not at then return end
        local blocks = named(base(path), F.place(folderOf(path)))
        if at.done > 0 then return F.notice(spec, { title = _("File extracted"), blocks = blocks }) end
        return F.notice({}, { title = _("Failed to extract"), warning = true, blocks = blocks })
    end)
    rule("info", "All files extracted to %1", function(spec, path)
        local at = F.ctx.extracted
        if not at then return end
        if at.failed == 0 and at.done > 0 then
            return F.notice(spec, { title = _("All files extracted"), blocks = named(F.place(path)) })
        elseif at.failed == 0 then
            return F.notice({}, { title = _("No files in this archive"), warning = true })
        end
        return F.notice({}, { title = at.done > 0 and _("Some files were not extracted") or _("Failed to extract"), warning = true,
            blocks = named(T(N_("1 file", "%1 files", at.failed), at.failed), F.place(path)) })
    end)

    -- Archive folder.
    for _i, texts in ipairs{ { "Book moved.\nDo you want to open it from the archive folder?", _("Book moved") },
        { "Book copied.\nDo you want to open it from the archive folder?", _("Book copied") } } do
        rule("confirm", texts[1], function(spec)
            return F.confirm(spec, { title = texts[2], blocks = named(_("Open it from the archive folder?")) })
        end)
    end

    -- Text editor.
    rule("confirm", "Clean text editor history?", function(spec)
        return F.confirm(spec, { title = _("Clean text editor history?"), blocks = named(_("The files stay.")) })
    end)
    rule("confirm", "This file does not exist:\n\n%1\n\nDo you want to create it and start editing it?", function(spec, path)
        return F.confirm(spec, { title = _("Create this file?"), blocks = named(base(path), F.place(folderOf(path))) })
    end)
    rule("confirm", "This file is %2:\n\n%1\n\nAre you sure you want to open it?\n\nOpening big files may take some time.", function(spec, path, size)
        return F.confirm(spec, { title = _("Open this large file?"),
            blocks = named(base(path), size .. " · " .. _("Opening it may take some time.")) })
    end)
    rule("confirm", "File path:\n%1\n\nThis file does not exist anymore.\n\nRemove it from text editor history?", function(spec, path)
        return F.confirm(spec, { title = _("Remove from the history?"), blocks = named(base(path), _("This file is gone.")) })
    end)
    rule("confirm", "File path:\n%1\n\nFile size: %2 bytes\nLast modified: %3\n\nRemove this file from text editor history?", function(spec, path)
        local attr = lfs.attributes(path) or {}
        return F.confirm(spec, { title = _("Remove from the history?"), blocks = named(base(path), F.place(folderOf(path)) .. "\n"
            .. util.getFriendlySize(attr.size or 0) .. " · " .. os.date("%Y-%m-%d %H:%M", attr.modification)) })
    end)
    rule("confirm", { text = _("Lua syntax check failed:\n\n%1\n\nKOReader may crash if this is saved.\nDo you really want to save to this file?\n\n%2") },
        function(spec, reason)
            return F.confirm(spec, { title = _("Save with an error?"), icon = "book-action-warning",
                blocks = named(reason, _("Fern may stop working if this file is saved like this.")) })
        end)
    rule("confirm", "Text content is empty.\nDo you want to keep this file as empty, or do you prefer to delete it?\n\n%1", function(spec, path)
        return F.confirm(spec, { title = _("This file is empty"), blocks = nameOf(path) })
    end)
    rule("info", "This file is not a regular file:\n\n%1", warning(_("This is not a file"), nameOf))
    rule("info", "This file can not be created:\n\n%1\n\nReason: %2", warning(_("This file cannot be created"),
        function(path, reason) return named(base(path), reason) end))
    rule("info", "Lua syntax check failed:\n\n%1", warning(_("Error in this file"), function(reason) return named(reason) end))
    rule("info", "Failed saving file: %1", warning(_("Not saved"), function(reason) return named(reason) end))
    rule("info", "Failed deleting file: %1", warning(_("Failed to delete"), function(reason) return named(reason) end))
    rule("info", "Saving failed.", warning(_("Not saved"), named(_("Your text stays in the editor."))))
end

-- ── The file fields ─────────────────────────────────────────────────────
-- The field's frame and keyboard are the shared dialogs'. Here are its
-- words, its buttons and what is checked while typing.
local function installFields()
    local rule = F.rule
    for id in pairs{ ["Rename file"] = true, ["Rename folder"] = true } do
        rule("input", id, function(spec) return { title = _("Rename"), input_hint = spec.input } end)
    end
    rule("input", "New folder", function(spec)
        -- Only a folder made on the Kobo can be looked up; Cloud storage has its own.
        local dialog, slot
        local folder = F.ctx.folder
        local function check()
            if not (dialog and dialog._input_widget and slot) then return end
            local text = dialog:getInputText()
            local taken = text ~= "" and folder and lfs.attributes(folder .. "/" .. text, "mode")
            slot:setError(taken and (taken == "directory" and _("A folder with this name already exists.")
                or _("A file with this name already exists.")) or nil)
            local create = dialog.button_table and dialog.button_table:getButtonById("create")
            local on = text ~= "" and not taken
            if create and create.enabled ~= on then
                create:enableDisable(on)
                create:refresh()
            end
        end
        return { input_hint = _("Folder name"), edited_callback = check,
            buttons = buttonsWith(spec.buttons, function(button)
                if button.text == _("Create") then
                    button.id = "create"
                    button.enabled_func = function()
                        local text = dialog and dialog._input_widget and dialog:getInputText() or ""
                        return text ~= "" and not (slot and slot.text)
                    end
                    local create = button.callback
                    -- The keyboard's Enter runs this too, past a disabled button.
                    button.callback = function()
                        check()
                        if button.enabled_func() then return create() end
                    end
                end
            end),
            fern_ready = function(made)
                dialog = made
                local add = made.addWidget
                function made:addWidget(widget, ...)
                    if not slot and widget.checked ~= nil then
                        slot = Slot:new{ check = widget, width = widget:getSize().w, show_parent = made }
                        -- A kept draft can already be a folder that exists.
                        slot.width = max(slot.width, made:getAddedWidgetAvailableWidth())
                        slot:init()
                        add(self, slot, ...)
                        return check()
                    end
                    return add(self, widget, ...)
                end
            end }
    end)
    rule("input", "Enter folder shortcut name", function()
        return { title = _("Shortcut name"), input_hint = _("Name"), description = false }
    end)
    rule("input", "Enter text to search for in filename", function(spec)
        local row = spec.buttons[1]
        local cancel, home, here = row[1], {}, {}
        for k, v in pairs(row[2]) do home[k] = v end
        for k, v in pairs(row[3]) do here[k] = v end
        -- Home folder is the main button, and Enter on the keyboard, once there is one.
        if home.enabled ~= false then home.is_enter_default, here.is_enter_default = true, nil end
        return { title = _("File search"), input_hint = _("File name"), buttons = { { cancel, here, home } } }
    end)
    for id, again in pairs{ ["Input document password"] = false, ["Password is incorrect, try again?"] = true } do
        rule("input", id, function(spec)
            return { title = _("Document password"), input_hint = _("Password"),
                buttons = buttonsWith(spec.buttons, function(button)
                    if button.text == _("OK") then button.text = _("Open") end
                end),
                fern_ready = again and function(dialog)
                    dialog:addWidget(errorLine(_("Password is incorrect, try again."), dialog:getAddedWidgetAvailableWidth()), nil, true)
                end or nil }
        end)
    end
    rule("input", "Enter file type for new books", function() return { title = _("File types of new books") } end)
    rule("input", "Enter filename", function(spec)
        return F.ctx.new_file and { title = _("New file"), input_hint = _("File name"), buttons = spec.buttons } or nil
    end)
end

-- ── Open with ───────────────────────────────────────────────────────────
local function defaultsWindow(text, back)
    local rows = {}
    for line in text:gmatch("[^\n]+") do
        local kind, engine = line:match("^(%S+)%s*:%s*(.*)$")
        if kind then rows[#rows + 1] = { row = { label = kind:upper(), value = engine } } end
    end
    return F.window{ title = _("Defaults for file types"), blocks = function() return rows end,
        cancel = type(back) == "function" and back or nil }
end

local function openWith(spec)
    -- Stock's callbacks read these fields of the dialog they belong to.
    local state = { checked_button = nil }
    local file_check = { text = _("Always use this engine for this file"), checked = false }
    local type_check = { text = _("Always use this engine for file type"), checked = false }
    local function choose(button)
        state.checked_button = button
        for check, off in pairs{ [file_check] = button.provider.disable_file, [type_check] = button.provider.disable_type } do
            check.enabled = not off
            if off then check.checked = false end
        end
    end
    local options = {}
    for _i, row in ipairs(spec.radio_buttons) do
        options[#options + 1] = row[1]
        if row[1].checked or not state.checked_button then choose(row[1]) end
    end
    local actions = spec.buttons[#spec.buttons]
    local reopen
    local function build()
        return F.window{ title = _("Open with…"),
            blocks = function()
                local list = {}
                for _i, button in ipairs(options) do
                    list[#list + 1] = { row = { label = button.text, selected = button == state.checked_button, keep = true,
                        run = function() choose(button) end } }
                end
                for i = 1, #spec.buttons - 1 do
                    for _b, button in ipairs(spec.buttons[i]) do
                        local view = button.text == _("View defaults for file types")
                        list[#list + 1] = { row = { label = button.text, icon = view and "book-action-info" or ink("refresh"),
                            chevron = view, run = function()
                                if view then with("defaults", reopen, button.callback) else button.callback() end
                            end } }
                    end
                end
                list[#list + 1] = { check = file_check }
                list[#list + 1] = { check = type_check }
                return list
            end,
            actions = { cancelAction(), W.primary(actions[2].text, function() with("engines", reopen, actions[2].callback) end) } }
    end
    reopen = function() show(build()) end
    local win = build()
    win.radio_button_table, win._check_file_button, win._check_global_button = state, file_check, type_check
    return win
end

-- ── File search ─────────────────────────────────────────────────────────
function F.searchView(searcher)
    local FileSearcher = require("apps/filemanager/filemanagerfilesearcher")
    return {
        height = 137,
        head = function(menu)
            return { title = _("File search"), sub = T("“%1”", FileSearcher.search_string or ""),
                left = { icon = "book-action-back", run = function()
                    menu:onClose()
                    searcher:onShowFileSearch()
                end },
                right = { { id = "select", icon = searcher.selected_files and "book-action-more" or ink("list-checks"),
                    run = function()
                        searcher:setSelectMode()
                        menu:updateItems()
                    end }, closeButton(menu) } }
        end,
        row = function(item, menu)
            return { icon = item.dim and "book-action-check" or item.is_file and "file" or "book-action-folder",
                selected = item.dim, label = base(item.path), sub = F.place(folderOf(trim(item.path))), sub_left = true,
                run = function() menu:onMenuSelect(item) end, hold = function() menu:onMenuHold(item) end }
        end,
        foot = function()
            if searcher.selected_files then return { hint = count(searcher.selected_files) } end
        end,
    }
end

-- "No results." is a page, with the way back to the field.
function F.noResults(spec)
    local extract = spec.ok_text == _("Extract")
    local searcher = F.ctx.searcher
    local FileSearcher = require("apps/filemanager/filemanagerfilesearcher")
    local menu = require("ui/widget/menu"):new{ item_table = {}, covers_fullscreen = true, is_borderless = true, is_popout = false }
    local function again()
        menu:onClose()
        if searcher then searcher:onShowFileSearch() end
    end
    F.page(menu, { height = ROW,
        head = function()
            return { title = _("File search"), sub = T("“%1”", FileSearcher.search_string or ""),
                left = { icon = "book-action-back", run = again }, right = { closeButton(menu) } }
        end,
        row = function() end,
        foot = function()
            local buttons = { { label = _("Search again"), primary = true, run = again } }
            if extract then
                buttons[2] = { label = _("Extract metadata"), id = "extract", run = function()
                    menu:onClose()
                    spec.ok_callback()
                end }
            end
            return { left = true, buttons = buttons }
        end,
        empty = function()
            return { icon = ink("search"), title = _("No results."), text = extract
                and _("Some books were skipped: their metadata is not extracted yet.") or _("Try Home folder, or include subfolders.") }
        end })
    menu:updateItems()
    return menu
end

-- ── Folder shortcuts ────────────────────────────────────────────────────
local function shortcutsView(manager)
    return {
        height = 137,
        head = function(menu)
            local right = { closeButton(menu) }
            if not menu.select_callback then
                table.insert(right, 1, { id = "add", icon = "plus", run = function() manager:addShortcut() end,
                    hold = function() manager:showMenu() end })
            end
            return { title = _("Folder shortcuts"), right = right }
        end,
        row = function(item, menu)
            local props = item.provider and manager.provider_props[item.provider]
            return { icon = item.provider == "home_dir" and "house" or "book-action-folder", label = item.name,
                sub = manager.settings.show_path ~= false and F.place(item.folder) or nil, sub_left = true,
                value = manager.settings.show_type ~= false and props
                    and (props.is_plugin and _("Plugin") or _("Fern folder")) or nil,
                run = function() menu:onMenuSelect(item) end,
                hold = not menu.select_callback and function() menu:onMenuHold(item) end or nil }
        end,
        empty = function(menu)
            if #menu.item_table > 0 then return end
            return { icon = "book-action-folder", title = _("No shortcuts yet"),
                text = not menu.select_callback and _("Tap + to save a folder.") or nil }
        end,
    }
end

local function installShortcuts()
    local Shortcuts = require("apps/filemanager/filemanagershortcuts")
    F.listing(Shortcuts, "onShowFolderShortcutsDialog", "ui/widget/menu", function(manager) return shortcutsView(manager) end)
    F.opening(Shortcuts, "onMenuHold", function(spec, _menu, item)
        return F.buttons(spec, { title = item.name, sub = F.place(item.folder), map = {
            [_("Rename shortcut")] = { icon = ink("pen"), rank = 1 }, [_("Set folder")] = { icon = "book-action-folder", rank = 1 },
            [_("Remove shortcut")] = { icon = "book-action-trash", rank = 2 },
            [_("Paste to folder")] = { icon = "book-action-folder" },
            [_("Copy selected files to folder")] = { icon = ink("copy") },
            [_("Move selected files to folder")] = { icon = "book-action-folder" } } })
    end)
    -- Set folder: stock leaves the list as it was. The rows are named from the
    -- Home folder on, so a new Home changes all of them.
    F.opening(Shortcuts, "setProviderFolder", function(spec, manager)
        local confirm = spec.onConfirm
        function spec.onConfirm(...)
            confirm(...)
            if manager.shortcuts_menu then manager:updateItemTable() end
        end
        return require("ui/widget/pathchooser"):new(spec)
    end, "ui/widget/pathchooser")
    F.opening(Shortcuts, "addShortcut", function(spec)
        local map = { [_("Folder")] = { icon = "book-action-folder", label = _("Choose a folder…"), rank = 1 } }
        for _p, props in pairs(Shortcuts.provider_props) do map[props.name] = { icon = "book-action-folder" } end
        map[Shortcuts.provider_props.home_dir.name] = { icon = "house" }
        return F.buttons(spec, { title = _("Add a shortcut"), map = map })
    end)
    F.opening(Shortcuts, "showMenu", function(spec)
        return F.buttons(spec, { title = _("Options"), map = {
            [_("Show marker in file list")] = { label = _("Mark shortcuts in the file list") },
            [_("Show shortcut name in subtitle")] = { label = _("Show the name in the subtitle") },
            [_("Show path in shortcut list")] = { label = _("Show the path in this list") },
            [_("Show type in shortcut list")] = { label = _("Show the type in this list") } } })
    end)
    -- The folder whose shortcut exists, for the notice that says so.
    local has = Shortcuts.hasFolderShortcut
    function Shortcuts:hasFolderShortcut(folder, for_marker)
        if not for_marker then F.ctx.shortcut = folder end
        return has(self, folder, for_marker)
    end
end

-- ── Stock's file methods ────────────────────────────────────────────────
local function installManager()
    local FileManager = require("apps/filemanager/filemanager")
    local util_module = require("apps/filemanager/filemanagerutil")
    local function wrap(owner, method, make)
        local native = owner[method]
        if type(native) == "function" then owner[method] = make(native) end
    end
    wrap(FileManager, "showCopyMoveSelectedFilesDialog", function(native) return function(self, close, folder)
        local where = folder or self.file_chooser and self.file_chooser.path
        return with("moving", { files = self.selected_files, folder = where and base(where) or "" }, native, self, close, folder)
    end end)
    wrap(FileManager, "createFolder", function(native) return function(self, ...)
        return with("folder", self.file_chooser and self.file_chooser.path, native, self, ...)
    end end)
    wrap(FileManager, "openRandomFile", function(native) return function(...)
        return with("random_open", true, native, ...)
    end end)
    wrap(util_module, "getRandomFile", function(native) return function(...)
        local file = native(...)
        F.ctx.random = file
        return file
    end end)
    wrap(util_module, "openFile", function(native) return function(ui, file, ...)
        return with("opening", file, native, ui, file, ...)
    end end)
    wrap(util_module, "genMultipleStatusButtonsRow", function(native) return function(files, ...)
        local row = native(files, ...)
        for _i, button in ipairs(row) do
            local ask = button.callback
            button.callback = function() return with("status", { files = files, status = button.text }, ask) end
        end
        return row
    end end)
    wrap(util_module, "genMultipleResetSettingsButton", function(native) return function(files, ...)
        local button = native(files, ...)
        local ask = button.callback
        button.callback = function() return with("reset", files, ask) end
        return button
    end end)
    F.opening(util_module, "showChooseDialog", function(spec, header, _done, current, default)
        local path = current or default
        return F.buttons(spec, { title = (header:gsub("%s*:%s*$", "")), sub = path and F.place(path) or _("not set"), map = {
            [_("Choose folder")] = { icon = "book-action-folder", chevron = true }, [_("Choose file")] = { icon = "file", chevron = true },
            [_("Use default")] = { icon = ink("refresh") }, [_("Reset")] = { icon = ink("refresh") } } })
    end)
    F.opening(FileManager, "showOpenWithDialog", openWith, "ui/widget/openwithdialog")
    F.rule("info", "…*", function(spec) if F.ctx.defaults then return defaultsWindow(spec.text, F.ctx.defaults) end end)
    -- Folders above: the folders on the way here, and those inside in flat view.
    F.opening(FileManager, "onShowFolderMenu", function(spec, manager)
        local rows, last = {}, nil
        for _r, line in ipairs(spec.buttons) do
            local button = line[1]
            if not button then last = last or #rows else
                local text = button.text:gsub("^%s*└%s*", "")
                local home = text:find("\u{f015}", 1, true) ~= nil
                text = text:gsub("%s*\u{f015}", ""):gsub("^/(.)", "%1")
                rows[#rows + 1] = { row = { label = text, icon = home and "house" or "book-action-folder",
                    value = home and _("Home folder") or nil, indent = last and last or #rows, run = button.callback } }
            end
        end
        rows[last or #rows].row.selected = true
        -- A deep folder keeps its name readable.
        for _i, one in ipairs(rows) do one.row.indent = min(one.row.indent, 6) end
        return F.window{ title = _("Folders above"), blocks = function() return rows end, parent = manager and nil }
    end)
    F.listing(FileManager, "showSelectedFilesList", "ui/widget/booklist", function(manager)
        return { height = 137,
            head = function(menu)
                return { title = _("Selected files"), sub = count(manager.selected_files), right = { closeButton(menu) } }
            end,
            row = function(item, menu)
                return { icon = "file", label = base(item.filepath), sub = F.place(folderOf(item.filepath)), sub_left = true,
                    run = function() menu:onMenuSelect(item) end }
            end }
    end)

    local Converter = require("apps/filemanager/filemanagerconverter")
    F.opening(Converter, "showConvertButtons", function(spec, _self, file)
        local button = spec.buttons[1][1]
        local convert = button.callback
        button.callback = function() return with("converting", file, convert) end
        return F.buttons(spec, { title = _("Convert to"), sub = base(file), map = { [_("HTML")] = { icon = "file" } } })
    end)

    local ReaderUI = require("apps/reader/readerui")
    wrap(ReaderUI, "showReader", function(native) return function(self, file, ...)
        F.ctx.reading = file
        return native(self, file, ...)
    end end)

    local BookInfo = require("apps/filemanager/filemanagerbookinfo")
    F.opening(BookInfo, "showNotebookFileDialog", function(spec)
        return F.buttons(spec, { title = _("Notebook file"), blocks = named(base(spec.title), F.place(folderOf(spec.title))), map = {
            [_("Choose")] = { icon = "file", chevron = true, label = _("Choose another file…"), rank = 1 },
            [_("Create")] = { icon = "plus", rank = 2 }, [_("View")] = { icon = "book-action-book", rank = 3 },
            [_("Edit")] = { icon = ink("pen"), rank = 4 }, [_("Use default")] = { icon = "book-action-folder", rank = 5 },
            [_("Use local")] = { icon = "book-action-folder", rank = 6 }, [_("Set as default")] = { icon = "book-action-check", rank = 7 },
            [_("Reset default")] = { icon = ink("refresh"), rank = 8 } } })
    end)
    -- Set custom on a book's cover: the images of a folder, each seen before it is used.
    F.opening(BookInfo, "setCustomCover", function(spec, _info, file)
        local folder = folderOf(file)
        local chooser = { fern_kind = "image", path = isFolder(folder) and folder or homeFolder() }
        for key, value in pairs(spec) do chooser[key] = value end
        return require("ui/widget/pathchooser"):new(chooser)
    end, "ui/widget/pathchooser")
end

local function installSearch()
    local FileSearcher = require("apps/filemanager/filemanagerfilesearcher")
    F.listing(FileSearcher, "onShowSearchResults", "ui/widget/booklist", F.searchView)
    local message = FileSearcher.showSearchResultsMessage
    function FileSearcher:showSearchResultsMessage(...)
        return with("searcher", self, message, self, ...)
    end
    F.opening(FileSearcher, "onMenuHold", function(spec, menu, item)
        local browser = package.loaded.fern_library_browser
        return browser and browser.showAsSheet(menu, item, spec)
    end)
    F.opening(FileSearcher, "showSelectModeDialog", function(spec, searcher)
        return F.buttons(spec, { title = count(searcher.selected_files), map = {
            [_("Select all")] = { icon = ink("list-checks"), rank = 1 }, [_("Deselect all")] = { icon = ink("box"), rank = 2 },
            [_("Select in file browser")] = { icon = "book-action-folder", rank = 3 },
            [_("Exit select mode")] = { icon = "x", rank = 4 } } })
    end)
end

-- ── Plugins ─────────────────────────────────────────────────────────────
function F.installArchive(Viewer)
    if Viewer._fern_files then return end
    Viewer._fern_files = true
    for _i, method in ipairs{ "extractFile", "extractAll" } do
        local native = Viewer[method]
        Viewer[method] = function(self, ...)
            local arc, at = self.arc, { done = 0, failed = 0 }
            local own, write = rawget(arc, "extractToPath"), arc.extractToPath
            arc.extractToPath = function(reader, key, target)
                local ok, err = write(reader, key, target)
                local wrote = ok and lfs.attributes(target, "mode") == "file"
                at[wrote and "done" or "failed"] = at[wrote and "done" or "failed"] + 1
                return ok, err
            end
            local result = { pcall(with, "extracted", at, native, self, ...) }
            arc.extractToPath = own
            if not result[1] then error(result[2], 0) end
            return unpack(result, 2, table.maxn(result))
        end
    end
    F.listing(Viewer, "openFile", "ui/widget/booklist", function(viewer, file)
        local inner = ""
        return { height = ROW,
            head = function(menu)
                return { title = base(file), sub = inner ~= "" and (inner:gsub("/$", ""):gsub("/", " › ")) or F.place(folderOf(file)),
                    right = { { id = "more", icon = "book-action-more", run = function() viewer:showMenu() end }, closeButton(menu) } }
            end,
            row = function(item, menu)
                local up = not item.is_file and item.text:find("../", 1, true)
                local function run()
                    if not item.is_file then inner = item.path == "/" and "" or item.path end
                    menu:onMenuSelect(item)
                end
                if up then
                    local parent = item.path:gsub("/$", "")
                    return { icon = "arrow-up", label = T(_("Up to %1"), parent ~= "" and base(parent) or base(file)), run = run }
                elseif item.is_file then
                    return { icon = "file", label = item.text, value = item.mandatory, run = run }
                end
                local text = item.mandatory or ""
                local folders, files = tonumber(text:match("(%d+) \u{F114}")), tonumber(text:match("(%d+) \u{F016}"))
                local parts = {}
                if folders and folders > 0 then parts[1] = T(N_("1 folder", "%1 folders", folders), folders) end
                if files and files > 0 then parts[#parts + 1] = T(N_("1 file", "%1 files", files), files) end
                return { icon = "book-action-folder", label = (item.text:gsub("/$", "")), value = table.concat(parts, " · "),
                    chevron = true, run = run }
            end,
            empty = function(menu)
                if #menu.item_table == 0 then
                    return { icon = "file", title = _("No files in this archive"), text = _("It is empty, or it cannot be read.") }
                end
            end }
    end)
    F.opening(Viewer, "showMenu", function(spec)
        return F.buttons(spec, { title = _("Archive"), map = { [_("Extract all files")] = { icon = "book-action-download", chevron = true } } })
    end)
    local function extract(title, one, note)
        return function(spec, viewer, path)
            local again = spec.buttons[1][1]
            local choose = again.callback
            again.callback = function()
                -- Leaving the folder list without choosing comes back here.
                F.ctx.cancelled = function()
                    if one then viewer:showFileDialog(path) else viewer:extractAllDialog() end
                end
                choose()
                F.ctx.cancelled = nil
            end
            return F.buttons(spec, { title = title, cancel = not one,
                blocks = named(one and base(path) or base(viewer.booklist and viewer.booklist.title or "")),
                map = { [_("Choose folder")] = { icon = "book-action-folder", chevron = true,
                    label = T(_("Extract to %1"), F.place(viewer.extract_dir)) },
                    [_("View")] = { action = "other" }, [_("Extract")] = { action = "primary" } },
                after = { { text = note, size = 34, fg = "muted" } } })
        end
    end
    F.opening(Viewer, "showFileDialog", extract(_("Extract this file?"), true, _("A file with the same name is overwritten.")))
    F.opening(Viewer, "extractAllDialog", extract(_("Extract all files?"), false, _("Files with the same name are overwritten.")))
end

function F.installEditor(Editor)
    if Editor._fern_files then return end
    Editor._fern_files = true
    local newFile = Editor.newFile
    function Editor:newFile(...) return with("new_file", true, newFile, self, ...) end
    F.opening(Editor, "showMenu", function(spec)
        local map = {}
        for _r, row in ipairs(spec.buttons) do
            local on = row[1].enabled_func and not row[1].enabled_func()
            map[row[1].text] = { selected = on, icon = not on and ink("phone") or nil }
        end
        return F.buttons(spec, { title = _("Screen direction"), map = map })
    end)
end

-- ── Folder defaults ─────────────────────────────────────────────────────
-- The settings a folder gives to the books in it are one Lua text. Stock's
-- full-screen field keeps it, with its keyboard, Reset, Save, Find and Go to
-- line; the bars above and below the text are Fern's.
local function editorHead(win, title, sub, keys)
    return Screen:getWidth(), drawHead(win, { title = title, sub = sub, right = {
        { id = "find", icon = ink("search"), run = function() keys.find.callback() end },
        { id = "close", icon = "x", run = function() keys.close.callback() end } } })
end

local function editorFoot(win, keys)
    local w, y = Screen:getWidth(), 3
    win:rect(0, 0, w, 3, "line")
    local icons = { { "keyboard", "keyboard" }, { "top", "arrow-up-to-line" }, { "up", "chevron-up" }, { "down", "chevron-down" },
        { "bottom", "arrow-down-to-line" } }
    local right, widest = w - 29, floor((w - 58 - #icons * 88 - 152) / 2)
    for _i, one in ipairs{ { "save", true }, { "reset" } } do
        local key, main = keys[one[1]], one[2]
        local text, active = key.text, key.enabled
        local filled = main and active
        local bw = min(widest, win:textWidth(text, 35) + 100)
        right = right - bw
        win:rect(right, y + 14, bw, 92, filled and "fill" or active and "edge" or "rule", 18, not filled and 3 or nil)
        local box = label(win, text, 35, bw - 40, { bold = main, align = "center", bg = filled and "fill" or "paper",
            fg = filled and "white" or active and "ink" or "disabled" })
        put(win, box, right + floor((bw - box:getSize().w) / 2), y + 14, 92)
        win:target(one[1], right, y, bw, FOOT - 3, key.callback, active)
        right = right - 16
    end
    local x = 16
    for i, one in ipairs(icons) do
        local key = keys[one[1]]
        win:icon(one[2], 48, x + 20, y + 37, key.enabled and "ink" or "disabled")
        win:target(one[1], x, y, 88, FOOT - 3, key.callback, key.enabled)
        x = x + 88
        if i == 1 then
            local number = keys.go.text:match("%d+") or "1"
            local text = T(_("Line %1"), number)
            local room = right - x - (#icons - 1) * 88 - 8
            if win:textWidth(text, 35) + 48 > room then text = number end
            local lw = min(room, win:textWidth(text, 35) + 48)
            win:rect(x + 4, y + 21, lw - 8, 78, "edge", 18, 3)
            local box = label(win, text, 35, lw - 28, { align = "center" })
            put(win, box, x + floor((lw - box:getSize().w) / 2), y + 21, 78)
            win:target("go", x, y, lw, FOOT - 3, keys.go.callback)
            x = x + lw
        end
    end
    return w, FOOT
end

-- The buttons stock made for its own bar, by id, as it changes them later.
local function editorKeys(rows, changed)
    local keys = {}
    for _r, row in ipairs(rows) do
        for _b, button in ipairs(row) do
            local key = { text = button.text, enabled = button.enabled ~= false, callback = button.callback, width = 0,
                refresh = changed, onUnfocus = function() end }
            function key.enable(self) self.enabled = true changed() end
            function key.disable(self) self.enabled = false changed() end
            function key.setText(self, text) self.text = text changed() end
            keys[button.id or button.text == _("Find") and "find" or #keys + 1] = key
        end
    end
    return keys
end

local function editor(spec, title, sub)
    local InputDialog = require("ui/widget/inputdialog")
    local Wrap = require("ui/widget/container/widgetcontainer")
    local bars = { ["ui/widget/titlebar"] = true, ["ui/widget/buttontable"] = true }
    local own = {}
    for key, value in pairs(spec) do own[key] = value end
    own.title = title
    function own.init(self)
        local keys, foot = {}, nil
        bars["ui/widget/titlebar"] = function()
            local head = W._row(function(win) return editorHead(win, title, sub, keys) end, self)
            self._fern_paper = head:color("paper")
            return Wrap:new{ head, getHeight = function() return head.dimen.h end }
        end
        bars["ui/widget/buttontable"] = function(options)
            for id, key in pairs(editorKeys(options.buttons, function() if foot then foot:refresh() end end)) do keys[id] = key end
            foot = W._row(function(win) return editorFoot(win, keys) end, self)
            return Wrap:new{ foot, getButtonById = function(_s, id) return keys[id] end }
        end
        local before = {}
        for path, make in pairs(bars) do
            local class = require(path)
            local new = class.new
            before[class] = rawget(class, "new") or false
            class.new = function(base_class, options, ...)
                if options and options.show_parent == self then return make(options) end
                return new(base_class, options, ...)
            end
        end
        local ok, err = pcall(InputDialog.init, self)
        for class, new in pairs(before) do class.new = new or nil end
        if not ok then error(err, 0) end
        self.dialog_frame.background = self._fern_paper
        -- The text is drawn on white, so its whole frame is white, drawn new at each change.
        local text = self._input_widget
        local draw = text.initTextBox
        local function white() if text._frame_textwidget then text._frame_textwidget.background = require("ffi/blitbuffer").COLOR_WHITE end end
        if draw then function text.initTextBox(...) draw(...) white() end end
        white()
    end
    function own.onShow(self, ...)
        F.ctx.folder_defaults = self
        return InputDialog.onShow(self, ...)
    end
    function own.onCloseWidget(self, ...)
        F.ctx.folder_defaults = nil
        return InputDialog.onCloseWidget(self, ...)
    end
    -- Stock lays its editor out again only when the editor itself turned the screen.
    function own.onSetDimensions(self)
        if self.screen_width ~= Screen:getWidth() then self:reinit() end
    end
    return InputDialog:new(own)
end

function F.installFolderDefaults(Tweak)
    if Tweak._fern_files then return end
    Tweak._fern_files = true
    -- Stock calls this after it wrote the file, and has no such method: Save
    -- ended in an error, with nothing said and Close still asking. The file is
    -- read again for each new book, so there is nothing to load.
    Tweak.loadDefaults = Tweak.loadDefaults or function() end
    F.opening(Tweak, "editDirectoryDefaults", function(spec)
        return editor(spec, _("Folder defaults"), base(Tweak.settings_file))
    end, "ui/widget/inputdialog")
    F.rule("choice", "You have unsaved changes.", function(spec)
        if not F.ctx.folder_defaults then return end
        return F.window{ title = _("Save your changes?"), blocks = function() return named(_("The folder defaults have changes that are not saved.")) end,
            actions = { cancelAction(spec.cancel_callback), { label = _("Discard"), run = spec.choice1_callback, id = "discard" },
                W.primary(_("Save"), spec.choice2_callback) } }
    end)
    local function unsaved(line) return function(spec, reason)
        return F.notice(spec, { title = _("Not saved"), warning = true, blocks = named(line or reason, _("Your text stays in the editor.")) })
    end end
    F.rule("info", "Defaults invalid: %1", unsaved())
    F.rule("info", "Defaults empty", unsaved(_("The text is empty.")))
    F.rule("info", "Missing defaults file", unsaved(_("The file cannot be written.")))
end

function F.install()
    if F.installed then return F end
    F.installed = true
    local ok_patch, userpatch = pcall(require, "userpatch")
    for _i, step in ipairs{ F.installRules, installWindows, installFields, F.installChooser, F.installArrange,
        installShortcuts, installManager, installSearch } do
        local ok, err = pcall(step)
        if not ok then logger.warn("Fern files: a part keeps the stock windows:", err) end
    end
    if ok_patch and userpatch.registerPatchPluginFunc then
        userpatch.registerPatchPluginFunc("archiveviewer", F.installArchive)
        userpatch.registerPatchPluginFunc("texteditor", F.installEditor)
        userpatch.registerPatchPluginFunc("docsettingtweak", F.installFolderDefaults)
    end
    return F
end

package.loaded.fern_file_actions = F
return F
