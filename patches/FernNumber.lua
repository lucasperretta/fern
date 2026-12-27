-- A tap on a step applies the native setting once. Only Set writes a draft.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok, W = pcall(function()
    return package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
end)
if not ok or type(W) ~= "table" or type(W.frame) ~= "function" or type(W.metrics) ~= "function"
        or type(W.primary) ~= "function" or type(W._row) ~= "function" then return nil end
local UI = require("ui/uimanager")
local Screen = require("device").screen
local _ = require("gettext")
local N = {}
local min, max, floor = math.min, math.max, math.floor

local function enabled(s)
    if type(s.enabled) == "function" then return s.enabled() end
    return s.enabled ~= false
end

local function index(f, v)
    for i, n in ipairs(f.values) do if n == v then return i end end
end

local function valid(f, n)
    if type(n) ~= "number" or n ~= n or n == math.huge or n == -math.huge then return false end
    if f.values then return index(f, n) ~= nil end
    return n >= f.min and n <= f.max
end

local function step(f, n, delta)
    if not valid(f, n) then return end
    if f.values then
        local i = index(f, n)
        if not i then return end
        return f.values[max(1, min(#f.values, i+delta))]
    end
    local inc = f.step or 1
    -- Keep fractional offsets already in the setting. Add decimal steps as
    -- integers when both operands can round-trip through that representation.
    local scale = 1
    for i = 0, 9 do
        local a, b = floor(n*scale+0.5), floor(inc*scale+0.5)
        if a/scale == n and b/scale == inc then
            return min(f.max, max(f.min, (a+delta*b)/scale))
        end
        scale = scale*10
    end
    return min(f.max, max(f.min, n+delta*inc))
end

local function display(f, n)
    return f.format and f.format(n) or tostring(n)
end

local function read(s)
    local v = s.get()
    if s.fields then return type(v) == "table" and { v[1], v[2] } or {} end
    return { v }
end

local function validValues(fields, values)
    for i, f in ipairs(fields) do
        if not valid(f, values[i]) then return false end
    end
    return true
end

local function write(s, v)
    if s.fields then s.set(v) else s.set(v[1]) end
end

local function id(name, i) return i == 1 and name or name..i end

function N.row(s)
    local fields = s.fields or { s }
    return W._row(function(row)
        local m, values = W.metrics("row"), read(s)
        local function changed(live)
            live = live or read(s)
            return live[1] ~= values[1] or live[2] ~= values[2]
        end
        row.changed = changed
        local usable = validValues(fields, values)
        local w = s.width or W.metrics().width
        local y = 0
        for i, f in ipairs(fields) do
            local current = values[i]
            local function change(delta)
                local latest = read(s)
                if changed(latest) then return row:refresh() end
                if not enabled(s) or not enabled(f) or not validValues(fields, latest) then return end
                local nextValue = step(f, current, delta)
                if not nextValue or current == nextValue or not valid(f, nextValue) then return end
                latest[i] = nextValue
                write(s, latest)
                if not row.closed then row:refresh() end
            end
            local active = usable and enabled(s) and enabled(f)
            local color = active and "ink" or "disabled"
            local valueWidth = f.valueWidth or m.value
            local start = w-2*(m.button+m.gap)-valueWidth
            local left = f.icon and m.icon+20 or 0
            local label = row:box(f.label, m.text, start-left-12, { bold = true, fg = color })
            local shown = valid(f, current) and display(f, current) or type(current) == "number" and tostring(current) or "–"
            local value = row:box(shown, m.label, valueWidth, { align = "center", fg = color })
            local h = max(m.height, label:getSize().h+12, value:getSize().h+18)
            row:rect(0, y, w, h, "paper")
            if f.icon then row:icon(f.icon, m.icon, 0, y+(h-m.icon)/2, active and "icon" or "disabled") end
            row:place(label, left, y+(h-label:getSize().h)/2)
            for _, d in ipairs({-1, 1}) do
                local x = d < 0 and start or w-m.button
                local to = step(f, current, d)
                local can = active and to ~= nil and to ~= current
                local sign = row:box(d < 0 and "−" or "+", m.sign, m.button-20,
                    { align = "center", fg = can and "ink" or "disabled" })
                row:rect(x, y+(h-m.face)/2, m.button, m.face, can and "step" or "rule", m.corner, m.line)
                row:place(sign, x+10, y+(h-sign:getSize().h)/2)
                row:target(id(d < 0 and "minus" or "plus", i), x, y, m.button, h,
                    function() change(d) end, can, f.hold or s.hold)
            end
            local x = start+m.button+m.gap
            row:place(value, x, y+(h-value:getSize().h)/2)
            if active then
                local length = min(valueWidth, row:textWidth(shown, m.label))
                row:rect(x+(valueWidth-length)/2, y+(h+value:getSize().h)/2+2, length, 2, "step")
            end
            row:target(id("value", i), x, y, valueWidth, h, function()
                if enabled(s) and enabled(f) then N.edit(s, row) end
            end, active)
            y = y+h
        end
        return w, y
    end, s.owner)
end

local function message(f, n)
    if f.values then
        if n then return _("Choose a listed value.") end
        local labels = {}
        for i, value in ipairs(f.values) do labels[i] = tostring(value) end
        return table.concat(labels, ", ")
    end
    if n and n > f.max then return _("This value should be %1 or less."):gsub("%%1", tostring(f.max)) end
    if n and n < f.min then return _("This value should be %1 or more."):gsub("%%1", tostring(f.min)) end
    return f.min.."–"..f.max
end

function N.edit(s, row)
    local fields, initial = s.fields or { s }, read(s)
    if not validValues(fields, initial) then return nil end
    local draft, fresh, resetValue = {}, {}, nil
    for i, f in ipairs(fields) do draft[i], fresh[i] = tostring(initial[i]), true end
    local function number(i)
        -- Do not lose precision in an untouched half of a pair.
        if fresh[i] then return initial[i] end
        if resetValue ~= nil then return resetValue end
        if s.fields then return draft[i] end
        if draft[i]:match("^%-?%d*%.?%d+$") then return tonumber(draft[i]) end
    end
    local function canSet()
        if not enabled(s) or (row and row.closed) then return false end
        local live, changed = read(s), false
        for i, f in ipairs(fields) do
            local n = number(i)
            if not valid(f, n) or live[i] ~= initial[i] then return false end
            if n ~= initial[i] then
                if not enabled(f) then return false end
                changed = true
            end
        end
        return changed
    end
    local function save()
        if not canSet() then return end
        local result = {}
        for i = 1, #fields do result[i] = number(i) end
        write(s, result)
        if row and not row.modal and not row.closed then row:refresh() end
    end
    -- Both halves share one draft. A keypad opened on either value changes
    -- only that draft, so backing out of the outer window loses both edits.
    local function paired(win, x, y, width, m, room)
        local start, each = y, floor(width/2)
        y = y+30
        local labels, resets, height, below = {}, {}, 0, 68
        for i, f in ipairs(fields) do
            labels[i] = win:box(f.label, m.text, each-12, { bold = true, align = "center" })
            labels[i] = win:limitText(labels[i], 260)
            height = max(height, labels[i]:getSize().h)
            if valid(f, f.default) then
                local label = _("Reset to %1"):gsub("%%1", function() return display(f, f.default) end)
                resets[i] = win:box(label, m.button, each-52, { align = "center" })
                below = max(below, 20+max(m.height, resets[i]:getSize().h+24))
            end
        end
        if s.help then
            local limit = room-30-28-height-24-m.pairHeight-below
            y = y+win:paragraph(s.help, x+8, y, width-16, limit, m.text, s.headings)+28
        end
        local by = y+height+24
        local bottom = by+m.pairHeight+below
        for i, f in ipairs(fields) do
            local cx = x+(i-1)*each+floor(each/2)
            win:place(labels[i], cx-floor(each/2)+6, y)
            local current = number(i)
            local function active() return not win.closed and enabled(s) and enabled(f) end
            local function replace(v)
                draft[i], fresh[i] = v, false
                win:refresh()
            end
            for _, d in ipairs({-1, 1}) do
                local v = step(f, current, d)
                local can = active() and v and v ~= current
                local left = cx+d*(m.pairValue/2+m.gap+m.height/2)-m.height/2
                local sign = win:box(d < 0 and "−" or "+", m.digit, m.height-20,
                    { align = "center", fg = can and "ink" or "disabled" })
                win:rect(left, by, m.height, m.pairHeight, "edge", m.corner, m.line)
                win:place(sign, left+10, by+(m.pairHeight-sign:getSize().h)/2)
                win:target(id(d < 0 and "minus" or "plus", i), left, by, m.height, m.pairHeight,
                    function() if active() then replace(v) end end, can,
                    f.hold or s.hold)
            end
            local vx = cx-m.pairValue/2
            local text = win:box(display(f, current), m.pairText, m.pairValue, { serif = true, align = "center" })
            win:place(text, vx, by+(m.pairHeight-text:getSize().h)/2)
            win:rect(vx, by+m.pairHeight-4, m.pairValue, 4, "accent")
            win:target(id("value", i), vx, by, m.pairValue, m.pairHeight, function()
                N.edit(setmetatable({ get = function() return number(i) end, set = replace,
                    enabled = active }, { __index = f }), win)
            end, active)
            local reset = resets[i]
            if reset and current == f.default then
                reset:free()
            elseif reset then
                local h = max(m.height, reset:getSize().h+24)
                local py = by+m.pairHeight+20
                win:rect(cx-each/2+8, py, each-16, h, "edge", m.corner, m.line)
                win:place(reset, cx-each/2+26, py+(h-reset:getSize().h)/2)
                win:target(id("reset", i), cx-each/2+8, py, each-16, h, function() replace(f.default) end, active)
            end
        end
        return bottom-start
    end
    local function body(win, x, y, width, m, room)
        local land = Screen:getWidth() > Screen:getHeight()
        local w = land and floor((width-44)/2) or width
        local top = y
        y = y+30
        local f = fields[1]
        local function key(k)
            local str = draft[1]
            if k == "clear" then str = ""
            elseif k == "special" then str = str == "-1" and "" or "-1"
            elseif k == "delete" then str = str:sub(1, -2)
            elseif k == "sign" then
                str = str:sub(1, 1) == "-" and str:sub(2) or "-"..str
            else
                if fresh[1] or (f.minusOne and str == "-1") then str = "" end
                if k == "." and str:find(".", 1, true) then return end
                if #str >= 16 then return end
                str = str..k
            end
            draft[1], fresh[1], resetValue = str, false, nil
            win:refresh()
        end
        local n = number(1)
        local bad = draft[1] ~= "" and not valid(f, n)
        -- Reserve both optional rows before the first tap. No digit, error,
        -- or Reset can move the keypad under the reader's finger.
        local outputWidth = w-floor(w*0.45)-32
        local size = min(m.output, floor(outputWidth / max(1, #draft[1]) * 1.45))
        local output = win:box(draft[1], size, outputWidth, { serif = true })
        local range = win:box(message(f), m.text, floor(w*0.45), { align = "right", fg = "muted", height = 100 })
        local h = m.output+16
        win:place(output, x+12, y)
        if range:getAllLineCount() > range:getVisLineCount() then
            range:free()
            h = 204
            win:paragraph(message(f), x+outputWidth+24, y, w-outputWidth-36, h, m.text)
        else
            win:place(range, x+w-range.width-12, y+h-range:getSize().h)
        end
        y = y+h+10
        win:rect(x, y, w, 6, bad and "ink" or "accent")
        y = y+28
        local invalid = _("Invalid value. Please enter a valid value.")
        local eh = 0
        local errors = { invalid, message(f, (f.min or 0)-1), (message(f, (f.max or 0)+1)) }
        for _, text in ipairs(errors) do
            local box = win:box(text, m.error, w-62)
            eh = max(eh, box:getSize().h+36)
            box:free()
        end
        if bad then
            local errorText = win:box(n and message(f, n) or invalid, m.error, w-62, { bg = "warning" })
            win:rect(x, y, w, eh, "warning")
            win:rect(x, y, 8, eh, "ink")
            win:place(errorText, x+32, y+(eh-errorText:getSize().h)/2)
        end
        y = y+eh+20
        if valid(f, f.default) then
            local label = _("Reset to %1"):gsub("%%1", function() return display(f, f.default) end)
            local reset = win:box(label, m.button, w-36, { align = "center" })
            local rh = max(m.height, reset:getSize().h+28)
            if n == f.default then
                reset:free()
            else
                win:rect(x, y, w, rh, "edge", m.corner, m.line)
                win:place(reset, x+18, y+(rh-reset:getSize().h)/2)
                win:target("reset", x, y, w, rh, function()
                    draft[1], fresh[1], resetValue = tostring(f.default), false, f.default
                    win:refresh()
                end)
            end
            y = y+rh+20
        end
        local px, py = land and x+w+44 or x, land and top+30 or y
        local extra = {}
        local decimal = (f.step or 1)%1 ~= 0 or initial[1]%1 ~= 0
        local negative = (f.min or 0) < 0
        for _, v in ipairs(f.values or {}) do
            decimal, negative = decimal or v%1 ~= 0, negative or v < 0
        end
        if decimal then table.insert(extra, ".") end
        if negative then table.insert(extra, f.minusOne and "special" or "sign") end
        local keys = { "1","2","3","4","5","6","7","8","9","clear","0","delete" }
        local labels = { clear = _("Clear"), sign = "±", special = f.minusOne }
        for _, k in ipairs(extra) do table.insert(keys, k) end
        for i, k in ipairs(keys) do
            local columns = i > 12 and #extra or 3
            local kw = floor((w-m.keyGap*(columns-1))/columns)
            local left = px+((i-1)%columns)*(kw+m.keyGap)
            local ky = py+floor((i-1)/3)*(m.key+m.keyGap)
            win:rect(left, ky, kw, m.key, "rule", m.corner, m.line)
            if k == "delete" then
                -- The bundled text faces lack the backspace glyph.
                local cx, cy = left+floor(kw/2), ky+floor(m.key/2)
                win:rect(cx-6, cy-17, 28, 4, "ink")
                win:rect(cx-6, cy+13, 28, 4, "ink")
                win:rect(cx+18, cy-15, 4, 30, "ink")
                for j = -15, 15 do win:rect(cx-22+math.abs(j), cy+j-2, 5, 4, "ink") end
                for j = -8, 8 do
                    win:rect(cx+4+j, cy+j-2, 4, 4, "ink")
                    win:rect(cx+4-j, cy+j-2, 4, 4, "ink")
                end
            else
                local text = win:box(labels[k] or k, labels[k] and 40 or m.digit, kw-24, { align = "center" })
                win:place(text, left+12, ky+(m.key-text:getSize().h)/2)
            end
            win:target(k, left, ky, kw, m.key, function() key(k) end)
        end
        return max(y, py+math.ceil(#keys/3)*(m.key+m.keyGap)-m.keyGap)+30-top
    end
    local win = W.frame{ title = s.label, parent = row, kind = s.fields and "pair" or "number", buildBody = s.fields and paired or body,
        actions = { { label = _("Cancel"), cancel = true, id = "cancel" }, W.primary(_("Set"), save, canSet) } }
    UI:show(win)
    return win
end

package.loaded.fern_number = N
return N
