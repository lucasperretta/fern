--[[
Reading statistics, and the page and sheet parts its neighbors share.

Part 1 (Parts): pages, sheets, rows, tabs, figures, stars and book cards, all
drawn on FernWindow's canvas. 2-fern-book-info.lua, 2-fern-reading-lookup.lua
and FernVocabulary.lua use them from here.

Part 2 (Statistics): Reading statistics for this book and all books, its lists,
Calendar view with its days, and the numbers behind them. The figures come from
the statistics plugin, and every count by day from one query here, so all pages
mean the same day. Only the plugin's own reset questions write to its database.

2-fern-book-info.lua loads this file and calls M.install(plugin).
]]
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local BD = require("ui/bidi")
local Device = require("device")
local Geom = require("ui/geometry")
local Input = require("ui/widget/container/inputcontainer")
local UI = require("ui/uimanager")
local datetime = require("datetime")
local util = require("util")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template
local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local M = {}

-- ── 1. Parts ────────────────────────────────────────────────────────────
local P = {}
M.parts = P

function P.landscape() return Screen:getWidth() > Screen:getHeight() end

local ink = dir .. "kobo-menu-icons/ink/"
P.ink = ink
local mdlight = "resources/icons/mdlight/"
local icons = { flag = dir .. "fern-shelf-icons/flag.svg", ["next"] = dir .. "kobo-popup-icons/arrow-right.svg", ["chevron"] = mdlight .. "chevron.right.svg", ["star-empty"] = mdlight .. "star.empty.svg",
    ["star-full"] = mdlight .. "star.full.svg" }
-- The calendar has no matching file.
local lines = {}
function lines.calendar(c, x, y, u, tone)
    c:rect(x + 3 * u, y + 4 * u, floor(18 * u), floor(17 * u), tone, floor(2 * u), 3)
    c:rect(x + 3 * u, y + 9 * u, floor(18 * u), 3, tone)
    for _i, hook in ipairs({ 8, 16 }) do c:rect(x + hook * u - 1, y + 2 * u, 3, floor(4 * u), tone) end
end
function P.icon(c, name, size, x, y, tone)
    if lines[name] then return lines[name](c, x, y, size / 24, tone or "accent") end
    c:icon(icons[name] or (name:find("/") and name) or ink .. name .. ".svg", size, x, y, tone or "accent")
end

-- A box of at most `lines` lines, and whether its end was cut (it gets an ellipsis).
function P.text(c, text, size, width, lines, opts)
    text = tostring(text == nil and "" or text)
    local box = c:box(text, size, width, opts)
    if not lines or box:getAllLineCount() <= lines then return box, false end
    box:free()
    local chars = util.splitToChars(text)
    local low, high = 0, min(#chars, lines * floor(width / (size * 0.2)))
    while low < high do
        local middle = floor((low + high + 1) / 2)
        local try = c:box(table.concat(chars, "", 1, middle) .. "…", size, width, opts)
        if try:getAllLineCount() <= lines then low = middle else high = middle - 1 end
        try:free()
    end
    return c:box(table.concat(chars, "", 1, low):gsub("%s+$", "") .. "…", size, width, opts), true
end

-- A window UIManager can show, cover with a stock window, close and show again.
-- The canvas inside is modal for its own touches and keys; the shell is not, so
-- a stock text field or list opened from it lands on top.
local Shell = Input:extend{}

function Shell:open()
    if self.canvas then self.spec.start = self.canvas.page end -- shown again: the same page of it
    local c = self.make(self)
    self.canvas, c.owner = c, self
    c.close = function(canvas, reason)
        if not canvas.closed then
            canvas.reason = reason
            UI:close(self)
        end
        return true
    end
    -- The Back key goes back; × and a tap outside leave for the page.
    if c.key_events and c.key_events.Back then
        c.key_events.Back.event = "KeyBack"
        c.onKeyBack = function()
            if self.spec.back then self.spec.back() else c:onBack() end
            return true
        end
    end
    self.dimen = c.dimen
    return self
end
function Shell:onShow()
    if self.canvas.closed then self:open() end
    if self.on_show then self.on_show(self) end
end
function Shell:handleEvent(event)
    local name = event.handler
    if name == "onShow" or name == "onCloseWidget" then return self[name](self) end
    if name == "onGesture" and event.args[1] then
        local ges = event.args[1].ges
        if ges == "swipe" or ges == "multiswipe" then return self:swipe(event.args[1]) end
    end
    return self.canvas:handleEvent(event)
end
function Shell:swipe(ev)
    local c = self.canvas
    if ev.ges == "multiswipe" then return c:onBack() end
    local way = BD.flipDirectionIfMirroredUILayout and BD.flipDirectionIfMirroredUILayout(ev.direction) or ev.direction
    if way == "west" or way == "east" then
        local id = way == "west" and "next" or "prev"
        if c:control(id) then c:activate(id) end
    elseif way == "south" then
        return c:onBack()
    elseif way ~= "north" then
        return false -- a long diagonal swipe takes a screenshot
    end
    return true
end
function Shell:paintTo(bb, x, y)
    self.canvas:paintTo(bb, x, y)
    self.dimen = self.canvas.dimen
end
function Shell:refresh() self.canvas:refresh(); self.dimen = self.canvas.dimen end
function Shell:close() return self.canvas:close("close") end
function Shell:onCloseWidget() self.canvas:onCloseWidget() end
function Shell:onSetDimensions() self:refresh() end
function Shell:onScreenResize() self:refresh() end
function Shell:free() self.canvas:free() end

local function shell(make, spec)
    local s = Shell:new{ make = make, spec = spec, covers_fullscreen = spec.full, on_show = spec.on_show, name = spec.name }
    return s:open()
end

-- The header row: ← or a leading icon, the title with its small line, then icons and ×.
local function header(c, x, y, w, s, m)
    local left, right = x + m.left, x + w - m.right
    local back = s.back or s.left
    local close = s.close ~= false
    if back then left = x + 14 + 96 + 6 end
    if close then right = right - 96 end
    if s.mark then left = left + 72 end
    for _i, _icon in ipairs(s.icons or {}) do right = right - 96 end
    local mark = s.onTitle and 48 or 0
    local title, cut = P.text(c, s.title, 54, right - left - mark - 12, 2, { serif = true })
    local sub, sub_cut
    if s.sub and s.sub ~= "" then sub, sub_cut = P.text(c, s.sub, 31, right - left - 12, 1, { fg = "muted" }) end
    local th = title:getSize().h + (sub and sub:getSize().h + 2 or 0)
    local h = max(m.head, th + 28)
    local ty = y + floor((h - th) / 2)
    c:place(title, left, ty)
    if sub then c:place(sub, left, ty + title:getSize().h + 2) end
    if s.onTitle then
        local tw = title:getAllLineCount() == 1 and P.boldWidth(c, s.title, 54) or title:getSize().w
        local cx, cy = left + min(tw + 16, right - left - 40), ty + title:getSize().h / 2 - 6
        for i = 0, 12 do -- a small ⌄; the icon folders have none
            c:rect(cx + i, cy + i, 4, 4, "muted")
            c:rect(cx + 24 - i, cy + i, 4, 4, "muted")
        end
        c:target("title", left, y, right - left, h, s.onTitle)
    elseif cut or sub_cut then
        c:target("title", left, y, right - left, h, function() P.read(_("Full text"), P.join(s.title, s.sub)) end)
    end
    if back then
        P.icon(c, s.back and "back" or s.left.icon, 48, x + 14 + 24, y + (h - 48) / 2, "ink")
        c:target("back", x + 14, y + (h - 96) / 2, 96, 96, s.back or s.left.run)
    end
    if s.mark then P.icon(c, s.mark, 48, left - 72, y + (h - 48) / 2) end
    local ix = right
    for i, icon in ipairs(s.icons or {}) do
        P.icon(c, icon.icon, 48, ix + 24, y + (h - 48) / 2, "ink")
        c:target(icon.id or "icon" .. i, ix, y + (h - 96) / 2, 96, 96, icon.run)
        ix = ix + 96
    end
    if close then
        c:icon("x", 48, ix + 24, y + (h - 48) / 2, "ink")
        c:target("close", ix, y + (h - 96) / 2, 96, 96, function() c:onBack() end)
    end
    c:rect(x, y + h - 3, w, 3, "line")
    return h
end

P.header = header

function P.boldWidth(c, text, size)
    local box = c:box(text, size, 4000, { serif = true })
    local width = box.getLineWidths and box:getLineWidths()[1] or c:textWidth(text, size) * 1.12
    box:free()
    return floor(width)
end

-- A dialog-sized sheet. spec: title, sub, back, icons, close, width, wide
-- (landscape width), actions, near (a box on the page to stay clear of),
-- build(c, x, y, w, room, edge) returns its height; edge = {x, w} is the full
-- inner width.
function P.sheet(spec)
    local function width() return P.landscape() and spec.wide or spec.width end
    local opened = Screen:getWidth()
    return shell(function()
        local c = W.frame{ width = width(), actions = spec.actions, onClose = spec.onClose,
            buildBody = function(c, _x, y, _inner, m, room)
                local w = min(width() or m.width, Screen:getWidth() - 64)
                local h = spec.title and header(c, m.edge, y, w - 2 * m.edge, spec, { left = 30, right = 14, head = 134 }) or 0
                local x = m.edge + m.inset
                return h + spec.build(c, x, y + h, w - 2 * x, room - h, { x = m.edge, w = w - 2 * m.edge })
            end }
        if spec.cancel ~= nil then c.cancel = spec.cancel end
        local layout = c.layout
        c.layout = function(self)
            self.spec.width = width() -- the screen can turn while the sheet is open
            layout(self)
            local d, box, sh = self.dimen, spec.near, Screen:getHeight()
            if box and Screen:getWidth() == opened then -- once it turned, the box is somewhere else
                if box.y + box.h + 16 + d.h <= sh - 20 then d.y = box.y + box.h + 16
                elseif box.y - 16 - d.h >= 20 then d.y = box.y - 16 - d.h end
            end
        end
        if spec.near then c:layout() end
        return c
    end, spec)
end

-- A full page. build(c, x, y, w, room) draws the body and may set c.pages;
-- footer(c, x, y, w, h) replaces the pager.
local FOOT = 124
P.foot = FOOT
function P.page(spec)
    spec.full = true
    return shell(function()
        local c = W._row(function(c)
            if not c.spec then return 1, 1 end
            local sw, sh = Screen:getWidth(), Screen:getHeight()
            c:rect(0, 0, sw, sh, "paper")
            local y = header(c, 0, 0, sw, spec, { left = 44, right = 16, head = 140 })
            local fixed = spec.footer and FOOT or 0
            c.pages = 1
            spec.build(c, 44, y, sw - 88, sh - y - fixed)
            if spec.footer or c.pages > 1 then
                c:rect(0, sh - FOOT, sw, 3, "line")
                if spec.footer then spec.footer(c, 44, sh - FOOT + 3, sw - 88, FOOT - 3)
                else P.pager(c, 44, sh - FOOT + 14, sw - 88) end
            end
            return sw, sh
        end)
        c.spec, c.modal, c.page = { onClose = spec.onClose }, true, spec.start or 1
        if spec.cancel then c.cancel = spec.cancel end
        c:init()
        return c
    end, spec)
end

-- ← label →, with "1 / 2" unless the caller names the middle and its own turns.
function P.pager(c, x, y, w, label, prev, next_)
    label = label or c.page .. " / " .. c.pages
    local lw = max(110, c:textWidth(label, 33) + 16)
    local middle = x + floor(w / 2)
    local text = c:box(label, 33, lw, { align = "center", fg = "muted" })
    c:place(text, middle - lw / 2, y + (96 - text:getSize().h) / 2)
    local function turn(delta)
        return { run = function() c.page = c.page + delta; c:refresh() end,
            on = c.page + delta >= 1 and c.page + delta <= (c.pages or 1) }
    end
    for i, step in ipairs({ prev or turn(-1), next_ or turn(1) }) do
        local px = i == 1 and middle - lw / 2 - 100 or middle + lw / 2 + 4
        local mark = c:box(i == 1 and "←" or "→", 46, 96, { align = "center", fg = step.on and "ink" or "disabled" })
        c:place(mark, px, y + (96 - mark:getSize().h) / 2)
        c:target(i == 1 and "prev" or "next", px, y, 96, 96, step.run, step.on)
    end
end

-- One choice of several, side by side.
function P.tabs(c, x, y, w, list, current, pick)
    local each = floor(w / #list)
    local h, boxes = 90, {}
    for i, tab in ipairs(list) do
        boxes[i] = P.text(c, tab.label, #list > 3 and 30 or 34, each - 28, 2, { align = "center", bold = i == current,
            fg = i == current and "white" or tab.enabled == false and "disabled" or "ink", bg = i == current and "fill" or "paper" })
        h = max(h, boxes[i]:getSize().h + 22)
    end
    for i, tab in ipairs(list) do
        local left, wide = x + (i - 1) * each, i == #list and w - (i - 1) * each or each
        if i == current then
            c:rect(left, y, wide, h, "fill", (i == 1 or i == #list) and 18 or 0)
            if i > 1 and i == #list then c:rect(left, y, 20, h, "fill") end
            if i == 1 and #list > 1 then c:rect(left + wide - 20, y, 20, h, "fill") end
        elseif i > 1 and i - 1 ~= current then
            c:rect(left, y + 3, 3, h - 6, "rule")
        end
        c:place(boxes[i], left + 14, y + (h - boxes[i]:getSize().h) / 2)
        c:target("tab" .. i, left, y, wide, h, function() if i ~= current then pick(i) end end, tab.enabled)
    end
    c:rect(x, y, w, h, "edge", 18, 3)
    return h
end

-- An outlined or filled button. Returns its height.
function P.button(c, id, x, y, w, label, run, opts)
    opts = opts or {}
    local on = opts.enabled ~= false
    local filled = opts.main and on
    local icon = opts.icon and 60 or 0
    local tw = opts.icon and P.boldTextWidth(c, label, opts.main) or w
    local box = P.text(c, label, 38, min(tw, w - 36 - icon), 2, { bold = opts.main, bg = filled and "fill" or "paper",
        fg = filled and "white" or on and "ink" or "disabled", align = icon == 0 and "center" or "left" })
    local h = max(96, box:getSize().h + 28)
    if filled then c:rect(x, y, w, h, "fill", 18) else c:rect(x, y, w, h, on and "edge" or "rule", 18, 3) end
    local left = x + 18
    if opts.icon then
        left = x + max(18, floor((w - min(tw, w - 36 - icon) - icon) / 2))
        c:icon(ink .. opts.icon .. ".svg", 44, left, y + (h - 44) / 2, filled and "paper" or on and "ink" or "disabled")
        left = left + icon
    end
    c:place(box, left, y + (h - box:getSize().h) / 2)
    c:target(id, x, y, w, h, run, on)
    return h
end
function P.boldTextWidth(c, text, bold)
    return floor(c:textWidth(text, 38) * (bold and 1.08 or 1)) + 4
end

-- Three figures side by side, value above its label: a block for P.rows.
function P.figures(c, w, list)
    local each, h, boxes = floor(w / #list), 0, {}
    local size = 46
    for _i, f in ipairs(list) do
        while size > 28 and P.boldWidth(c, f.value, size) + 8 > each - 24 - (f.run and 76 or 0) do size = size - 4 end
    end
    for i, f in ipairs(list) do
        local value = P.text(c, f.value, size, each - 24, 2, { serif = true, align = "center" })
        local label = P.text(c, f.label, 31, each - 24, 3, { align = "center", fg = "muted" })
        boxes[i] = { value, label }
        h = max(h, value:getSize().h + label:getSize().h + 4)
    end
    return h + 48, function(x, y)
        for i, f in ipairs(list) do
            local left = x + (i - 1) * each
            local value, label = boxes[i][1], boxes[i][2]
            c:place(value, left + 12, y + 24)
            c:place(label, left + 12, y + 28 + value:getSize().h)
            if i > 1 then c:rect(left, y + 24, 3, h, "rule") end
            if f.run then
                local vw = P.boldWidth(c, f.value, size)
                P.icon(c, "info", 32, left + min(each - 40, floor((each + vw) / 2) + 8), y + 24 + (value:getSize().h - 32) / 2, "muted")
                c:target("figure" .. i, left, y, each, h + 48, f.run)
            end
        end
        c:rect(x, y + h + 45, w, 3, "rule")
    end
end

-- Five stars; the chosen star again clears the rating.
function P.stars(c, x, y, rating, pick, gap)
    for i = 1, 5 do
        local left = x + (i - 1) * (96 + (gap or 6))
        P.icon(c, i <= (rating or 0) and "star-full" or "star-empty", 72, left + 12, y + 12, "accent")
        c:target("star" .. i, left, y, 96, 96, function() pick(i == rating and 0 or i) end)
    end
    return 96
end

local fit_cover
function P.cover(c, image, x, y, w, h)
    if not image then
        c:rect(x, y, w, h, "tint", 6)
        c:rect(x, y, w, h, "edge", 6, 3)
        local size = floor(min(w, h) * 0.5)
        P.icon(c, "book", size, x + (w - size) / 2, y + (h - size) / 2)
        return
    end
    if fit_cover == nil then
        local ok, fit = pcall(dofile, dir .. "FernHardcoverCover.lua")
        fit_cover = ok and type(fit) == "function" and fit or false
    end
    local widget = fit_cover and fit_cover(image, w, h)
    if not widget then
        local iw, ih = image:getWidth(), image:getHeight()
        local scale = min(w / iw, h / ih)
        widget = require("ui/widget/imagewidget"):new{ image = image, image_disposable = false,
            width = floor(iw * scale), height = floor(ih * scale) }
    end
    c:place(widget, x, y)
end

-- The book: cover, its whole title, author, then whatever `more` draws beside the cover.
-- Returns its height and the function that draws it.
function P.card(c, w, book, more, cover_w)
    cover_w = cover_w or 200
    local cover_h = floor(cover_w * 1.5)
    local wide = w - cover_w - 52
    local title
    for _i, size in ipairs({ 46, 40, 34, 29 }) do -- a long title gets smaller before it gets taller than the cover
        if title then title:free() end
        title = c:box(book.title, size, wide, { serif = true })
        if title:getSize().h <= cover_h * 0.6 then break end
    end
    local author = book.author and P.text(c, book.author, 38, wide, 2, { fg = "muted" })
    local line = book.line and P.text(c, book.line, 31, wide, 1, { fg = "muted" })
    local th = title:getSize().h + (author and author:getSize().h + 4 or 0) + (line and line:getSize().h + 4 or 0)
    local extra = more and more.h or 0
    local h = max(cover_h, th + extra)
    return h + 60, function(x, y)
        P.cover(c, book.cover, x + 8, y + 30 + floor((h - cover_h) / 2), cover_w, cover_h)
        local left, ty = x + 8 + cover_w + 36, y + 30 + floor((h - th - extra) / 2)
        c:place(title, left, ty)
        ty = ty + title:getSize().h + 4
        if author then c:place(author, left, ty); ty = ty + author:getSize().h + 4 end
        if line then c:place(line, left, ty); ty = ty + line:getSize().h end
        if more then more.draw(left, ty, wide) end
    end
end

function P.progress(c, x, y, w, share)
    c:rect(x, y, w, 26, "edge", 13, 3)
    local filled = floor((w - 12) * max(0, min(1, share)))
    if filled >= 14 then c:rect(x + 6, y + 6, filled, 14, "accent", 7) end
end

-- One row. Returns its height and the function that draws it at x, y. A text
-- that is cut can be read in full: by a tap, or by a hold when the tap does
-- something else.
-- row: text, sub, value, icon, cover (an image, or a function that gets it once the row
-- is drawn), end_icon, chevron, checked, enabled, run, hold, lines, sub_lines, size, tall
-- (its least height); or block(c, w), a drawing of its own.
function P.measure(c, w, row)
    if row.block then return row.block(c, w) end
    local tone = row.enabled == false and "disabled" or "ink"
    local left, right = 8, 8
    if row.icon then left = left + 46 + 26 end
    if row.cover ~= nil then left = left + 72 + 26 end
    local bg = row.checked
    if row.chevron or row.checked or row.end_icon then right = right + 34 + 22 end
    if row.end_icon then right = right + 10 end
    local value, vw, value_cut = nil, 0, nil
    if row.value ~= nil and tostring(row.value) ~= "" then
        vw = min(c:textWidth(tostring(row.value), 33) + 8, floor(w * 0.46))
        value, value_cut = P.text(c, row.value, 33, vw, row.value_lines or 2, { align = "right", fg = row.enabled == false and "disabled" or "muted",
            bg = bg and "tint" })
        right = right + vw + 22
    end
    local wide = w - left - right
    local text, text_cut = P.text(c, row.text, row.size or 38, wide, row.lines or 2, { fg = tone, bg = bg and "tint" })
    local sub, sub_cut
    if row.sub and row.sub ~= "" then
        sub, sub_cut = P.text(c, row.sub, 31, wide, row.sub_lines or 1, { fg = row.enabled == false and "disabled" or "muted", bg = bg and "tint" })
    end
    local run, hold = row.run, row.hold
    if text_cut or sub_cut or value_cut then
        local function read()
            if text_cut or sub_cut then P.read(_("Full text"), P.join(row.text, row.sub, row.value)) else P.read(row.text, row.value) end
        end
        if not run then run = read elseif not hold or hold == run then hold = read end
    end
    local th = text:getSize().h + (sub and sub:getSize().h + 2 or 0)
    local h = max(row.tall or 106, th + 28, value and value:getSize().h + 28 or 0, row.cover ~= nil and 132 or 0)
    return h, function(x, y, id, last)
        if row.checked then c:rect(x - 20, y, w + 40, h, "tint") end
        if row.icon then P.icon(c, row.icon, 46, x + 8, y + (h - 46) / 2, row.enabled == false and "disabled" or "accent") end
        if row.cover ~= nil then
            local cover = row.cover
            if type(cover) == "function" then cover = cover() end
            P.cover(c, cover or nil, x + 8, y + (row.tall and floor((h - 108) / 2) or 12), 72, 108)
        end
        local ty = y + floor((h - th) / 2)
        c:place(text, x + left, ty)
        if sub then c:place(sub, x + left, ty + text:getSize().h + 2) end
        if value then c:place(value, x + w - right + 22, y + (h - value:getSize().h) / 2) end
        if row.checked then P.icon(c, "check", 40, x + w - 50, y + (h - 40) / 2)
        elseif row.end_icon then P.icon(c, row.end_icon, 40, x + w - 52, y + (h - 40) / 2, "muted")
        elseif row.chevron then P.icon(c, "chevron", 34, x + w - 42, y + (h - 34) / 2, "muted") end
        if not last then c:rect(x, y + h - 3, w, 3, "rule") end
        if run or hold then
            c:target(row.id or id, x - 20, y, w + 40, h, run or function() end, row.enabled, hold)
        end
    end
end

-- More rows than this get one height, so that only those on the page are built.
local LONG = 40
local function long(c, x, y, w, room, rows, columns, foot)
    local lines, subs, cover = columns > 1 and 2 or 1, 0, false
    for _i, row in ipairs(rows) do
        if row.block or row.fresh or row.beside then return end
        if #tostring(row.text) > 34 then lines = 2 end
        if row.sub and row.sub ~= "" then subs = max(subs, row.sub_lines or 1) end
        cover = cover or row.cover ~= nil
    end
    local function high(size, count)
        local box = c:box(("M\n"):rep(count - 1) .. "M", size, 200)
        local h = box:getSize().h
        box:free()
        return h
    end
    local tall = max(106, cover and 132 or 0, high(38, lines) + (subs > 0 and high(31, subs) + 2 or 0) + 28)
    return P.list(c, x, y, w, room, #rows, function(i) return rows[i] end, foot, { columns = columns, tall = tall, lines = lines })
end

-- Rows over as many pages as they need. columns: how many side by side.
function P.rows(c, x, y, w, room, rows, columns, foot)
    columns = columns or 1
    local listed = #rows > LONG and long(c, x, y, w, room, rows, columns, foot)
    if listed then return listed end
    local gap = 56
    local each = floor((w - (columns - 1) * gap) / columns)
    local drawn, total = {}, 0
    for i, row in ipairs(rows) do
        local h, draw = P.measure(c, each, row)
        drawn[i], total = { h = h, draw = draw }, total + h
    end
    local function lay(limit)
        local pages, column, used = {{}}, 1, 0
        for i, d in ipairs(drawn) do
            if used > 0 and (used + d.h > limit or rows[i].fresh or rows[i].beside and columns > 1) then
                column, used = rows[i].fresh and columns + 1 or column + 1, 0
                if column > columns then pages[#pages + 1], column = {}, 1 end
            end
            table.insert(pages[#pages], { i = i, d = d, column = column, y = used })
            used = used + d.h
        end
        return pages
    end
    local pages = lay(room)
    if columns > 1 and #pages == 1 and pages[1][1] and pages[1][#pages[1]].column == 1 then
        -- Nothing is left for a second column: a few rows take the full width, more stand in two halves.
        if #rows < 6 then return P.rows(c, x, y, w, room, rows, 1, foot) end
        local half = 0
        for i = 1, math.ceil(#rows / columns) do half = half + drawn[i].h end
        pages = lay(half)
        if #pages > 1 then pages = lay(room) end
    end
    if #pages > 1 then pages = lay(room - (foot or FOOT)) end
    c.pages = #pages
    c.page = max(1, min(c.page or 1, #pages))
    local bottom = 0
    local shown = pages[c.page]
    for n, part in ipairs(shown) do
        local next_ = shown[n + 1]
        part.d.draw(x + (part.column - 1) * (each + gap), y + part.y, "row" .. part.i, not next_ or next_.column ~= part.column)
        bottom = max(bottom, part.y + part.d.h)
    end
    return bottom
end

function P.empty(c, x, y, w, h, s)
    local title = P.text(c, s.title, 48, w - 40, 3, { serif = true, align = "center" })
    local text = s.text and P.text(c, s.text, 38, w - 80, 4, { align = "center", fg = "muted" })
    local th = 96 + 26 + title:getSize().h + (text and text:getSize().h + 26 or 0)
    local ty = y + max(30, floor((h - th) / 2))
    P.icon(c, s.icon, 96, x + (w - 96) / 2, ty)
    c:place(title, x + 20, ty + 122)
    if text then c:place(text, x + 40, ty + 148 + title:getSize().h) end
    return max(h, th + 60)
end

-- Two by two upright, four in a row in landscape, over the full width of a sheet.
function P.tools(c, edge, y, list)
    local across = min(P.landscape() and 4 or 2, #list)
    local each = floor(edge.w / across)
    local boxes, h = {}, 106
    for i, tool in ipairs(list) do
        boxes[i] = P.text(c, tool.label, 33, each - 118, 2, { fg = tool.enabled == false and "disabled" or "ink" })
        h = max(h, boxes[i]:getSize().h + 24)
    end
    c:rect(edge.x, y, edge.w, 3, "line")
    local lines = math.ceil(#list / across)
    for i, tool in ipairs(list) do
        local column, line = (i - 1) % across, floor((i - 1) / across)
        local left, top = edge.x + column * each, y + 3 + line * h
        if column > 0 then c:rect(left, top, 3, h, "rule") end
        if column == 0 and line > 0 then c:rect(edge.x, top, edge.w, 3, "rule") end
        P.icon(c, tool.icon, 46, left + 28, top + (h - 46) / 2, tool.enabled == false and "disabled" or "accent")
        c:place(boxes[i], left + 96, top + (h - boxes[i]:getSize().h) / 2)
        c:target("tool:" .. tool.id, left, top, each, h, tool.run, tool.enabled, tool.hold)
    end
    return lines * h + 3
end

-- A long list of rows with one height: only the rows on the page are built.
-- opts: columns, tall and lines (of the text and of the value).
function P.list(c, x, y, w, room, count, row, foot, opts)
    opts = opts or {}
    local tall, columns, gap = opts.tall or 122, opts.columns or 1, 56
    local each = floor((w - (columns - 1) * gap) / columns)
    local per = max(1, floor(room / tall))
    if count > per * columns then per = max(1, floor((room - (foot or FOOT)) / tall)) end
    c.pages = max(1, math.ceil(count / (per * columns)))
    c.page = max(1, min(c.page or 1, c.pages))
    local first = (c.page - 1) * per * columns
    local last = min(count, first + per * columns)
    for i = first + 1, last do
        local spec, at = row(i), i - first - 1
        spec.lines, spec.value_lines, spec.tall = opts.lines or 1, opts.lines or 1, opts.tall
        local _h, draw = P.measure(c, each, spec)
        draw(x + floor(at / per) * (each + gap), y + at % per * tall, "row" .. i, i == last or at % per == per - 1)
    end
    return min(per, count) * tall
end

-- Text in italics: words quoted from the book, and where a text is from.
function P.italic(c, text, size, width, lines)
    local Text = require("ui/widget/textboxwidget")
    local face = require("ui/font"):getFace("NotoSerif-Italic.ttf", max(8, floor(size * 100 / Screen:scaleBySize(100) + 0.5)))
    local function make(t)
        return Text:new{ text = t, width = width, face = face, line_height = 0.2, fgcolor = c:color("muted"), bgcolor = c:color("paper") }
    end
    local box = make(text)
    if not lines or box:getAllLineCount() <= lines then return box, false end
    local chars = util.splitToChars(text)
    local low, high = 0, min(#chars, lines * floor(width / (size * 0.2)))
    box:free()
    while low < high do
        local middle = floor((low + high + 1) / 2)
        box = make(table.concat(chars, "", 1, middle) .. "…")
        if box:getAllLineCount() <= lines then low = middle else high = middle - 1 end
        box:free()
    end
    return make(table.concat(chars, "", 1, low):gsub("%s+$", "") .. "…"), true
end

-- A wait the reader can stop: a clock, one phrase, Cancel. It stands where
-- KOReader has its InfoMessage and answers the same way: closing it runs
-- dismiss_callback, and nothing shows before `delay` is over.
local Wait = Input:extend{ invisible = true }
function P.wait(text, delay)
    local wait = Wait:new{ text = text, show_delay = delay }
    wait.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    return wait
end
function Wait:appear()
    if self.closed or self.canvas then return end
    local c = W.frame{ compact = true, icon = ink .. "clock.svg", body = self.text,
        actions = { { label = _("Cancel"), cancel = true, id = "cancel", run = function() end } } }
    c.owner = self
    c.close = function() UI:close(self); return true end
    self.canvas, self.invisible, self.dimen = c, false, c.dimen
    UI:setDirty(self, "ui", c.dimen)
end
function Wait:onShow()
    if not self.show_delay then return self:appear() end
    self.due = function() self:appear() end
    UI:scheduleIn(self.show_delay, self.due)
end
function Wait:handleEvent(event)
    local name = event.handler
    if name == "onShow" or name == "onCloseWidget" then return self[name](self) end
    if self.canvas then return self.canvas:handleEvent(event) end
    -- Not on screen yet: a tap or a key stops it, as in KOReader.
    local ges = name == "onGesture" and event.args[1] and event.args[1].ges
    if ges == "tap" or name == "onKeyPress" then UI:close(self) end
    return ges ~= nil or name == "onKeyPress"
end
function Wait:paintTo(bb, x, y) if self.canvas then self.canvas:paintTo(bb, x, y) end end
function Wait:getVisibleArea() return self.canvas and self.dimen or nil end
function Wait:onCloseWidget()
    if self.closed then return end
    self.closed = true
    if self.due then UI:unschedule(self.due) end
    if self.canvas then
        self.canvas:free()
        if not self.no_refresh_on_close then UI:setDirty(nil, "ui", self.dimen) end
    end
    local dismissed = self.dismiss_callback
    self.dismiss_callback = nil
    if dismissed then dismissed() end
end

-- "3:18 PM" today, "Yesterday", "December 12", and the year once it is another.
function P.when(stamp)
    local y, m, d, hour, minute = tostring(stamp):match("^(%d+)%-(%d+)%-(%d+) (%d+):(%d+)")
    if not y then return stamp end
    local day = ("%s-%s-%s"):format(y, m, d)
    if day == os.date("%Y-%m-%d") then
        return datetime.secondsToHour(os.time{ year = y, month = m, day = d, hour = hour, min = minute }, G_reader_settings:isTrue("twelve_hour_clock"))
    end
    local now = os.date("*t")
    if day == os.date("%Y-%m-%d", os.time{ year = now.year, month = now.month, day = now.day - 1, hour = 12 }) then return _("Yesterday") end
    local name = os.date("%B", os.time{ year = y, month = m, day = 1, hour = 12 })
    name = datetime.longMonthTranslation and datetime.longMonthTranslation[name] or name
    if tonumber(y) ~= now.year then return T(_("%1 %2, %3"), name, tonumber(d), y) end
    return T(_("%1 %2"), name, tonumber(d))
end

-- The words on the canvas now, and a field that turns to the page with a word.
function P.visible(c)
    local out = {}
    for _i, item in ipairs(c.items) do
        local box = item.widget
        local lines = box and box.vertical_string_list
        if lines and box.charlist then
            local last = lines[min(#lines, box.virtual_line_num + box:getVisLineCount() - 1)]
            local first = lines[box.virtual_line_num]
            if first and last then
                local from, to = first.offset, last.end_offset or #box.charlist
                -- A shaped text is one object, not a table of characters.
                out[#out + 1] = box._xtext and box._xtext:getText(from, to) or table.concat(box.charlist, "", from, to)
            end
        end
    end
    return table.concat(out, "\n")
end
function P.find(sheet)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    local function search()
        local words, c = dialog:getInputText():lower(), sheet.canvas
        UI:close(dialog)
        if words == "" then return end
        sheet.sought = words
        local start = c.page or 1
        repeat
            local before = c.page
            c.page = c:control("next") and c:control("next").enabled ~= false and c.page + 1 or 1
            c:layout()
            if P.visible(c):lower():find(words, 1, true) then return c:refresh() end
        until c.page == start or c.page == before
        c.page = start
        c:refresh()
        W.notice{ text = T(_("“%1” is not in this text."), words), timeout = 3 }
    end
    dialog = InputDialog:new{ title = _("Find in text"), input = sheet.sought or "", input_hint = _("Word or phrase"), buttons = { {
        { text = _("Cancel"), id = "close", callback = function() UI:close(dialog) end },
        { text = _("Find"), is_enter_default = true, callback = search } } } }
    UI:show(dialog)
    dialog:onShowKeyboard()
end

-- A text in full, in pages, with Copy.
function P.join(...)
    local out = {}
    for i = 1, select("#", ...) do
        local part = select(i, ...)
        if part ~= nil and tostring(part) ~= "" then out[#out + 1] = tostring(part) end
    end
    return table.concat(out, "\n\n")
end
function P.read(title, text, sub, back)
    local sheet
    text = tostring(text)
    sheet = P.sheet{
        title = title, sub = sub, name = "fern_full_text", back = back and function() UI:close(sheet) end or nil,
        icons = Device:hasClipboard() and { { icon = "copy", id = "copy", run = function()
            Device.input.setClipboardText(text)
            W.notice{ text = _("Copied"), timeout = 2 }
        end } } or nil,
        build = function(c, x, y, w, room)
            return c:paragraph(text, x + 8, y + 30, w - 16, room - 60, 41) + 60
        end,
    }
    UI:show(sheet)
    return sheet
end

-- A sheet that is only a list of rows, and one that asks.
function P.choose(spec)
    local s
    spec.build = spec.build or function(c, x, y, w, room)
        local h = P.rows(c, x, y, w, room, spec.rows, 1, 108)
        if c.pages > 1 then P.pager(c, x, y + h + 6, w); h = h + 108 end
        return h
    end
    s = P.sheet(spec)
    UI:show(s)
    return s
end

-- A sheet of rows in place of a stock ButtonDialog: a stand-in for the class
-- in one stock file. head(options, rows) names the sheet.
function P.buttons(stock, head, marks)
    return setmetatable({ new = function(_class, o)
        if G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off") then return stock:new(o) end
        local rows = {}
        for _i, line in ipairs(o.buttons or {}) do
            for _j, b in ipairs(line) do
                local text = b.text_func and b.text_func() or b.text
                if text and text ~= "" then
                    local enabled = b.enabled
                    if b.enabled_func then enabled = b.enabled_func() end
                    rows[#rows + 1] = { id = b.id, text = text, icon = b.fern_icon or marks and marks[text], enabled = enabled ~= false,
                        run = b.callback, hold = b.hold_callback }
                end
            end
        end
        local spec = head(o, rows)
        if not spec then return stock:new(o) end
        spec.rows = spec.rows or rows
        spec.build = function(c, x, y, w, room)
            local text = spec.text and P.text(c, util.trim(spec.text), 38, w - 16, 8)
            local top = text and text:getSize().h + 44 or 0
            if text then c:place(text, x + 8, y + 26) end
            local h = P.rows(c, x, y + top, w, room - top, spec.rows, 1, 108)
            if c.pages > 1 then P.pager(c, x, y + top + h + 6, w); h = h + 108 end
            return top + h + 6
        end
        spec.cancel = spec.cancel or o.tap_close_callback
        return P.sheet(spec)
    end }, { __index = stock })
end

-- Stock windows say what they ask in one text. Fern's say it in a title, a
-- sentence and the action. Text a table names is shown that way when a stock
-- ConfirmBox or InfoMessage carries it; any other window is left alone.
local known, wrapped = {}, false
local function fill(text, found)
    return (text:gsub("%%(%d)", function(n) return tostring(found[tonumber(n)] or "") end))
end
-- The stock text with %1, %2 … as a pattern, from the translated string.
local function pattern(text)
    local order = {}
    local out = text:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%(%d)", function(n)
        order[#order + 1] = tonumber(n)
        return "(.-)"
    end)
    return "^" .. out .. "$", order
end
P.pattern = pattern
function P.reword(list)
    for _i, entry in ipairs(list) do
        entry.pattern, entry.order = pattern(entry.stock)
        -- Only the start is known: stock goes on with paths and warnings.
        if entry.prefix then entry.pattern, entry.order = entry.pattern:gsub("%$$", ""), {} end
        known[#known + 1] = entry
    end
    if wrapped then return end
    wrapped = true
    local show, close = UI.show, UI.close
    UI.show = function(self, widget, ...)
        local text = type(widget) == "table" and not widget._fern_stand_in and widget.modal and widget.text
        if type(text) == "string" and not (G_reader_settings and G_reader_settings:isTrue("kobo_reader_sheets_off")) then
            for _i, entry in ipairs(known) do
                local found = { text:match(entry.pattern) }
                if #found > 0 then
                    local ok, stand_in = pcall(entry.build or P.asked, widget, entry, found)
                    if ok and stand_in then
                        widget._fern_stand_in = stand_in
                        return show(self, stand_in)
                    end
                end
            end
        end
        return show(self, widget, ...)
    end
    UI.close = function(self, widget, ...)
        if type(widget) == "table" and widget._fern_stand_in then
            local stand_in = widget._fern_stand_in
            widget._fern_stand_in = nil
            return close(self, stand_in, ...)
        end
        return close(self, widget, ...)
    end
end
-- entry.choice: the first answer does something of its own, so only its button
-- runs it. ×, Back and a tap outside then run entry.closed.
function P.asked(widget, entry, captures)
    local found = {}
    for i, n in ipairs(entry.order) do found[n] = captures[i] end
    local body = entry.body and fill(entry.body, found) or nil
    local actions
    if widget.ok_callback then
        actions = {
            { label = entry.cancel or widget.cancel_text or _("Cancel"), cancel = not entry.choice, id = "cancel",
                run = function() if widget.cancel_callback then widget.cancel_callback() end end },
            W.primary(entry.ok or widget.ok_text, function() widget.ok_callback() end),
        }
    end
    local window
    window = W.frame{ title = fill(entry.title, found), body = body, buildBody = not body and function() return 6 end or nil,
        actions = actions, headings = entry.headings, timeout = widget.timeout, tap_close = not actions,
        onClose = function()
            widget._fern_stand_in = nil
            if not widget.ok_callback and widget.dismiss_callback then widget.dismiss_callback() end
        end }
    if entry.choice then window.cancel = entry.closed end
    return window
end

-- ── 2. Statistics ───────────────────────────────────────────────────────
function M.duration(seconds)
    seconds = tonumber(seconds)
    if not seconds or seconds ~= seconds or seconds == math.huge then return _("N/A") end
    seconds = floor(seconds + 0.5)
    if seconds < 60 then return T(_("%1 s"), seconds) end
    if seconds < 600 and seconds % 60 > 0 then return T(_("%1 min %2 s"), floor(seconds / 60), seconds % 60) end
    local minutes = floor(seconds / 60 + 0.5) -- rounded as in the bars and the calendar
    if minutes < 60 then return T(_("%1 min"), minutes) end
    if minutes % 60 == 0 then return T(_("%1 h"), floor(minutes / 60)) end
    return T(_("%1 h %2 min"), floor(minutes / 60), minutes % 60)
end

-- The plugin builds its own rows. While it does, times come out as "2 h 18 min".
local function counted(fn, ...)
    local stock = datetime.secondsToClockDuration
    datetime.secondsToClockDuration = function(_format, seconds) return M.duration(seconds) end
    local out = { pcall(fn, ...) }
    datetime.secondsToClockDuration = stock
    if not out[1] then error(out[2], 0) end
    return unpack(out, 2, table.maxn(out))
end
M.counted = counted

-- A stock key and value: marks at the end of a key say what a tap does.
local function clean(key)
    key = tostring(key)
    local info, more
    key = key:gsub("%s*ⓘ$", function() info = true return "" end)
    for _i, arrow in ipairs({ "▸", "◂" }) do
        key = key:gsub("%s*" .. arrow .. "$", function() more = true return "" end)
    end
    return key:gsub(":$", ""), info, more
end
local function percent(value) return type(value) == "string" and value:gsub("(%d)%%", "%1 %%") or value end

local function statRow(pair, c)
    local label, info, more = clean(pair[1])
    local empty = pair[2] == nil or pair[2] == ""
    local run = pair.callback and function() pair.callback(c.owner, pair) end
    return { text = label, value = percent(pair[2]), run = run, chevron = run and (more or not info), end_icon = info and "info" or nil,
        hold = pair.hold_callback and function() pair.hold_callback(c.owner, pair) end, lines = empty and 3 or 2 }
end

-- The plugin's lists, in place of stock's KeyValuePage: same fields, same closing.
function M.list(o)
    local page
    local function leave() if o.close_callback then o.close_callback() end end
    local back
    if o.callback_return then
        back = function()
            o.callback_return(page)
            UI:close(page)
        end
    elseif o.return_button and M.open and not M.open.canvas.closed then
        back = function()
            leave()
            UI:close(page)
        end
    end
    page = P.page{
        title = o.title, back = back, name = "fern_statistics_list",
        cancel = leave,
        onClose = function() if page.on_close then page.on_close() end end,
        build = function(c, x, y, w, room)
            if #o.kv_pairs == 0 then
                return P.empty(c, x, y, w, room, { icon = "stats", title = _("Nothing recorded yet"),
                    text = _("Statistics start with the next page you read.") })
            end
            local rows = {}
            for i, pair in ipairs(o.kv_pairs) do rows[i] = statRow(pair, c) end
            return P.rows(c, x, y, w, room, rows, P.landscape() and 2 or 1)
        end,
    }
    page.kv_pairs, page.title, page.callback_return = o.kv_pairs, o.title, o.callback_return
    function page:removeKeyValueItem(item)
        for i, pair in ipairs(o.kv_pairs) do
            if pair == item then table.remove(o.kv_pairs, i); break end
        end
        self:refresh()
    end
    return page
end

-- One day, the same on every page. Honor the old opt-out until the reader
-- sets the time again. A session
-- belongs to the day it starts in, page by page, as the plugin stores it.
function M.shift(plugin)
    local s = plugin.settings
    if not s.calendar_use_day_time_shift then return 0 end
    return (s.calendar_day_start_hour or 0) * 3600 + (s.calendar_day_start_minute or 0) * 60
end
function M.date(plugin, now) return os.date("%Y-%m-%d", (now or os.time()) - M.shift(plugin)) end
local function parts(date) return tonumber(date:sub(1, 4)), tonumber(date:sub(6, 7)), tonumber(date:sub(9, 10)) or 1 end
-- A date and a number of days later or earlier. Noon exists on every day, whatever the clock does.
local function shifted(date, by)
    local y, m, d = parts(date)
    return os.date("%Y-%m-%d", os.time{ year = y, month = m, day = d + (by or 0), hour = 12 })
end
-- The first second of a date.
function M.starts(plugin, date)
    local y, m, d = parts(date)
    local ts = os.time{ year = y, month = m, day = d, hour = 0 }
    if os.date("%Y-%m-%d", ts) < shifted(date) then ts = ts + 3600 end -- a clock that changes at midnight skips it
    return ts + M.shift(plugin)
end
function M.minutes(seconds) return seconds > 0 and max(1, floor(seconds / 60 + 0.5)) or 0 end
-- A day's or a period's time, rounded as in its box and its bar.
function M.time(seconds) return M.duration(M.minutes(seconds) * 60) end

-- Pages and seconds from `from` up to `to`, by "day", "week" (named after its
-- Monday) or "month", newest first.
local UNITS = {
    day = "strftime('%%Y-%%m-%%d', start_time - %d, 'unixepoch', 'localtime')",
    week = "date(start_time - %d, 'unixepoch', 'localtime', 'weekday 0', '-6 days')",
    month = "strftime('%%Y-%%m', start_time - %d, 'unixepoch', 'localtime')",
}
function M.spans(plugin, unit, from, to, id_book)
    local r = plugin._fern_query("SELECT " .. UNITS[unit] .. [[ AS dates, count(DISTINCT id_book || ':' || page), sum(duration)
        FROM   page_stat
        WHERE  start_time >= %d AND start_time < %d %s
        GROUP  BY dates
        ORDER  BY dates DESC;]], M.shift(plugin), from, to or 2 ^ 40, id_book and "AND id_book = " .. tonumber(id_book) or "")
    local out = {}
    for i = 1, r and #r[1] or 0 do
        out[i] = { date = tostring(r[1][i]), pages = tonumber(r[2][i]) or 0, seconds = tonumber(r[3][i]) or 0 }
    end
    return out
end
-- The books of a time, last opened first.
function M.booksBetween(plugin, from, to)
    local r = plugin._fern_query([[
        SELECT b.id, b.title, count(DISTINCT p.page), sum(p.duration)
        FROM   page_stat AS p JOIN book AS b ON p.id_book = b.id
        WHERE  p.start_time >= %d AND p.start_time < %d
        GROUP  BY b.id
        ORDER  BY b.last_open DESC;]], from, to)
    local out = {}
    for i = 1, r and #r[1] or 0 do
        out[i] = { id = tonumber(r[1][i]), title = tostring(r[2][i] or ""), pages = tonumber(r[3][i]) or 0, seconds = tonumber(r[4][i]) or 0 }
    end
    return out
end
local function pagesRead(n) return T(N_("1 page", "%1 pages", n), n) end
local function weekday(date)
    local y, m, d = parts(date)
    return os.date("%a", os.time{ year = y, month = m, day = d, hour = 12 })
end
local function monthName(month, short)
    local y, m = parts(month)
    local ts = os.time{ year = y, month = m, day = 1, hour = 12 }
    local name = datetime.longMonthTranslation[os.date("%B", ts)] or os.date("%B", ts)
    return short and name or name .. os.date(" %Y", ts)
end
-- "Monday, December 14"
function M.dayName(date, month)
    local _y, _m, d = parts(date)
    return T(_("%1, %2 %3"), datetime.shortDayOfWeekToLongTranslation[weekday(date)] or weekday(date), month or monthName(date, true), d)
end
-- The same in a list of days, with the year once it is another. short: "Monday, Dec 14".
function M.dayRow(date, short)
    local y, m = parts(date)
    local month = short and os.date("%b", os.time{ year = y, month = m, day = 1, hour = 12 })
    local name = M.dayName(date, month and (datetime.shortMonthTranslation[month] or month))
    return date:sub(1, 4) == os.date("%Y") and name or T(_("%1, %2"), name, y)
end

-- Seven days ending today, as { date, label, minutes }. id_book nil: every book.
function M.week(plugin, id_book, now)
    local today = M.date(plugin, now)
    local days, index = {}, {}
    for back = 6, 0, -1 do
        local date = shifted(today, -back)
        local day = { date = date, minutes = 0, label = datetime.shortDayOfWeekTranslation[weekday(date)] or weekday(date) }
        days[#days + 1], index[date] = day, day
    end
    for _i, span in ipairs(M.spans(plugin, "day", M.starts(plugin, days[1].date), nil, id_book)) do
        if index[span.date] then index[span.date].minutes = M.minutes(span.seconds) end
    end
    return days
end

function M.bars(days)
    local top = 60
    for _i, day in ipairs(days) do top = max(top, day.minutes) end
    return { block = function(c, w)
        local area = 230
        return area + 142, function(x, y)
            local each = floor(w / #days)
            for i, day in ipairs(days) do
                local left = x + (i - 1) * each
                local h = day.minutes > 0 and max(6, floor((area - 50) * day.minutes / top)) or 0
                local base = y + 14 + area
                if h > 0 then
                    c:rect(left + 10, base - h, each - 20, h, "accent", h > 16 and 8 or 0)
                    if h > 16 then c:rect(left + 10, base - 10, each - 20, 10, "accent") end
                    local n = c:box(tostring(day.minutes), 28, each, { align = "center" })
                    c:place(n, left, base - h - n:getSize().h - 4)
                end
                local label = c:box(day.label, 28, each, { align = "center", fg = "muted" })
                c:place(label, left, base + 8)
            end
            local note = c:box(_("Minutes per day, last 7 days"), 31, w, { align = "center", fg = "muted" })
            c:place(note, x, y + area + 66)
            c:rect(x, y + area + 139, w, 3, "rule")
        end
    end }
end

local function figureBlock(list)
    return { block = function(c, w) return P.figures(c, w, list) end }
end

function M.bookRows(plugin, c)
    local stat = counted(plugin.getCurrentStat, plugin)
    local picked = { _("Total time spent on this book"), _("Pages read"), _("Estimated reading time left") }
    local figures, rows = {}, {}
    for _i, pair in ipairs(stat) do
        local label = clean(pair[1])
        local slot
        for i, name in ipairs(picked) do if label == name then slot = i end end
        if slot then
            figures[slot] = { value = tostring(percent(pair[2])), label = label, run = pair.callback and function() pair.callback(c.owner, pair) end }
        else
            rows[#rows + 1] = statRow(pair, c)
        end
    end
    -- A translation that changed names leaves every figure in the list.
    if not (figures[1] and figures[2] and figures[3]) then
        rows = {}
        for _i, pair in ipairs(stat) do rows[#rows + 1] = statRow(pair, c) end
        figures = nil
    end
    return figures, rows
end

function M.allRows(plugin)
    local r = plugin._fern_query([[
        SELECT sum(duration), count(DISTINCT id_book),
               count(DISTINCT strftime('%%Y-%%m-%%d', start_time - %d, 'unixepoch', 'localtime'))
        FROM   page_stat;]], M.shift(plugin))
    local seconds, books, days = 0, 0, 0
    if r then seconds, books, days = tonumber(r[1][1]) or 0, tonumber(r[2][1]) or 0, tonumber(r[3][1]) or 0 end
    return { { value = M.duration(seconds), label = _("Total time") }, { value = tostring(books), label = _("Books") },
        { value = tostring(days), label = _("Days") } }, books, seconds
end

-- Reading statistics. tab 1: this book, tab 2: all books.
function M.show(plugin, tab)
    local has_book = plugin:isEnabled() and plugin.id_curr_book and plugin.document and true or false
    tab = has_book and (tab or 1) or 2
    local page
    page = P.page{
        title = _("Reading statistics"), name = "fern_statistics",
        onClose = function() if M.open == page then M.open = nil end end,
        build = function(c, x, y, w, room)
            local top = y + 22
            local th = P.tabs(c, x, top, w, { { label = _("This book"), enabled = has_book }, { label = _("All books") } }, tab,
                function(i) tab, c.page = i, 1; c:refresh() end)
            top = top + th + 6
            room = room - th - 28
            local rows, figures, empty, more = {}, nil, nil, nil
            if tab == 1 then
                figures, more = M.bookRows(plugin, c)
            else
                local books, seconds
                figures, books, seconds = M.allRows(plugin)
                empty = seconds == 0
                more = {
                    { text = _("Books"), icon = "layers", value = tostring(books), chevron = true, id = "books",
                        run = function() M.books(plugin) end },
                    { text = _("Time range statistics"), icon = "stats", chevron = true, id = "periods",
                        run = function() plugin:onShowTimeRange() end },
                }
            end
            if empty then
                return P.empty(c, x, top, w, room, { icon = "stats", title = _("Nothing recorded yet"),
                    text = _("Statistics start with the next page you read.") })
            end
            if figures then rows[#rows + 1] = figureBlock(figures) end
            rows[#rows + 1] = M.bars(M.week(plugin, tab == 1 and plugin.id_curr_book or nil))
            rows[#rows + 1] = { text = _("Calendar view"), icon = "calendar", chevron = true, id = "calendar", beside = tab == 2,
                run = function() plugin:onShowCalendarView() end }
            rows[#rows + 1] = { text = _("Reset book statistics"), icon = "trash", id = "reset",
                run = function() if tab == 1 then plugin:resetCurrentBook() else plugin:resetPerBook() end end }
            for _i, row in ipairs(more) do rows[#rows + 1] = row end
            return P.rows(c, x, top, w, room, rows, P.landscape() and 2 or 1)
        end,
    }
    page._fern_statistics = plugin
    M.open, plugin.kv = page, nil -- no earlier list stands behind this page
    UI:show(page)
    return page
end

-- Every book with its time; stock names this list after the total.
function M.books(plugin)
    local _total, pairs_ = counted(plugin.getTotalStats, plugin)
    plugin.kv = M.list{ title = _("Books"), kv_pairs = pairs_, close_callback = function() plugin.kv = nil end,
        callback_return = function() plugin.kv = nil end }
    UI:show(plugin.kv)
end

-- ── Calendar view ───────────────────────────────────────────────────────
local function shiftMonth(month, by)
    local y, m = parts(month)
    return os.date("%Y-%m", os.time{ year = y, month = m + by, day = 1, hour = 12 })
end
local WEEK = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

-- Seconds per day of a month.
function M.month(plugin, month)
    local result = {}
    for _i, span in ipairs(M.spans(plugin, "day", M.starts(plugin, month .. "-01"), M.starts(plugin, shiftMonth(month, 1) .. "-01"))) do
        result[span.date] = span.seconds
    end
    return result
end
local function firstDate(plugin)
    local first = plugin:getFirstTimestamp()
    return M.date(plugin, first)
end

function M.calendar(plugin)
    local settings = plugin.settings
    local today = M.date(plugin)
    local newest = today:sub(1, 7)
    local oldest = firstDate(plugin):sub(1, 7)
    local month = newest
    local page
    local function go(to) month = to; page:refresh() end
    local function askMonth()
        local InputDialog = require("ui/widget/inputdialog")
        local ask
        ask = InputDialog:new{ title = _("Go to month"), description = _("Year and month, such as 2026-11"), input = month,
            input_type = "string",
            buttons = {{
                { text = _("Cancel"), id = "close", callback = function() UI:close(ask) end },
                { text = _("Go"), is_enter_default = true, callback = function()
                    local y, m = ask:getInputText():match("^%s*(%d%d%d%d)%-(%d%d?)%s*$")
                    m = tonumber(m)
                    if not m or m < 1 or m > 12 then
                        W.notice{ text = _("Write the year and the month: 2026-11."), timeout = 4 }
                        return
                    end
                    local to = ("%s-%02d"):format(y, m)
                    if to < oldest or (to > newest and not settings.calendar_browse_future_months) then
                        W.notice{ text = _("No reading is saved for this month."), timeout = 4 }
                        return
                    end
                    UI:close(ask)
                    go(to)
                end },
            }} }
        UI:show(ask)
        ask:onShowKeyboard()
    end
    page = P.page{
        title = monthName(month), name = "fern_statistics_calendar", back = function() page:close() end, onTitle = askMonth,
        build = function(c, x, y, w, room)
            local land, gap = P.landscape(), 10
            local start = settings.calendar_start_day_of_week or 2
            local each = floor((w - 6 * gap) / 7)
            for i = 0, 6 do
                local key = WEEK[(start - 1 + i) % 7 + 1]
                local head = c:box(datetime.shortDayOfWeekTranslation[key] or key, 31, each, { align = "center", bold = true, fg = "muted" })
                c:place(head, x + i * (each + gap), y + 16)
            end
            local top = y + 74
            local yy, mm = parts(month)
            local lead = (os.date("*t", os.time{ year = yy, month = mm, day = 1, hour = 12 }).wday - start) % 7
            local last = os.date("*t", os.time{ year = yy, month = mm + 1, day = 0, hour = 12 }).day
            local lines = math.ceil((lead + last) / 7)
            local h = min(land and 126 or 146, floor((room - 90 - lines * gap) / lines))
            local read = M.month(plugin, month)
            for day = 1, last do
                local at = lead + day - 1
                local left, line = x + (at % 7) * (each + gap), top + floor(at / 7) * (h + gap)
                local date = ("%s-%02d"):format(month, day)
                local seconds, future = read[date], date > today
                if not future then
                    c:rect(left, line, each, h, date == today and "accent" or "rule", 12, date == today and 7 or 3)
                end
                local n = c:box(tostring(day), 34, each - 24, { bold = date == today, fg = future and "disabled" or "ink" })
                c:place(n, left + 14, line + 8)
                if seconds and seconds > 0 then
                    local chip = P.text(c, T(_("%1 min"), M.minutes(seconds)), 30, each - 40, 1, { bg = "tint" })
                    local ch = chip:getSize().h + 6
                    local cy = line + h - ch - 14
                    c:rect(left + 14, cy, each - 28, ch, "tint")
                    c:rect(left + 14, cy, 9, ch, "accent")
                    c:place(chip, left + 30, cy + (ch - chip:getSize().h) / 2)
                end
                c:target("day" .. day, left, line, each, h, function()
                    M.day(plugin, date, function(shown) go(shown:sub(1, 7)) end)
                end, not future)
            end
        end,
        footer = function(c, x, y, w)
            P.pager(c, x, y + 11, w, monthName(month, true),
                { run = function() go(shiftMonth(month, -1)) end, on = month > oldest },
                { run = function() go(shiftMonth(month, 1)) end, on = month < newest or settings.calendar_browse_future_months or false })
        end,
    }
    -- The title follows the month.
    local refresh = page.refresh
    page.refresh = function(self)
        self.spec.title = monthName(month)
        refresh(self)
    end
    UI:show(page)
    return page
end

-- The books of a day, longest first, with the stretches they were read in as
-- seconds from the start of the day. Pages that follow each other are one stretch.
function M.dayBooks(plugin, date)
    local from, to = M.starts(plugin, date), M.starts(plugin, shifted(date, 1))
    local gap = max(30, plugin.settings.min_sec or 0)
    local books, index = M.booksBetween(plugin, from, to), {}
    for _i, book in ipairs(books) do book.periods, index[book.id] = {}, book end
    local r = plugin._fern_query([[
        SELECT id_book, start_time - %d, duration
        FROM   page_stat_data
        WHERE  start_time >= %d AND start_time < %d
        ORDER  BY start_time;]], from, from, to)
    local latest
    for i = 1, r and #r[1] or 0 do
        local book = index[tonumber(r[1][i])]
        if book then
            local start = tonumber(r[2][i])
            local finish = min(start + tonumber(r[3][i]), to - from) -- what goes on past the end of the day is counted here, not drawn
            local period = book.periods[#book.periods]
            if period and latest == book and start - period.finish <= gap then period.finish = max(period.finish, finish)
            else book.periods[#book.periods + 1] = { start = start, finish = finish } end
            latest = book
        end
    end
    table.sort(books, function(a, b) if a.seconds ~= b.seconds then return a.seconds > b.seconds end return a.id < b.id end)
    return books, from, to
end

local function clock(ts) return datetime.secondsToHour(ts, G_reader_settings:isTrue("twelve_hour_clock")) end

-- Twelve marks for the books of a day: four tones, each solid, with a gap, or as an outline.
local TONES = { "accent", "muted", "edge", "disabled" }
local function mark(c, i, x, y, w, h)
    local tone, form = TONES[(i - 1) % 4 + 1], floor((i - 1) / 4) % 3
    if form == 2 then return c:rect(x, y, w, h, tone, 0, 4) end
    c:rect(x, y, w, h, tone, form == 0 and 6 or 0)
    if form == 1 then c:rect(x, y + floor(h * 0.36), w, max(6, floor(h * 0.28)), "paper") end
end

-- One day: the books read and when. onClose gets the day that was shown last.
function M.day(plugin, date, onClose, title)
    local today, oldest = M.date(plugin), firstDate(plugin)
    local cover = M.cover and M.cover(plugin.ui)
    local hidden, count = {}, 1 -- count: how many pages the books take
    local page
    local function go(by)
        date, hidden, title = shifted(date, by), {}, nil
        page.canvas.page = 1
        page:refresh()
    end
    page = P.page{
        title = title or M.dayName(date), name = "fern_statistics_day",
        back = function() page:close() end,
        onClose = function()
            if cover and cover.free then cover:free() end
            if onClose then onClose(date) end
        end,
        build = function(c, x, y, w, room)
            local list, from, to = M.dayBooks(plugin, date)
            local rows = {}
            local total = 0
            for _i, book in ipairs(list) do total = total + book.seconds end
            c.total, count = total, 1
            if #list == 0 then
                return P.empty(c, x, y, w, room, { icon = "stats", title = _("Nothing recorded yet"), text = _("No reading is saved for this day.") })
            end
            for i, book in ipairs(list) do
                local spans = {}
                for _j, p in ipairs(book.periods) do spans[#spans + 1] = clock(from + p.start) .. " – " .. clock(from + p.finish) end
                rows[i] = { text = book.title, sub = pagesRead(book.pages) .. " · " .. table.concat(spans, " · "), sub_lines = 2,
                    cover = book.id == plugin.id_curr_book and cover or false, value = M.time(book.seconds), id = "book" .. i,
                    run = function()
                        plugin.kv = M.list{ title = book.title, kv_pairs = plugin:getBookStat(book.id),
                            close_callback = function() plugin.kv = nil end, callback_return = function() plugin.kv = nil end }
                        UI:show(plugin.kv)
                    end,
                    hold = function()
                        plugin:resetStatsForBookForPeriod(book.id, from, to - 1, book.title .. " · " .. M.dayName(date), function() page:refresh() end)
                    end }
            end
            -- The books over the hours; in landscape the hours stand in two halves.
            local columns = P.landscape() and 2 or 1
            local gap = 56
            local cw = floor((w - (columns - 1) * gap) / columns)
            local line, half = #list > 2 and 38 or 44, 24 / columns
            local hours = half * line + 24
            local used = P.rows(c, x, y, w - 110, max(150, room - hours), rows, 1, 0)
            count, c.pages = c.pages, 1 -- the buttons below turn the books, then the days
            for i, book in ipairs(list) do
                local target = c:control("book" .. i)
                if target then
                    -- The box of a book takes its stretches off the hours below.
                    local bx, by = x + w - 62, target.y + floor((target.h - 54) / 2)
                    c:rect(bx, by, 54, 54, "edge", 8, 3)
                    if not hidden[book.id] then mark(c, i, bx + 11, by + 11, 32, 32) end
                    c:target("show" .. i, x + w - 88, target.y, 108, target.h, function()
                        hidden[book.id] = not hidden[book.id] or nil
                        c:refresh()
                    end)
                end
            end
            c:rect(x, y + used, w, 3, "rule")
            local hy, label_w = y + used + 16, 176
            local function place(hour) return x + floor(hour / half) * (cw + gap), hy + hour % half * line end
            for hour = 0, 23 do
                local hx, top = place(hour)
                local text = c:box(clock(from + hour * 3600), 25, label_w - 10, { fg = "muted" })
                c:place(text, hx, top + (line - text:getSize().h) / 2)
                c:rect(hx, top + line - 3, cw, 3, "rule")
            end
            local bw = cw - label_w
            for i, book in ipairs(list) do
                for _j, p in ipairs(hidden[book.id] and {} or book.periods) do
                    for hour = floor(p.start / 3600), min(23, floor(p.finish / 3600)) do
                        local a, b = max(p.start, hour * 3600), min(p.finish, (hour + 1) * 3600)
                        if b > a then
                            local hx, top = place(hour)
                            mark(c, i, hx + label_w + floor(bw * (a - hour * 3600) / 3600), top + 5, max(6, floor(bw * (b - a) / 3600)), line - 13)
                        end
                    end
                end
            end
        end,
        footer = function(c, x, y, w)
            local at = c.page
            local function turn(by) return function() c.page = at + by; c:refresh() end end
            local label = c.total > 0 and M.time(c.total) or _("No reading")
            P.pager(c, x, y + 11, w, count > 1 and label .. "  ·  " .. at .. " / " .. count or label,
                at > 1 and { run = turn(-1), on = true } or { run = function() go(-1) end, on = date > oldest },
                at < count and { run = turn(1), on = true } or { run = function() go(1) end, on = date < today })
        end,
    }
    local refresh = page.refresh
    page.refresh = function(self)
        self.spec.title = title or M.dayName(date)
        refresh(self)
    end
    UI:show(page)
    return page
end

-- ── Hooks on the plugin ─────────────────────────────────────────────────
-- The plugin's lists by day, week and month, with Fern's day. Each row opens
-- exactly what it counts, and a reset erases exactly that.
local function spanRow(name, span, run)
    return { name, T(N_("%1 (1 page)", "%1 (%2 pages)", span.pages), M.time(span.seconds), span.pages), callback = run }
end
local function installLists(plugin)
    -- days: 0 for everything; kind: daily, daily_weekday, weekly or monthly.
    plugin.getDatesFromAll = function(self, days, kind, by_book)
        self:insertDB()
        local unit = kind == "weekly" and "week" or kind == "monthly" and "month" or "day"
        local from = 0
        if days > 0 then
            local first = shifted(M.date(self), 1 - days)
            if unit == "week" then first = shifted(first, -((({ Mon = 1, Tue = 2, Wed = 3, Thu = 4, Fri = 5, Sat = 6, Sun = 7 })[weekday(first)] or 1) - 1)) end
            from = M.starts(self, first)
        end
        local rows = {}
        for i, span in ipairs(M.spans(self, unit, from)) do
            local date, name, open, to = span.date, nil, self.callbackDaily, nil
            if unit == "month" then
                name, open = monthName(date), self.callbackMonthly
                date, to = date .. "-01", shiftMonth(date, 1) .. "-01"
            elseif unit == "week" then
                local function short(day)
                    local y, m, d = parts(day)
                    local month = os.date("%b", os.time{ year = y, month = m, day = d, hour = 12 })
                    return T(_("%1 %2"), datetime.shortMonthTranslation[month] or month, d)
                end
                name = T(_("%1 – %2"), short(date), short(shifted(date, 6)))
                if date:sub(1, 4) ~= os.date("%Y") then name = name .. ", " .. date:sub(1, 4) end
                open, to = self.callbackWeekly, shifted(date, 7)
            else
                name, to = M.dayRow(date, true), shifted(date, 1)
            end
            rows[i] = spanRow(name, span, function() open(self, M.starts(self, date), M.starts(self, to), name, by_book) end)
        end
        return rows
    end
    plugin.getDaysFromPeriod = function(self, from, to)
        local rows = {}
        for i, span in ipairs(M.spans(self, "day", from, to)) do
            local name = M.dayRow(span.date, true)
            rows[i] = spanRow(name, span, function() self:callbackDaily(M.starts(self, span.date), M.starts(self, shifted(span.date, 1)), name) end)
        end
        return rows
    end
    plugin.getBooksFromPeriod = function(self, from, to)
        local rows = {}
        local date = M.date(self, from)
        local one = M.starts(self, shifted(date, 1)) == to
        for i, book in ipairs(M.booksBetween(self, from, to)) do
            local row = spanRow(book.title, book, function()
                local below = self.kv
                UI:close(below)
                self.kv = M.list{ title = book.title, kv_pairs = self:getBookStat(book.id), close_callback = function() self.kv = nil end,
                    callback_return = function()
                        UI:show(below)
                        self.kv = below
                    end }
                UI:show(self.kv)
            end)
            row.duration, row.book_id = book.seconds, book.id
            row.hold_callback = function(list, item)
                self:resetStatsForBookForPeriod(book.id, from, to - 1, one and book.title .. " · " .. M.dayName(date), function() list:removeKeyValueItem(item) end)
            end
            rows[i] = row
        end
        return rows
    end
    plugin.getDatesForBook = function(self, id_book)
        local rows = {}
        for i, span in ipairs(M.spans(self, "day", 0, nil, id_book)) do
            rows[i] = spanRow(M.dayRow(span.date), span)
            rows[i].hold_callback = function(list, item)
                self:resetStatsForBookForPeriod(id_book, M.starts(self, span.date), M.starts(self, shifted(span.date, 1)) - 1, M.dayName(span.date),
                    function() list:removeKeyValueItem(item) end)
            end
        end
        return rows
    end
end

local has_plugin, H = pcall(dofile, dir .. "FernPlugin.lua")
function M.install(plugin)
    if not has_plugin then return false end
    if plugin._fern_query then return true end
    local userpatch = require("userpatch")
    local logger = require("logger")
    local need = { "getCurrentStat", "getTotalStats", "onShowTimeRange", "onShowCalendarView", "onShowCalendarDayView", "onShowReaderProgress",
        "onShowBookStats", "resetCurrentBook", "resetPerBook", "getFirstTimestamp", "resetStatsForBookForPeriod", "getBookStat", "addToMainMenu",
        "insertDB", "getDatesFromAll", "getDaysFromPeriod", "getBooksFromPeriod", "getDatesForBook", "getTodayBookStats", "getStatsBookStatus",
        "callbackDaily", "callbackWeekly", "callbackMonthly" }
    for _i, name in ipairs(need) do
        if not H.get(plugin, name) then
            logger.warn("Fern statistics: stock changed", name)
            return false
        end
    end
    local totals = plugin.getTotalStats
    local SQ3, sql_slot = userpatch.getUpValue(totals, "SQ3")
    local location = userpatch.getUpValue(totals, "db_location")
    local range = H.get(plugin, "onShowTimeRange")
    local KeyValuePage, slot = userpatch.getUpValue(range, "KeyValuePage")
    if not (SQ3 and sql_slot and location and KeyValuePage and slot) then
        logger.warn("Fern statistics: stock changed")
        return false
    end
    plugin._fern_query = function(sql, ...)
        local conn = SQ3.open(location)
        local ok, result = pcall(conn.exec, conn, sql:format(...))
        conn:close()
        return ok and result or nil
    end

    -- Lists: the local is shared by every function of the plugin's file.
    local Lists = setmetatable({ new = function(_self, o) return M.list(o) end }, { __index = KeyValuePage })
    userpatch.replaceUpValue(range, slot, Lists)
    installLists(plugin)
    for _i, name in ipairs({ "getTotalStats", "resetPerBook" }) do
        local stock = plugin[name]
        plugin[name] = function(...) return counted(stock, ...) end
    end
    -- What the plugin counts by day itself, with Fern's day. Its own queries are
    -- kept: only their clock moves, and only while they run (their file shares SQ3).
    local today_stats, shift = plugin.getTodayBookStats, nil
    local Shifted = setmetatable({ open = function(...)
        local conn = SQ3.open(...)
        return setmetatable({}, { __index = function(_self, name)
            return function(_conn, sql, ...)
                if type(sql) == "string" then
                    sql = sql:gsub("start_time, 'unixepoch'", "start_time - " .. shift .. ", 'unixepoch'"):gsub("min%(start_time%)", "%0 - " .. shift)
                end
                return conn[name](conn, sql, ...)
            end
        end })
    end }, { __index = SQ3 })
    plugin.getTodayBookStats = function(self)
        if not shift then return today_stats(self) end -- the plugin's own page for Sleep counts from midnight throughout
        local span = M.spans(self, "day", M.starts(self, M.date(self)))[1]
        return span and span.seconds or 0, span and span.pages or 0
    end
    local function byDay(stock)
        return function(self, ...)
            shift = M.shift(self)
            if shift > 0 then userpatch.replaceUpValue(totals, sql_slot, Shifted) end
            local out = { pcall(counted, stock, self, ...) }
            if shift > 0 then userpatch.replaceUpValue(totals, sql_slot, SQ3) end
            shift = nil
            if not out[1] then error(out[2], 0) end
            return unpack(out, 2, table.maxn(out))
        end
    end
    plugin.getBookStat = byDay(plugin.getBookStat)
    plugin.getStatsBookStatus = byDay(plugin.getStatsBookStatus)
    local stat = byDay(plugin.getCurrentStat)

    -- A list that closes is no longer what the next one goes back to.
    H.replace(plugin, "onShowTimeRange", function(self)
        range(self)
        local page = self.kv
        if page then page.on_close = function() if self.kv == page then self.kv = nil end end end
    end)

    H.replace(plugin, "onShowBookStats", function(self)
        if not self:isEnabled() then return end
        M.show(self, 1)
    end)
    -- Sleep still asks for the plugin's own week page.
    local progress = H.get(plugin, "onShowReaderProgress")
    H.replace(plugin, "onShowReaderProgress", function(self, get_widget)
        if get_widget then return progress(self, get_widget) end
        self:insertDB()
        M.show(self, 2)
    end)
    H.replace(plugin, "onShowCalendarView", function(self)
        self:insertDB()
        self.kv = nil
        M.calendar(self)
    end)
    H.replace(plugin, "onShowCalendarDayView", function(self)
        self:insertDB()
        self.kv = nil
        M.day(self, M.date(self))
    end)
    -- "Time spent reading today" asks the plugin's calendar module directly.
    plugin.getCurrentStat = function(self, ...)
        local rows = stat(self, ...)
        local name = _("Time spent reading today")
        for _i, pair in ipairs(rows) do
            if clean(pair[1]) == name then pair.callback = function() M.day(self, M.date(self)) end end
        end
        return rows
    end
    -- After a reset the open page shows the new figures.
    local function renew() UI:nextTick(function() if M.open and not M.open.canvas.closed then M.open:refresh() end end) end
    local reset = plugin.deleteBook
    plugin.deleteBook = function(self, ...)
        local out = reset(self, ...)
        renew()
        return out
    end
    local period = plugin.resetStatsForBookForPeriod
    plugin.resetStatsForBookForPeriod = function(self, id_book, from, to, day, done)
        return period(self, id_book, from, to, day, function()
            if done then done() end
            renew()
        end)
    end
    -- "Current book" builds its page inside the menu.
    local menu = plugin.addToMainMenu
    plugin.addToMainMenu = function(self, items)
        menu(self, items)
        for _i, item in ipairs(items.statistics and items.statistics.sub_item_table or {}) do
            if item.text == _("Current book") then item.callback = function() M.show(self, 1) end end
            if item.text == _("Settings") and item.sub_item_table then
                local rows = item.sub_item_table
                for i = #rows, 2, -1 do
                    if rows[i].text == _("Also use in calendar view") and rows[i-1].text_func then
                        local start = rows[i-1]
                        table.remove(rows, i)
                        start.separator = true
                        start.text_func = function()
                            local minutes = M.shift(self) / 60
                            return T(_("A day starts at %1"), string.format("%02d:%02d", floor(minutes / 60), minutes % 60))
                        end
                        start.callback = function(panel)
                            local minutes = M.shift(self) / 60
                            UI:show(require("ui/widget/datetimewidget"):new{
                                title_text = _("A day starts at"), hour = floor(minutes / 60), min = minutes % 60,
                                min_max = 50, min_step = 10, min_hold_step = 30, ok_text = _("Set time"),
                                info_text = _("Choose a time after midnight to count late reading with the evening before."),
                                callback = function(time)
                                    if panel.closed then return end
                                    self.settings.calendar_day_start_hour = time.hour
                                    self.settings.calendar_day_start_minute = time.min
                                    self.settings.calendar_use_day_time_shift = true
                                    panel:updateItems()
                                end,
                            })
                        end
                    elseif rows[i].text == _("Show hourly histogram in calendar days") and rows[i-1].text_func then
                        table.remove(rows, i)
                        table.remove(rows, i-1)
                        break
                    end
                end
            end
        end
    end
    return true
end

-- What the resets ask.
local brief = N_("Permanently remove statistics for books read for less than 1 minute?", "Permanently remove statistics for books read for less than %1 minutes?", 1)
local briefs = N_("Permanently remove statistics for books read for less than 1 minute?", "Permanently remove statistics for books read for less than %1 minutes?", 2)
M.questions = {
    { stock = _("Do you want to reset statistics for book:\n%1"), title = _("Reset book statistics"),
        body = _("Do you want to reset statistics for book: %1") .. "\n\n" .. _("Its reading time and pages are erased. The other books keep theirs.") },
    { stock = _("Do you want to reset statistics for this period for book:\n%1"), title = _("Reset book statistics"),
        body = _("Do you want to reset statistics for this period for book: %1") },
    { stock = _("Do you want to reset statistics for day %1 for this book?"), title = _("Reset this day?"),
        body = "%1\n\n" .. _("The time and pages of this day are erased for this book. Its other days stay.") },
    { stock = brief, title = _("Remove books you barely read?"),
        body = _("The statistics of every book read for less than 1 minute are erased. The open book keeps its own.") },
    { stock = briefs, title = _("Remove books you barely read?"),
        body = _("The statistics of every book read for less than %1 minutes are erased. The open book keeps its own.") },
}

package.loaded.fern_statistics = M
return M
