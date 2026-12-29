-- The English keyboard grid, key faces and held-letter popup.
local _ = require("gettext")
local Theme = assert(package.loaded.kobo_theme)
if not Theme.contrast or not Theme.primaryFill then error("Keyboard needs Fern colors") end
local Widget = require("ui/widget/widget")
local BB = require("ffi/blitbuffer")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local RenderText = require("ui/rendertext")
local Screen = require("device").screen
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local Look = {}
local inset = 5
local floor = math.floor
local sizes = { letter = 52, digit = 47, action = 41, command = 37 }
local radius = 18
local arrow_directions = { left = { -1, 0 }, right = { 1, 0 }, up = { 0, -1 }, down = { 0, 1 } }

local function rounded(n)
    return floor(n + 0.5)
end

local function shown(night, hues, rgb, c)
    if not rgb then
        local g = Theme.luma(c)
        if night then g = 255 - g end
        return { g, g, g }
    end
    if not night then return c end
    local rotated = hues and Theme.rotate(c) or c
    return { 255 - rotated[1], 255 - rotated[2], 255 - rotated[3] }
end

function Look.colors(rgb)
    local r = Theme.resolved()
    local function readable(fg, bg, minimum)
        return Theme.contrast(shown(r.night, r.hues, rgb, fg),
            shown(r.night, r.hues, rgb, bg)) >= minimum
    end
    local function gray(value)
        local g = rounded(value)
        return { g, g, g }
    end
    local white = Theme.luma(Theme.WHITE)
    local ink = gray(Theme.luma(r.ink))
    local fill = gray(white * .7 + Theme.luma(r.disabled) * .3)
    local action = Theme.primaryFill(r.accent)
    if not readable(Theme.WHITE, action, 5) then action = ink end
    local colors = { ground = Theme.WHITE, fill = fill, ink = ink,
        action = action, action_ink = Theme.WHITE, disabled_ink = r.disabled }
    for name, c in pairs(colors) do colors[name] = Theme.color(c, rgb) end
    return colors
end

local function fitLabel(label, width, height, size, bold, popup)
    local top, bottom = popup and 7 or 12, 7
    local face, metrics, cap
    repeat
        face = Font:getFace("cfont", size)
        metrics = RenderText:sizeUtf8Text(0, width * 4, face, label, true, bold)
        cap = RenderText:getGlyph(face, string.byte("H"), bold).t
        size = size - 1
    until size < 1 or metrics.x <= width - 22 and metrics.y_top <= height / 2 + cap / 2 - top
        and metrics.y_bottom <= height / 2 - cap / 2 - bottom
    return { label = label, face = face, bold = bold, cap = cap, width = metrics.x,
        top = metrics.y_top, bottom = metrics.y_bottom }
end

local function labelSize(role, font_size)
    return rounded(sizes[role] * font_size / 22 * 100 / Screen:scaleBySize(100))
end

local function keyLabel(label, role, width, height, font_size, bold)
    if not label or label == "" then return end
    local size = labelSize(role, font_size)
    local action = role == "action"
    local single = fitLabel(label, width, height, size, bold or action)
    if not action or single.face.orig_size >= size * 0.8 then return single end

    local best, half = nil, floor(height / 2)
    for seam in label:gmatch("() ") do
        local first, last = label:sub(1, seam - 1), label:sub(seam + 1)
        local a = fitLabel(first, width, half, size, true, true)
        local b = fitLabel(last, width, half, size, true, true)
        local common = math.min(a.face.orig_size, b.face.orig_size)
        if common > single.face.orig_size and (not best or common > best.size) then
            best = { first, last, size = common }
        end
    end
    if not best then return single end
    return { label = label, lines = {
        fitLabel(best[1], width, half, best.size, true, true),
        fitLabel(best[2], width, half, best.size, true, true),
    } }
end

local function roundedRect(bb, x, y, w, h, color, radius)
    local paint = BB.isColor8(color) and bb.paintRoundedRect or bb.paintRoundedRectRGB32
    paint(bb, x, y, w, h, color, radius)
end

local function segment(bb, x, y, x2, y2, ink)
    local steps = math.max(x2 - x, x - x2, y2 - y, y - y2)
    for at = 0, steps do
        bb:paintRect(rounded(x + (x2 - x) * at / steps) - 1,
            rounded(y + (y2 - y) * at / steps) - 1, 4, 4, ink)
    end
end

local function path(bb, x, y, ink, points)
    for i = 3, #points, 2 do
        segment(bb, x + points[i - 2], y + points[i - 1], x + points[i], y + points[i + 1], ink)
    end
end

local function drawIcon(bb, name, x, y, ink, shift)
    if name == "shift" then
        if shift then
            local top = shift == "caps" and -22 or -17
            for dy = 0, 19 do
                local half = math.max(1, dy)
                bb:paintRect(x - half, y + top + dy, 2 * half + 1, 1, ink)
            end
            bb:paintRect(x - 9, y + top + 20, 19, 15, ink)
            if shift == "caps" then bb:paintRect(x - 12, y + 19, 25, 4, ink) end
        else
            path(bb, x, y, ink, { 0,-17, 20,2, 9,2, 9,17, -9,17, -9,2, -20,2, 0,-17 })
        end
    elseif name == "hide" then
        path(bb, x, y, ink, { -24,-20, 24,-20, 24,7, -24,7, -24,-20 })
        for dx = -16, 16, 8 do
            bb:paintRect(x + dx - 1, y - 14, 4, 4, ink)
            bb:paintRect(x + dx - 1, y - 7, 4, 4, ink)
        end
        bb:paintRect(x - 10, y, 22, 3, ink)
        path(bb, x, y, ink, { -10,15, 0,23, 10,15 })
    elseif name == "backspace" then
        path(bb, x, y, ink, { -25,0, -11,-15, 23,-15, 23,15, -11,15, -25,0 })
        path(bb, x, y, ink, { -2,-7, 12,7 })
        path(bb, x, y, ink, { -2,7, 12,-7 })
    elseif name == "grave" then
        segment(bb, x - 8, y - 10, x + 7, y + 3, ink)
        segment(bb, x - 7, y - 11, x + 8, y + 2, ink)
    elseif name == "action" then
        path(bb, x, y, ink, { 18,-20, 18,7, -18,7 })
        path(bb, x, y, ink, { -7,-4, -18,7, -7,18 })
    else
        local direction = arrow_directions[name]
        local dx, dy = direction[1], direction[2]
        local tip_x, tip_y = x + dx * 18, y + dy * 18
        local head_x, head_y = x + dx * 6, y + dy * 6
        segment(bb, x - dx * 18, y - dy * 18, tip_x, tip_y, ink)
        segment(bb, head_x - dy * 12, head_y + dx * 12, tip_x, tip_y, ink)
        segment(bb, head_x + dy * 12, head_y - dx * 12, tip_x, tip_y, ink)
    end
end

local function paintLabel(bb, label, x, y, w, h, ink)
    if label.lines then
        local half = floor(h / 2)
        local inset = floor(math.max(0, half - label.lines[1].face.size - 7) / 2)
        paintLabel(bb, label.lines[1], x, y + inset, w, half, ink)
        paintLabel(bb, label.lines[2], x, y + half - inset, w, half, ink)
        return
    end
    local left = x + floor((w - label.width) / 2)
    local baseline = y + floor((h + label.cap) / 2)
    RenderText:renderUtf8Text(bb, left, baseline, label.face, label.label, true, label.bold, ink)
end

local function rect(bb, x, y, w, h, color)
    local paint = BB.isColor8(color) and bb.paintRect or bb.paintRectRGB32
    paint(bb, x, y, w, h, color)
end

local function share(canvas, label)
    local g = canvas.geometry
    local measure = fitLabel(label, g.unit * 4, g.pitch - 10, labelSize("action", canvas.setting), true)
    return math.min(0.5, math.max(0, (measure.width + 28) / g.unit - 1.75))
end

local function inside(d, p)
    local dx = math.max(0, d.x + radius - p.x, p.x - (d.x + d.w - radius))
    local dy = math.max(0, d.y + radius - p.y, p.y - (d.y + d.h - radius))
    return dx * dx + dy * dy <= radius * radius
end

local Face = Widget:extend{}
local function face(canvas, spec, cell)
    local kind = spec.kind
    local role = kind == "digit" and "digit" or kind == "action" and "action"
        or kind and "command" or "letter"
    local key = Face:new{ spec = spec, dimen = cell:copy(), colors = canvas.colors, shift = canvas.shift,
        w = cell.w, id = kind, icon = kind == "delete" and "backspace" or kind }
    if spec.label == "`" then
        -- A grave accent in the text face sits high and shrinks to a fleck.
        -- Give it the tilde's visual weight, with a clear downward slope.
        key.icon = "grave"
    else
        key.text = keyLabel(spec.label, role, cell.w - 10, cell.h - 20, canvas.setting, canvas.bold or kind == "layer")
    end
    return key
end

function Face:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    local color, spec = self.colors, self.spec
    local h = self.dimen.h - 10
    local primary = self.id == "action" and self.text and not spec.disabled
    roundedRect(bb, x + inset, y + inset, self.w - 2 * inset, h, primary and color.action or color.fill, radius)
    local ink = primary and color.action_ink
        or self.id == "hide" and spec.disabled and color.disabled_ink or color.ink
    if self.text then
        paintLabel(bb, self.text, x, y + 5, self.w, h, ink)
    elseif spec.label ~= false then
        drawIcon(bb, self.icon, x + floor(self.w / 2), y + 5 + floor(h / 2), ink, self.shift)
    end
end

local letters = { "hide", "layer", "space", "action" }
local symbols = { "hide", "layer", "left", "right", "space", "action" }
local padding = require("ui/size").padding.small

function Look.metrics(board)
    local wide = board.width > Screen:getHeight()
    local unit = math.min(wide and 140 or 120, floor(board.width / 10))
    local pitch = wide and 114 or 118
    if G_reader_settings:isTrue("keyboard_key_compact") then pitch = floor(pitch * .75) end
    return { pitch = pitch, unit = unit, left = floor((board.width - 10*unit)/2),
        height = 5*pitch + 20, grid = 10*unit, top = 10 }
end

function Look.start(canvas, action)
    local board = canvas.board
    local g = board._fern_grid
    canvas.geometry = g
    canvas.setting = G_reader_settings:readSetting("keyboard_key_font_size", 22)
    canvas.bold = G_reader_settings:isTrue("keyboard_key_bold")
    canvas.shift = not board.symbolmode and board.shiftmode and (board.release_shift and "once" or "caps")
    canvas.symbols = board.symbolmode
    canvas.bottom = canvas.symbols and symbols or letters
    board.key_padding = padding
    canvas.theme = Theme.resolved()
    canvas.colors = Look.colors(Screen:isColorEnabled())
    -- Keep controls stationary as the label or enabled state changes.
    if not g.share then
        g.share = action ~= "" and action ~= "⮠" and share(canvas, action) or 0
    end
end

function Look.cell(canvas, row, col, start)
    local g = canvas.geometry
    local units = 1
    if row == 4 and (col == 1 or col == 9) then units = 1.5 end
    if row == 5 then
        local kind = canvas.bottom[col]
        if kind == "layer" then units = 1.25
        elseif kind == "space" then units = 10 - start - 1.75 - g.share
        elseif kind == "action" then units = 1.75 + g.share end
    end
    local left = row == 3 and .5 or 0
    local x = g.left + floor((left + start)*g.unit + .5)
    local right = g.left + floor((left + start + units)*g.unit + .5)
    return Geom:new{ x = x, y = 10 + (row-1)*g.pitch, w = right-x, h = g.pitch }, start + units
end

function Look.face(canvas, key, row, col)
    local kind = row == 1 and "digit" or row == 5 and canvas.bottom[col]
    if row == 4 then
        if col == 1 then kind = "shift"
        elseif col == 9 then kind = "delete"
        elseif canvas.symbols and col == 7 then kind = "up"
        elseif canvas.symbols and col == 8 then kind = "down" end
    end
    local label = key.label
    if kind == "action" then
        if label == "⮠" then label = nil elseif label == "" then label = false end
    elseif kind == "space" then label = _("Space")
    elseif kind == "hide" or kind == "shift" and not canvas.symbols or kind == "delete" or kind == "left"
        or kind == "right" or kind == "up" or kind == "down" then label = nil end
    local spec = { kind = kind, label = label, disabled = key.enabled == false }
    if key[1] and key[1].free then key[1]:free() end
    key[1] = face(canvas, spec, key.cell)
end

function Look.paint(board, bb, x, y)
    local canvas = board[1][1]
    local theme = Theme.resolved()
    if theme ~= canvas.theme then
        canvas.theme = theme
        for name, value in pairs(Look.colors(Screen:isColorEnabled())) do canvas.colors[name] = value end
    end
    rect(bb, x, y, canvas.dimen.w, canvas.dimen.h, canvas.colors.ground)
    for _, key in ipairs(canvas) do
        local c, d = key.cell, key.dimen
        key:paintTo(bb, x + c.x, y + c.y)
        d.x, d.y, d.w, d.h = x + c.x, y + c.y, c.w, c.h
        if key.guarded then
            -- Deletion and submission require both contacts on the face.
            d.x, d.y, d.w, d.h = d.x + inset, d.y + inset, d.w - 2 * inset, d.h - 2 * inset
        end
    end
end

-- Half-open cells partition every seam. Give gaps to the adjacent character,
-- arrow or space. Two guarded faces cannot claim their shared gap.
local function at(row, x)
    for _, key in ipairs(row or {}) do
        if x >= key.cell.x and x < key.cell.x + key.cell.w then return key end
    end
end
function Look.hit(board, p)
    local g = board._fern_grid
    local x, y = p.x - board.dimen.x, p.y - board.dimen.y
    local r = floor((y - 10) / g.pitch) + 1
    local row = board.layout[r]
    local key = at(row, x)
    if not key or not key.guarded then return key end
    local d = key.dimen
    if p.x >= d.x and p.x < d.x + d.w and p.y >= d.y and p.y < d.y + d.h
        and inside(d, p) then return key end
    if p.y < d.y or p.y >= d.y + d.h then
        local other = at(board.layout[p.y < d.y and r - 1 or r + 1], x)
        if other and not other.guarded then return other end
    end
    if p.x < d.x + radius then return row[#row - 1] end
end

local function option(name, default)
    return G_reader_settings:readSetting("keyboard_key_" .. name, default)
end

-- Use the same centering and spacing as the native popup containers.
local function popupTarget(popup)
    local position = popup[1]
    local frame, parent = position[1], popup.parent_key
    local center = frame[1]
    local grid = center[1]
    local grid_size = grid:getSize()
    local inset = frame.bordersize + frame.padding
    local y = inset + floor((center.dimen.h - grid_size.h) / 2)
    for _, row in ipairs(grid) do
        local size = row:getSize()
        local x = inset + floor((center.dimen.w - grid_size.w) / 2) + floor((grid_size.w - size.w) / 2)
        for _, key in ipairs(row) do
            local key_size = key:getSize()
            if key._keyOrigHoldPanHandler then
                local target_x = parent.dimen.x + floor(parent.dimen.w / 2) - x - floor(key_size.w / 2)
                local target_y = parent.dimen.y + floor(parent.dimen.h / 2) - y
                    - floor((size.h - key_size.h) / 2) - floor(key_size.h / 2)
                return target_x, target_y
            end
            x = x + key_size.w
        end
        y = y + size.h
    end
end

-- Give the screen edge room by taking width only from its outside column.
-- Keep the original release guard if the column cannot give up enough room.
local function fitPopupEdge(popup)
    local frame = popup[1][1]
    local center = frame[1]
    local grid = center[1]
    local target_x = popupTarget(popup)
    local left = target_x < 0
    local overflow = left and -target_x or target_x + frame.dimen.w - Screen:getWidth()
    if overflow <= 0 then return end
    local column = left and 1 or 5
    local trim = overflow + 4
    if trim > floor(popup.parent_key.width * 0.32) then return end
    local resized = {}
    for _, row in ipairs(grid) do
        if row.resetLayout then
            local cell = row[column]
            if not resized[cell] and cell.width > 0 then
                resized[cell] = true
                cell.width = cell.width - trim
                if cell.dimen then
                    cell.dimen.w = cell.width
                    local content = cell[1][1]
                    content.dimen.w = content.dimen.w - trim
                end
            end
            row:resetLayout()
        end
    end
    grid:resetLayout()
    center.dimen.w = center.dimen.w - trim
    frame.dimen = frame:getSize()
end

local function anchorPopup(popup, board)
    local position, parent = popup[1], popup.parent_key
    local frame = position[1]
    local target_x, target_y = popupTarget(popup)
    local bottom = board.dimen.y + board.dimen.h
    position.dimen.x = math.max(0, math.min(target_x, Screen:getWidth() - frame.dimen.w))
    local min_y = target_y >= board.dimen.y and board.dimen.y or 0
    position.dimen.y = math.max(min_y, math.min(target_y, bottom - frame.dimen.h))
    if target_x ~= position.dimen.x or target_y ~= position.dimen.y then
        parent.ignore_key_release = true
    end
end

local function stylePopup(popup, board)
    local colors = board.colors
    local outer = popup[1][1]
    outer.background, outer.color, outer.radius = colors.ground, colors.ink, 13
    local labels = {}
    local size = rounded(labelSize("letter", option("font_size", 22)) * 1.25)
    local bold = option("bold")
    for _, row in ipairs(popup.layout) do
        for _, key in ipairs(row) do
            local frame = key[1]
            local w, h = key.width - 2 * frame.bordersize, key.height - 2 * frame.bordersize
            if key.label and key.label ~= "" then
                local label = fitLabel(key.label, w, h, size, bold, true)
                size = math.min(size, label.face.orig_size)
                labels[#labels + 1] = { key = key, w = w, h = h }
            end
        end
    end
    for _, item in ipairs(labels) do
        local key, w, h = item.key, item.w, item.h
        local frame = key[1]
        local label = fitLabel(key.label, w, h, size, bold, true)
        frame.background, frame.color, frame.radius = colors.fill, colors.ink, 9
        local paint = frame.paintTo
        function frame:paintTo(...)
            local selected = popup._fern_choice == key
            self.radius, self.inner_bordersize = selected and 0 or 9, selected and 3 or 0
            return paint(self, ...)
        end
        local center = frame[1]
        if center[1] then center[1]:free() end
        center[1] = WidgetContainer:new{
            dimen = Geom:new{ w = w, h = h },
            paintTo = function(self, bb, x, y)
                paintLabel(bb, label, x, y, self.dimen.w, self.dimen.h, colors.ink)
            end,
        }
    end
end

function Look.popup(board, popup, init, ...)
    local parent = popup.parent_key
    local w, h, ignore = parent.width, parent.height, parent.ignore_key_release
    parent.width, parent.height = rounded(w * 0.9), h - 8
    init(popup, ...)
    parent.width, parent.height, parent.ignore_key_release = w, h, ignore
    fitPopupEdge(popup)
    stylePopup(popup, board)
    anchorPopup(popup, board)
    -- Stock looks up dimen after paint. Use the fitted frame, even if
    -- a quick release closes the popup before its first paint.
    local position = popup[1]
    popup.dimen = position[1].dimen
    popup.dimen.x, popup.dimen.y = position.dimen.x, position.dimen.y
    popup.box = popup.dimen
end
return Look
