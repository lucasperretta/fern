-- Stock dialogs drawn with Fern's shared window (FernWindow).
-- The stock dialog keeps its callbacks, fields and way out. This file only
-- decides how they look. Loaded by 2-fern-dialogs-shared.lua.
--
--   embed*       messages, questions and choices: a FernWindow view takes the
--                place of the stock frame, and runs the stock Button objects;
--   arrange      text fields: title, fields, options and buttons, above the
--                keyboard in both orientations;
--   viewer       the text viewer's header and pager;
--   prepare/dress, title, frame, steppers   the parts of the stock windows
--                that stay stock widgets, in FernWindow's sizes and colors.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local W = package.loaded.fern_window or dofile(dir .. "FernWindow.lua")
local Theme = package.loaded.kobo_theme
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local Screen = Device.screen
local floor, max, min = math.floor, math.max, math.min

local F = {}

-- ── Colors and type ─────────────────────────────────────────────────────
local palette = {}
local function tone(id, gray)
    local theme = Theme.resolved()
    if palette.theme ~= theme then palette = { theme = theme, colors = W.colors() } end
    if id == "white" then return Theme.color({ 255, 255, 255 }, false) end
    return Theme.color(palette.colors[id], not gray and Screen:isColorEnabled())
end
F.tone = tone

local function face(px, name)
    return Font:getFace(name or "cfont", max(8, floor(px * 100 / Screen:scaleBySize(100) + 0.5)))
end
F.face = face

-- A box, or its outline when `line` is given.
local function draw(bb, x, y, w, h, id, radius, line)
    local rgb, c = Screen:isColorEnabled(), tone(id)
    if line then
        local border = rgb and bb.paintBorderRGB32 or bb.paintBorder
        return border(bb, x, y, w, h, line, c, radius or 0)
    elseif (radius or 0) > 0 then
        local rounded = rgb and bb.paintRoundedRectRGB32 or bb.paintRoundedRect
        return rounded(bb, x, y, w, h, c, min(radius, floor(min(w, h) / 2)))
    end
    local rect = rgb and bb.paintRectRGB32 or bb.paintRect
    rect(bb, x, y, w, h, c)
end
F.draw = draw

-- Stock text boxes fill their background. On this form that is the window's
-- paper, for every box made while `onPaper` runs.
F.paper = 0
local initText = TextBoxWidget.init
if initText then
    function TextBoxWidget:init(...)
        if F.paper > 0 and not rawget(self, "bgcolor") then self.bgcolor = tone("paper") end
        return initText(self, ...)
    end
end
local function onPaper(fn, ...)
    F.paper = F.paper + 1
    local done, result = pcall(fn, ...)
    F.paper = F.paper - 1
    if not done then error(result, 0) end
    return result
end
F.onPaper = onPaper

-- Typing makes a field's text box anew, long after the form was built.
do
    local ok, Input = pcall(require, "ui/widget/inputtext")
    local make = ok and type(Input) == "table" and Input.initTextBox
    if make then
        function Input:initTextBox(...)
            local form = self.parent
            if type(form) == "table" and form._fern_width and not form.fullscreen then return onPaper(make, self, ...) end
            return make(self, ...)
        end
    end
end

-- Options and radio rows paint a box too, and a mark in the text's black.
local menu_icons, popup_icons = dir .. "kobo-menu-icons/ink/", dir .. "kobo-popup-icons/"
local CheckButton = require("ui/widget/checkbutton")
local function drawMark(option)
    local mark = option._checkmark
    if not (mark and mark.dimen and mark[1]) or option.checkable == false then return end
    local size = mark.dimen
    local side = max(20, min(40, size.w - 8, size.h - 4))
    local color = option.enabled == false and "disabled" or "selection"
    local check
    if option.checked and not option.radio then
        tone(color) -- the palette of now
        check = Theme.tintedIcon(menu_icons .. "check.svg", side - 8, palette.colors[color])
    end
    if mark[1].free then mark[1]:free() end
    mark[1] = require("ui/widget/widget"):new{
        getSize = function() return size end,
        free = function() if check then check:free() end end,
        paintTo = function(_w, bb, x, y)
            y = y + floor((size.h - side) / 2)
            draw(bb, x, y, side, side, color, option.radio and floor(side / 2) or 6, 3)
            if check then
                check:paintTo(bb, x + 4, y + 4)
            elseif option.checked then
                local dot = floor(side / 4)
                draw(bb, x + dot, y + dot, side - 2 * dot, side - 2 * dot, color, floor(side / 2))
            end
        end }
    mark._fern_color = color
end
local initOption = CheckButton.initCheckButton
if initOption then
    function CheckButton:initCheckButton(...)
        if F.paper > 0 and not rawget(self, "background") then
            self._fern_ground, self.background, self.bgcolor = true, tone("paper"), tone("paper")
        end
        local result = initOption(self, ...)
        if self._fern_ground then drawMark(self) end -- also after a tap
        if self.parent and self.parent._fern_fulltext and self._horizontalgroup then
            -- Keep the live check and its hold gesture on the whole row.
            local group = self._horizontalgroup
            group[1], group[2] = group[2], group[1]
            group:resetLayout()
        end
        return result
    end
end

local function landscape() return Screen:getWidth() > Screen:getHeight() end

-- ── What a button says and does ─────────────────────────────────────────
local function trim(text) return (text:gsub("^%s+", ""):gsub("%s+$", "")) end

local function label(button) return trim(tostring(button.text or "")) end

-- "Font size: 20" is a name, and its value stands at the right.
local function named(button)
    local text = label(button)
    if button._fern_value then
        local name, value = text:gsub("：", ":"):match("^(.-)%s*:%s*([^:]+)$")
        if name and name ~= "" then return name, value end
    end
    return text
end

local function live(button)
    if button.enabled_func then button:enableDisable(button.enabled_func() and true or false) end
    return button.enabled ~= false
end

local exits
local function isExit(button)
    if not exits then exits = { [_("Cancel")] = true, [_("Close")] = true, [_("Back")] = true } end
    return exits[label(button)] or false
end

-- Which answer of a row is the main one. Standing last is not enough: a way
-- to look around, a value or one of several equal answers is not.
local never, aside
local function isValue(text)
    if not never then
        never, aside = {}, {}
        for _i, name in ipairs({ "Next", "Previous", "Next result", "Previous result", "true", "false", "On", "Off",
            "No", "Info", "Information", "Help", "Default" }) do never[name], never[_(name)] = true, true end
        for _i, name in ipairs({ "Delete", "Delete all", "Remove", "Discard", "Abort", "Quit", "Stop", "Reset",
            "Turn off" }) do aside[_(name)] = true end
    end
    return never[text] or not text:find("[%a\128-\255]") or text == "→" or text == "←"
end
local function mainOf(row)
    local found
    for i, b in ipairs(row) do
        local text = label(b)
        if not (b.id == "close" or isExit(b) or isValue(text) or aside[text] and #row > 2) then
            if found then return end
            found = i
        end
    end
    return found == #row and row[found] or nil
end

-- A question's last answer is the main one beside nothing but a plain way
-- out. Otherwise only one that says so by itself, and only when no other
-- answer does: "Keep file / Delete file" and "Here / Everywhere" have none.
local plainly
local function answersIt(last, others)
    local text = label(last)
    if isValue(text) then return false end
    if #others == 1 and isExit(others[1]) then return true end
    if not plainly then
        plainly = {}
        for _i, name in ipairs({ "OK", "Save", "Apply", "Set", "Connect", "Open", "Download", "Resume", "Continue",
            "Update", "Upgrade now", "Install", "Add", "Create", "Restart now" }) do
            plainly[name], plainly[_(name)] = true, true
        end
    end
    for _i, b in ipairs(others) do if plainly[label(b)] then return false end end
    return plainly[text] or false
end

local function isShown(dialog) return not UIManager.isWidgetShown or UIManager:isWidgetShown(dialog) end

-- The stock Button's own action, without the mark stock draws on a tap: the
-- button itself is never painted.
local function press(view, button)
    if not live(button) then return end
    if button.callback then
        button.callback()
    elseif button.tap_input then
        button:onInput(button.tap_input)
    elseif button.tap_input_func then
        button:onInput(button.tap_input_func())
    end
    if button.checked_func and not button.no_refresh_checkmark and isShown(view.owner) then view:refresh() end
end

local function holdAction(button)
    if button.hold_callback then return button.hold_callback end
    if button.hold_input then return function() button:onInput(button.hold_input, true) end end
    if button.hold_input_func then return function() button:onInput(button.hold_input_func(), true) end end
end

-- ── Titles ──────────────────────────────────────────────────────────────
local function chars(text)
    local _, more = text:gsub("[\128-\191]", "")
    return #text - more
end

local LONGEST = 90 -- characters a serif title keeps readable
local STATEMENT = 60 -- the same for a message: two lines, or it is plain text

-- The same text, as long, without the marks that belong to a name: inside
-- quotes, after an initial, in a path or in a file's name.
local function hide(text) return (text:gsub("[%.%?!:]", "x")) end
local function hasFile(line) return line:find("%S/%S") or line:find("%f[%S]/") or line:find("[^%s%.]%.%d?%a%w+%f[^%w]") end
local function withoutNames(text)
    for _i, pair in ipairs({ { "“", "”" }, { "«", "»" }, { "„", "“" }, { "‘", "’" }, { '"', '"' } }) do
        text = text:gsub(pair[1] .. "[^\n]-" .. pair[2], hide)
    end
    text = (" " .. text .. " "):gsub("([%s%(])('[^\n]-')([^%w])", function(a, name, b) return a .. hide(name) .. b end):sub(2, -2)
    text = text:gsub("%f[%w]%u%.%s", function(initial) return initial:gsub("%.", "x") end)
    return (text:gsub("[^\n]+", function(line)
        if not hasFile(line) then return line end
        -- A path may follow a sentence. A bare file name can start anywhere.
        local from = line:match("()%f[%S]%S*/") or 1
        if line:sub(1, from - 1):find("%.%d?%a%w+%f[^%w]") then from = 1 end
        return line:sub(1, from - 1) .. hide(line:sub(from, -2)) .. line:sub(-1)
    end))
end
-- A title needs no period. A name keeps the one it ends with.
local function endless(head)
    if hasFile(head) then return head end
    return (head:gsub("([^%.])%.$", "%1"))
end

-- The short first line or sentence of a message, and what follows it.
-- `lines`: what the caller chose as title; only its lines part it.
function F.split(text, longest, lines)
    text = trim(text)
    if text:sub(1, 3) == "\239\191\177" then return nil, text end -- stock's bold markers count from the start
    local head, rest = text:match("^([^\n]+)\n%s*(.+)$")
    if not head and not lines then
        for stop in withoutNames(text):gmatch("()[%.%?!]%s+") do
            local before, after = text:sub(1, stop), trim(text:sub(stop + 1))
            -- "e.g. a book" and "v. 2" do not end a sentence.
            if chars(before) >= 12 and not after:match("^[%l%d%(]") then
                head, rest = before, after
                break
            end
        end
    elseif head and head:match("^[^:]+:%s+%S") and rest:match("^[^:\n]+:%s+%S") then
        head = nil -- a list of values
    end
    if not head or rest == "" or chars(head) > (longest or LONGEST) then return nil, text end
    head = trim(head)
    return ((lines and head or endless(head)):gsub("%s*:$", "")), rest
end

-- A question's title is the question. What explains it goes below.
function F.question(text, lines)
    text = trim(text)
    local from, marks = 1, withoutNames(text)
    while true do
        local stop = marks:find(lines and "%?%f[\n%z]" or "%?%f[%s%z\1]", from)
        if not stop and from <= #text and text:sub(-1) == "?" then stop = #text end
        if not stop then break end
        local before = marks:sub(1, stop)
        local start = 1
        for pos in before:gmatch("[\n%.!%?:]%s+()") do start = pos end
        for pos in before:gmatch("\n()") do start = max(start, pos) end
        local question = trim(text:sub(start, stop))
        if question ~= "" and chars(question) <= LONGEST then
            local rest = trim(trim(text:sub(1, start - 1)) .. "\n\n" .. trim(text:sub(stop + 1)))
            return question, rest ~= "" and rest or nil
        end
        from = stop + 1
    end
    local head, rest = F.split(text, nil, lines)
    if head then return head, rest end
    if chars(text) <= LONGEST and not text:find("\n") then return lines and text or endless(text) end
    return nil, text
end

-- ── The view ────────────────────────────────────────────────────────────
local windowBuild
local function build()
    if not windowBuild then windowBuild = W.frame{}.build end
    return windowBuild
end

local function pageKey(key, name)
    local group = Device.input and Device.input.group
    return group and group[name] and key:match({ group[name] }) and true or false
end

-- Everything the drawing depends on that a caller can change in place.
local function signature(view)
    local dialog, parts = view.owner, {}
    parts[1], parts[2] = tostring(dialog.text), tostring(dialog.title)
    for _i, row in ipairs(view.rows()) do
        for _j, b in ipairs(row) do
            parts[#parts + 1] = label(b) .. (live(b) and "+" or "-")
                .. (b.checked_func and b.checked_func() and "x" or "")
        end
    end
    for _i, widget in ipairs(view.hosted or {}) do parts[#parts + 1] = tostring(widget:getSize().h) end
    return table.concat(parts, "\0")
end

-- ── Arrow keys ──────────────────────────────────────────────────────────
-- Stock's FocusManager moves among the stock buttons and marks the chosen one
-- on its frame, which isn't painted here: the view paints a line around it.
local function chooser(dialog)
    local keys = dialog.layout and dialog or dialog._fern_table
    return keys and keys.layout and keys.getFocusItem and keys or nil
end

local function choose(keys, button)
    local old, x, y = keys:getFocusItem(), keys:getFocusableWidgetXY(button)
    if not x or old == button then return end
    if old and old.frame and old.frame.invert then old.frame.invert, button.frame.invert = false, true end
    keys.selected.x, keys.selected.y = x, y
end

-- The keys go through the buttons as they are drawn, and only those. A window
-- with other widgets among them keeps stock's order. A sheet that stands for
-- a stock dialog (spec.keys) shows its choice from the start: not stock's
-- first button, which may be "Delete" or a Cancel that isn't drawn.
local function inOrder(dialog, view)
    local keys = chooser(dialog)
    if not keys then return end
    local layout, known, count = {}, {}, 0
    for _i, row in ipairs(view.rows()) do
        for _j, b in ipairs(row) do known[b] = "stock" end
    end
    for _i, line in ipairs(view.lines) do
        local row = {}
        for j, b in ipairs(line) do
            row[j] = rawget(b, "_fern_real") or b
            known[row[j]], count = "drawn", count + 1
        end
        layout[#layout + 1] = row
    end
    for _i, row in ipairs(keys.layout) do
        for _j, item in ipairs(row) do
            if not known[item] then return end
            if known[item] == "drawn" then count = count - 1 end
        end
    end
    if count ~= 0 or #layout == 0 then return end
    local before = keys:getFocusItem()
    local chosen = before
    if view.spec.keys and not view.started then
        view.started, chosen = true, layout[1][1]
        for _i, row in ipairs(layout) do -- a check marks the value in force
            if row[1] == view.spec.keys then chosen = row[1] end
        end
    end
    keys.layout = layout
    local x, y = keys:getFocusableWidgetXY(chosen)
    keys.selected.x, keys.selected.y = x or 1, y or 1
    if view.spec.keys and Device:hasDPad() then
        if before and before.frame then before.frame.invert = false end
        keys:getFocusItem().frame.invert = true
    end
end

-- The chosen row is on the page that shows: the page follows the arrow keys,
-- and the choice follows a page turned another way.
local function showChosen(view, dialog)
    local keys = view.pages and chooser(dialog)
    local chosen = keys and keys:getFocusItem()
    if not chosen then return end
    local function on(list)
        for _i, line in ipairs(list) do
            for _j, b in ipairs(line) do if (rawget(b, "_fern_real") or b) == chosen then return true end end
        end
    end
    local page = view.pages[dialog._fern_row_page]
    if not on(page) then
        local other
        for i, list in ipairs(view.pages) do if on(list) then other = i end end
        if other and view.chosen and view.chosen ~= chosen then
            dialog._fern_row_page = other
            view:layout()
        elseif other then
            chosen = rawget(page[1][1], "_fern_real") or page[1][1]
            choose(keys, chosen)
        end
    end
    view.chosen = chosen
end

-- options: describe(view) returns a FernWindow spec, back() leaves the dialog
-- as a tap outside does, rows() lists the live stock buttons, native is the
-- stock content other code may still reach.
local function newView(dialog, movable, options)
    local shape = build()
    local view
    view = W._row(function(self)
        if not self.rows then
            self.rows = options.rows
            self.hosted = options.hosted
        end
        for i = #self, 1, -1 do self[i] = nil end
        self[1] = options.native
        self.painted, self.lines, self.pages = {}, {}, nil
        self.signature = signature(self)
        self.stale = nil
        self.spec = options.describe(self)
        self.scroll = nil
        local w, h = shape(self)
        for _i, c in ipairs(self.controls) do
            -- The answer itself, not only the way out.
            if c.id == "leave" then c.run = self.leave end
        end
        local foot = {}
        for i, a in ipairs(self.spec.actions or {}) do
            local c = a.button and self:control(a.id or a.primary and "primary" or "action" .. i)
            if c then
                self.painted[#self.painted + 1] = { button = a.button, x = c.x, y = c.y, w = c.w, h = c.h, outside = true }
                foot[#foot + 1] = a.button
            end
        end
        if #foot > 0 then self.lines[#self.lines + 1] = foot end
        inOrder(dialog, self)
        -- A message its caller fills anew while it is open gets no smaller:
        -- nothing would paint what was around it.
        local area = options.steady and #(self.spec.actions or {}) == 0 and dialog._fern_area
        if area and area.screen_w == Screen:getWidth() then
            local same = w == area.w or self.spec.compact and h == area.h
            if same and (w < area.w or h < area.h) then
                w, h = max(w, area.w), max(h, area.h)
                for i = 1, 2 do self.items[i].w, self.items[i].h = w, h end -- the window's paper and its line
            end
        end
        return w, h
    end, dialog)
    function view.close() return true end -- the stock callback closes the dialog
    function view.onBack()
        if movable.resetEventState then movable:resetEventState() end
        options.back(view)
        return true
    end
    function view.changed() return view.stale or signature(view) ~= view.signature end
    function view:getSize()
        if self.screen_w ~= Screen:getWidth() or self.screen_h ~= Screen:getHeight()
                or self.theme ~= Theme.resolved() or self.rgb ~= Screen:isColorEnabled() or self.changed() then
            self:layout()
        end
        if movable.dimen then movable.dimen.w, movable.dimen.h = self.dimen.w, self.dimen.h end
        return self.dimen
    end
    function view:refresh()
        local old = self.dimen:copy()
        self:layout()
        local moved = old.w ~= self.dimen.w or old.h ~= self.dimen.h
        if moved then dialog._fern_area = nil end -- every window is painted again
        UIManager:setDirty(moved and "all" or dialog, function() return "ui", old:combine(self.dimen) end)
    end
    -- Stock frees a dialog's widgets and builds or shows it again.
    function view:free()
        self:clearItems()
        self.stale = true
    end
    function view:onCloseWidget()
        dialog._fern_area = nil
        self:free()
    end
    function view:onShow() end
    function view:onSuspend() end
    function view:onKeyPress(key)
        for name, id in pairs({ PgFwd = "next", PgBack = "prev" }) do
            if pageKey(key, name) then
                local c = self:control(id) or self:control("rows_" .. id)
                if c then return self:activate(c.id) end
            end
        end
        -- A question's stock buttons hear no keys here: they move the choice.
        local keys = chooser(dialog)
        if keys and keys ~= dialog then return keys:onKeyPress(key) end
    end
    function view:onKeyRepeat(key)
        if (pageKey(key, "PgFwd") or pageKey(key, "PgBack"))
            and (self:control("next") or self:control("rows_next")) then return true end
    end
    function view:onGesture(ev)
        local d = self.dimen
        local x, y = ev.pos.x - d.x, ev.pos.y - d.y
        if ev.ges == "hold_release" and self.held then
            self.held = nil
            return true
        end
        if x < 0 or y < 0 or x >= d.w or y >= d.h then return end
        if ev.ges == "swipe" then
            local to = require("ui/bidi").flipDirectionIfMirroredUILayout(ev.direction)
            to = (to == "west" or to == "north") and "next" or (to == "east" or to == "south") and "prev"
            local c = to and (self:control(to) or self:control("rows_" .. to))
            if not c then return end
            if movable.resetEventState then movable:resetEventState() end
            return self:activate(c.id)
        end
        if ev.ges ~= "tap" and ev.ges ~= "hold" then return end
        for _i, c in ipairs(self.controls) do
            if x >= c.x and y >= c.y and x < c.x + c.w and y < c.y + c.h then
                local on = c.enabled
                if type(on) == "function" then on = on() end
                if ev.ges == "hold" then
                    if c.hold and (on ~= false or c.always) then
                        self.held = true
                        c.hold()
                    elseif c.button then
                        self.held = true
                    end
                    return self.held
                end
                if movable.resetEventState then movable:resetEventState() end
                if on ~= false then c.run() end
                return true
            end
        end
        -- A tap beside the arrows of a long text must not close it.
        if ev.ges == "tap" and self:control("next") then return true end
    end
    local paint = view.paintTo
    function view:paintTo(bb, x, y)
        self:getSize()
        showChosen(self, dialog)
        paint(self, bb, x, y)
        -- Smaller than it was, painted by a caller: the rest is still there.
        local d, area = self.dimen, dialog._fern_area
        if area and area.screen_w == Screen:getWidth() and (area.w > d.w or area.h > d.h) then
            UIManager:nextTick(function() if isShown(dialog) then UIManager:setDirty("all", "ui", area) end end)
        end
        dialog._fern_area = Geom:new{ x = d.x, y = d.y, w = d.w, h = d.h }
        dialog._fern_area.screen_w = Screen:getWidth()
        -- Callers place their next window beside the button that opened it.
        local all
        for _i, part in ipairs(self.painted) do
            local place = Geom:new{ x = x + part.x, y = y + part.y, w = part.w, h = part.h }
            local b = part.button
            b = rawget(b, "_fern_real") or b
            b.dimen = place
            if b[1] then b[1].dimen = place end
            if b.frame and b.frame.invert then -- chosen with the arrow keys
                local out = part.outside and 8 or -6
                draw(bb, place.x - out, place.y - out, place.w + 2 * out, place.h + 2 * out, "ink", 12 + max(0, out), 4)
            end
            all = all and all:combine(place) or place
        end
        if dialog.buttontable then dialog.buttontable.dimen = all end
    end
    local getSize = movable.getSize
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    function movable:getSize()
        local w, h = Screen:getWidth(), Screen:getHeight()
        local center = dialog[1]
        if (w ~= screen_w or h ~= screen_h) and center and center[1] == self and center.dimen then
            -- Stock centers using the movable's cached size before the view paints.
            -- Update both sizes before stock computes the first position after a turn.
            if center.dimen.w == screen_w then center.dimen.w = w end
            if center.dimen.h == screen_h then center.dimen.h = h end
            screen_w, screen_h = w, h
            local tap = dialog.ges_events and dialog.ges_events.TapClose
            local range = tap and tap[1] and tap[1].range
            if type(range) == "table" then range.w, range.h = w, h end
            return view:getSize()
        end
        return getSize(self)
    end
    movable[1] = view
    if movable.dimen then movable.dimen = nil end
    return view
end

-- Take over the button's own refresh: callers change a label and ask the
-- button to show it.
local function follow(view, button)
    button.refresh = function() if isShown(view.owner) then view:refresh() end end
end

local function action(view, button, primary)
    follow(view, button)
    return { label = label(button), primary = primary or nil, button = button,
        enabled = function() return live(button) end, run = function() press(view, button) end }
end

-- The answer that changes nothing. A window with one needs no × of its own.
local function leaving(view, button)
    local answer = action(view, button)
    answer.cancel, answer.id, view.leave = true, "leave", answer.run
    return answer
end

-- Each footer button needs room for its longest word. The main one is bold.
local function fits(view, list, width, m)
    if #list > 3 then return false end
    local each = floor((width - (#list - 1) * m.gap) / #list) - 36
    for _i, a in ipairs(list) do
        for word in a.label:gmatch("%S+") do
            local width = view:textWidth(word, m.button)
            if a.primary then
                local bold = TextWidget:new{ text = word, face = face(m.button, "tfont") }
                width = max(width, bold:getSize().w)
                bold:free()
            end
            if width > each then return false end
        end
    end
    return true
end

-- Answers that don't stand side by side: FernWindow's buttons, one to a line.
local function stackOf(self, list, inner, m)
    local parts, height = {}, m.top + m.bottom - m.gap
    for i, a in ipairs(list) do
        local on = live(a.button)
        local filled = a.primary and on
        local box = self:box(a.label, m.button, inner - 36, { align = "center", bold = a.primary,
            bg = filled and "fill" or "paper", fg = filled and "white" or on and "ink" or "disabled" })
        parts[i] = { action = a, box = box, on = on, filled = filled, h = max(m.height, box:getSize().h + 28) }
        height = height + parts[i].h + m.gap
    end
    return parts, height
end
local function drawStack(self, parts, x, y, inner, m)
    y = y + m.top
    for i, part in ipairs(parts) do
        local a, h = part.action, part.h
        if part.filled then self:rect(x, y, inner, h, "fill", m.corner)
        else self:rect(x, y, inner, h, part.on and "edge" or "rule", m.corner, m.line) end
        self:place(part.box, x + 18, y + (h - part.box:getSize().h) / 2)
        self:target(a.id or a.primary and "primary" or "action" .. i, x, y, inner, h, a.run, a.enabled)
        self.painted[#self.painted + 1] = { button = a.button, x = x, y = y, w = inner, h = h, outside = true }
        self.lines[#self.lines + 1] = { a.button }
        y = y + h + m.gap
    end
end

-- ── Rows ────────────────────────────────────────────────────────────────
local icon_of
-- A button that is only a sign: an icon without text, or stock's heavy − and +.
local signs = { ["\u{2796}"] = "minus", ["\u{2795}"] = "plus" }
local function isSign(button) return label(button) == "" or signs[label(button)] ~= nil end
local function rowIcon(button)
    if signs[label(button)] then return menu_icons .. signs[label(button)] .. ".svg" end
    if button.icon then return require("ui/widget/iconwidget"):new{ icon = button.icon }.file end
    if not icon_of then
        icon_of = {}
        for name, texts in pairs({
            trash = { "Delete", "Remove", "Remove all", "Delete all", "Delete download", "Delete image", "Reset" },
            pen = { "Rename", "Edit", "Edit name", "Edit note", "Rename folder", "Rename file" },
            copy = { "Copy", "Copy all" },
            plus = { "New folder", "Add", "Add note", "Paste", "New", "Upload" },
            folder = { "Show folder", "Folder", "Choose folder", "Set as HOME folder", "Set as download folder",
                "Folder shortcuts", "Current folder" },
            info = { "Book information", "Information", "Info", "File information", "Folder information" },
            book = { "Open", "Read", "Set as book cover" },
            sleep = { "Set as wallpaper" },
            search = { "View", "Search", "Find" },
            download = { "Download" },
            refresh = { "Refresh", "Reload", "Update" },
            gear = { "Settings" },
            setting = { "Update with current settings" },
        }) do
            for _i, text in ipairs(texts) do icon_of[_(text)] = menu_icons .. name .. ".svg" end
        end
    end
    return icon_of[(label(button):gsub("…$", ""):gsub("%s+$", ""))]
end

-- A page of arrows and its number, for rows. FernWindow pages its own text.
local function rowPager(self, x, y, width, page, pages, turn)
    local count = page .. " / " .. pages
    local cw = max(110, self:textWidth(count, 33) + 10)
    local center = x + floor(width / 2)
    local box = self:box(count, 33, cw, { align = "center", fg = "muted" })
    self:place(box, center - cw / 2, y + (96 - box:getSize().h) / 2)
    for i, delta in ipairs({ -1, 1 }) do
        local to = page + delta
        local on = to >= 1 and to <= pages
        local px = center + delta * (cw / 2 + 52) - 48
        local mark = self:box(i == 1 and "←" or "→", 46, 96, { align = "center", fg = on and "muted" or "disabled" })
        self:place(mark, px, y + (96 - mark:getSize().h) / 2)
        self:target(i == 1 and "rows_prev" or "rows_next", px, y, 96, 96, function() turn(to) end, on)
    end
end

local ROW, PAGER = 108, 108
local CELL, SIDE = 96, 14 -- the narrowest cell, and the space beside its text

-- Rows a caller laid out itself: it gave a width, or a button is only an icon.
local function keeps(row)
    for _i, b in ipairs(row) do if b._fern_asked or isSign(b) then return true end end
end

-- Stock rows of one button are rows here. A pair becomes two rows while the
-- list stays short, else two cells of one row.
local function flatten(rows, most)
    local single, count, lines = true, 0, {}
    for _i, row in ipairs(rows) do
        count = count + (#row <= 2 and #row or 1)
        if #row > 1 then single = false end
    end
    for _i, row in ipairs(rows) do
        if (single or count <= most) and #row <= 2 and not keeps(row) then
            for _j, b in ipairs(row) do lines[#lines + 1] = { b } end
        else
            local line = {}
            for j, b in ipairs(row) do line[j] = b end
            lines[#lines + 1] = line
        end
    end
    return lines
end

local function hasIcon(lines)
    for _i, line in ipairs(lines) do
        if #line == 1 and (rowIcon(line[1]) or line[1].background) then return true end
    end
    return false
end

-- What a cell needs so that no word breaks inside it.
local function leastWidth(self, b, size)
    local widest = 0
    for word in label(b):gmatch("%S+") do widest = max(widest, self:textWidth(word, size)) end
    return max(CELL, math.ceil(widest) + 2 * SIDE + (b.checked_func and 64 or 0))
end

-- The widths the caller asked for count, and the others share the rest. Nil
-- when the cells can't stand side by side.
local function cellWidths(self, line, inner, m)
    if #line == 1 then return { inner } end
    local widths, least, open, free = {}, {}, {}, inner
    for j, b in ipairs(line) do
        least[j] = leastWidth(self, b, m.text)
        if b._fern_asked then
            widths[j] = max(b._fern_asked, least[j])
            free = free - widths[j]
        else
            open[#open + 1] = j
        end
    end
    local again = true
    while again do
        again = false
        for i = #open, 1, -1 do
            local j = open[i]
            if least[j] > floor(free / #open) then
                widths[j], free, again = least[j], free - least[j], true
                table.remove(open, i)
            end
        end
    end
    if free < 0 then return end
    local sharing = #open > 0 and open or nil
    for j = 1, #line do
        if not sharing then widths[j] = widths[j] + floor(free / #line)
        elseif not widths[j] then widths[j] = floor(free / #open) end
    end
    return widths
end

local function rowLines(self, rows, inner, m)
    local most = landscape() and 6 or 8
    local lines = {}
    for _i, line in ipairs(flatten(rows, most)) do
        line.widths = cellWidths(self, line, inner, m)
        if line.widths then
            lines[#lines + 1] = line
        elseif keeps(line) and #line * CELL <= inner then
            line.widths = {}
            for j = 1, #line do line.widths[j] = floor(inner / #line) end
            lines[#lines + 1] = line
        else
            for _j, b in ipairs(line) do lines[#lines + 1] = { b, widths = { inner } } end
        end
    end
    local icons = hasIcon(lines)
    for _i, line in ipairs(lines) do
        line.height, line.boxes = ROW, {}
        for j, b in ipairs(line) do
            local width, alone = line.widths[j], #line == 1
            local on, checked = live(b), b.checked_func and b.checked_func() and true or false
            local text, value = named(b)
            local first = alone or j == 1 and b.align == "left" -- in line with the rows above and below
            local left, right = first and (icons and 78 or 0) or SIDE, alone and 0 or SIDE
            if checked or b._fern_opens or b._fern_switch then right = 64 end
            if alone then -- the levels of a tree
                local spaces = tostring(b.text or ""):match("^%s*")
                if spaces ~= "" then
                    left = left + min(floor(width / 3), self:textWidth(spaces .. "|", m.text) - self:textWidth("|", m.text))
                end
            end
            local shown
            if value then
                local vw = min(floor(width / 2), self:textWidth(value, 33) + 6)
                shown = self:box(value, 33, vw, { align = "right", fg = on and "muted" or "disabled" })
                right = right + vw + 8
            end
            local box = self:box(text, m.text, max(40, width - left - right), {
                align = not first and #line > 2 and "center" or "left",
                bg = checked and not b._fern_switch and "tint" or "paper", fg = on and "ink" or "disabled" })
            line.boxes[j] = { box = box, value = shown, left = left, right = right, checked = checked, on = on }
            line.height = max(line.height, box:getSize().h + 40)
        end
    end
    return lines, most
end

local function pagesOf(lines, most, room, whole)
    local total = 0
    for _i, line in ipairs(lines) do total = total + line.height end
    if total <= room and (whole or #lines <= most + 2) then return { lines }, total end
    local pages, used, tallest = { {} }, 0, 0
    for _i, line in ipairs(lines) do
        local page = pages[#pages]
        if #page > 0 and (#page >= most or used + line.height > room - PAGER) then
            page, used = {}, 0
            pages[#pages + 1] = page
        end
        page[#page + 1] = line
        used = used + line.height
        tallest = max(tallest, used)
    end
    return pages, tallest + (#pages > 1 and PAGER or 0)
end

local function drawRows(self, content, x, y, inner, m)
    local dialog, lines = self.owner, content.lines
    local pages, height = content.pages, content.height
    self.pages = pages
    for _i, list in ipairs(pages) do
        for _j, line in ipairs(list) do self.lines[#self.lines + 1] = line end
    end
    local page = dialog._fern_row_page
    if not page then
        page = 1
        for i, list in ipairs(pages) do
            for _j, line in ipairs(list) do
                if line.boxes[1].checked and not line[1]._fern_switch and page == 1 then page = i end
            end
        end
    end
    page = max(1, min(page, #pages))
    dialog._fern_row_page = page
    local shown = {}
    local top = y
    for i, line in ipairs(pages[page]) do
        shown[line] = true
        if i > 1 then self:rect(m.edge, top - 1, inner + 2 * m.inset, 2, "rule") end
        local left = x
        for j, b in ipairs(line) do
            local part, width = line.boxes[j], line.widths[j]
            local alone = #line == 1
            if b._fern_switch and alone then -- on or off by itself, not one of a list
                self:rect(x + inner - 44, top + (line.height - 40) / 2, 40, 40, part.on and "selection" or "disabled", 6, 3)
                if part.checked then
                    self:icon(menu_icons .. "check.svg", 32, x + inner - 40, top + (line.height - 32) / 2, "selection")
                end
            elseif part.checked then
                self:rect(alone and m.edge or left, top + (i > 1 and 1 or 0), alone and inner + 2 * m.inset or width,
                    line.height - 1, "tint")
                self:icon(menu_icons .. "check.svg", 44, left + width - 48 - (alone and 0 or 8),
                    top + (line.height - 44) / 2, "selection")
            elseif b._fern_opens and alone then
                self:icon(menu_icons .. "arrow.svg", 44, x + inner - 48, top + (line.height - 44) / 2, "muted")
            end
            if part.value then
                self:place(part.value, left + width - part.right + 8, top + (line.height - part.value:getSize().h) / 2)
            end
            if j > 1 then self:rect(left, top + 18, 2, line.height - 36, "rule") end
            local only = isSign(b)
            local icon = (alone or only) and rowIcon(b)
            if b.background and alone then
                table.insert(self.items, { x = left, y = floor(top + (line.height - 48) / 2), w = 48, h = 48,
                    color = b.background, radius = 10 })
                self:rect(left, top + (line.height - 48) / 2, 48, 48, "edge", 10, 2)
            elseif icon then
                self:icon(icon, 46, only and left + (width - 46) / 2 or left + 2, top + (line.height - 46) / 2,
                    part.on and "icon" or "disabled")
            end
            if only then
                part.box:free()
            else
                self:place(part.box, left + part.left, top + (line.height - part.box:getSize().h) / 2)
            end
            local id = "row" .. #self.controls + 1
            local tx = alone and m.edge or left
            local tw = alone and inner + 2 * m.inset or width
            self:target(id, tx, top, tw, line.height, function() press(self, b) end,
                function() return live(b) end, holdAction(b))
            local c = self.controls[#self.controls]
            c.button, c.always = b, b.allow_hold_when_disabled
            follow(self, b)
            self.painted[#self.painted + 1] = { button = b, x = tx, y = top, w = tw, h = line.height }
            left = left + width
        end
        top = top + line.height
    end
    for _i, line in ipairs(lines) do
        if not shown[line] then
            for _j, part in ipairs(line.boxes) do
                part.box:free()
                if part.value then part.value:free() end
            end
        end
    end
    if #pages > 1 then
        self:rect(m.edge, y + height - PAGER - 1, inner + 2 * m.inset, 2, "rule")
        rowPager(self, x, y + height - PAGER + 6, inner, page, #pages, function(to)
            dialog._fern_row_page = to
            self:refresh()
        end)
    end
    return height
end

-- A stock widget drawn in place. The window never frees it: its owner does.
local function host(self, widget, x, y)
    self[#self + 1] = widget
    self:place({ getSize = function() return widget:getSize() end,
        paintTo = function(_p, bb, px, py) widget:paintTo(bb, px, py) end }, x, y)
end

-- content: head (a title FernWindow would put a × beside), sub, text, rows,
-- hosted (stock widgets), stack (answers one below the other).
local function body(content)
    return function(self, x, y, inner, m, room)
        local start = y
        if content.head then
            local title = self:limitText(self:box(content.head, m.title, inner - 4, { serif = true, bold = true }), 240)
            local h = max(m.head, title:getSize().h + 44)
            self:place(title, x + 2, y + (h - title:getSize().h) / 2)
            y = y + h
            self:rect(m.edge, y - m.line, inner + 2 * m.inset, m.line, "line")
        end
        local lines, most = {}, 0
        local above = content.sub or content.text or content.hosted
        local need = 0
        if content.rows then
            lines, most = rowLines(self, content.rows, inner, m)
            for _i, line in ipairs(lines) do need = need + line.height end
        end
        local stack
        if content.stack then stack, need = stackOf(self, content.stack, inner, m) end
        local hosted = 0
        for _i, widget in ipairs(content.hosted or {}) do
            if widget.initCheckButton and not widget._fern_ground then -- its caller made it outside the window
                onPaper(function() widget:initCheckButton(widget.checked) end)
            end
            hosted = hosted + widget:getSize().h + 14
        end
        -- A caller's own content can't shrink: the space around it does.
        local tight = hosted > 0 and y - start + hosted + 2 * 26 > room
        local pad = tight and 0 or 26
        self.tight = tight
        if above then y = y + pad end
        if content.sub then
            local sub = self:box(content.sub, 32, inner - 16, { fg = "muted" })
            self:place(sub, x + 8, y)
            y = y + sub:getSize().h + pad
        end
        if content.text then
            local left = room - (y - start) - hosted - pad
            local limit = max(floor(left / 2), left - need)
            if content.rows and limit < left then limit = max(300, min(limit, left - 2 * ROW - PAGER)) end
            y = y + self:paragraph(content.text, x + 8, y, inner - 16, limit, m.text, content.headings) + pad
        end
        for _i, widget in ipairs(content.hosted or {}) do
            host(self, widget, x + 8, y)
            y = y + widget:getSize().h + (tight and 0 or 14)
            if widget.separator then self:rect(x, y - 8, inner, 2, "rule") end
        end
        if content.rows then
            if above then self:rect(m.edge, y - 1, inner + 2 * m.inset, 2, "rule") end
            content.lines = lines
            -- A menu beside its button shows every row that fits.
            content.pages, content.height = pagesOf(lines, most, room - (y - start), self.owner.anchor ~= nil)
            y = y + drawRows(self, content, x, y, inner, m)
            -- The last row clears the window's round corners.
            if not content.footer then y = y + 14 end
        end
        if stack then
            drawStack(self, stack, x, y, inner, m)
            y = y + need
        end
        return y - start - (tight and content.footer and 10 or 0) -- FernWindow adds 24 above the buttons
    end
end

-- ── Messages ────────────────────────────────────────────────────────────
local function waits(dialog)
    if dialog.timeout or dialog.dismissable == false or dialog.fern_close == false then return true end
    return dialog.fern_close == nil and (dialog.text:match("…%s*$") or dialog.text:match("%.%.%.%s*$")) ~= nil
end

-- Stock says "Searching… (tap to cancel)". Here a button says it.
local stops
local function stoppable(text)
    if not stops then
        stops = {}
        for _i, message in ipairs({ "Searching… (tap to cancel)", "Downloading… (tap to cancel)",
            "Loading high-res image… (tap to cancel)", "Searching for a calibre server… (tap to cancel)" }) do
            local phrase = _(message):match("%(([^()]+)%)%s*$")
            if phrase then stops[#stops + 1] = phrase end
        end
    end
    text = trim(text)
    for _i, phrase in ipairs(stops) do
        for start, close in pairs({ [" ("] = "", ["("] = "", [", "] = ")" }) do
            local tail = start .. phrase .. ")"
            if #text > #tail and text:sub(-#tail) == tail then return trim(text:sub(1, -#tail - 1)) .. close end
        end
    end
end

local function markOf(dialog)
    if dialog.icon == nil or dialog.icon == "notice-info" or dialog.show_icon == false and dialog._fern_icon == nil then return end
    if dialog.icon == "notice-warning" then return "book-action-warning" end
    return require("ui/widget/iconwidget"):new{ icon = dialog.icon }.file
end

-- The lines of a text whose columns are lined up with spaces, or nil.
function F.columns(text)
    local lines = {}
    for line in tostring(text):gmatch("[^\n]+") do
        if line:find("%S%s%s+%S") then lines[#lines + 1] = line end
    end
    return #lines > 1 and lines or nil
end
function F.smaller(from)
    local size = from.orig_size
    repeat
        size = size - 1
        local next_face = Font:getFace(from.orig_font, size)
        if next_face.size < from.size then return next_face end
    until size <= 10
    return Font:getFace(from.orig_font, 10)
end
-- The caller's type, small enough that none of these lines wraps.
function F.fitColumns(lines, from, width)
    while from.orig_size > 10 do
        local widest = 0
        for _i, line in ipairs(lines) do
            local text = TextWidget:new{ text = line, face = from }
            widest = max(widest, text:getSize().w)
            text:free()
        end
        if widest <= width then break end
        from = F.smaller(from)
    end
    return from
end

function F.embedMessage(dialog, native, plain)
    local function rows() return {} end
    return newView(dialog, dialog.movable, { rows = rows, native = native, steady = true,
        hosted = plain and { native } or nil,
        back = function() dialog:onTapClose() end,
        describe = function(view)
            local text = dialog.text
            local close = { label = _("Close"), run = function() view.onBack() end }
            if plain then -- fixed-width text, or a height the caller chose
                return { title = dialog.fern_title, buildBody = body{ hosted = { native }, footer = true },
                    actions = not dialog.fern_title and not waits(dialog) and { close } or nil }
            end
            local waiting = stoppable(text)
            if dialog.fern_cancel or waiting then
                return { body = waiting or trim(text), compact = true, icon = dialog._fern_wireless and "wifi" or "opening-clock",
                    actions = { { label = _("Cancel"), cancel = true, id = "cancel", run = function() end } } }
            end
            local icon = markOf(dialog)
            if waits(dialog) then return { body = trim(text), compact = true, icon = icon } end
            local title, rest = dialog.fern_title, trim(text)
            if not title then title, rest = F.split(text, STATEMENT) end
            if title then return { title = title, body = rest, icon = icon } end
            return { body = rest, icon = icon, actions = { close } }
        end })
end

-- One action to a row: the named ones first, then the rest, deleting last.
local function ordered(rows, first)
    local place, list = { [_("Delete")] = 1000, [_("Delete all")] = 1000 }, {}
    for i, text in ipairs(first) do place[text] = i end
    for _i, row in ipairs(rows) do
        for _j, b in ipairs(row) do list[#list + 1] = { b, place = place[label(b)] or 100 + #list } end
    end
    table.sort(list, function(a, b) return a.place < b.place end)
    return list
end

-- ── Questions ───────────────────────────────────────────────────────────
-- Stock's wordings that the drawings name.
local known
local function wording(text)
    if not known then
        known = {
            [_("You have unsaved changes.")] = { _("Save your changes?"), _("You have unsaved changes.") },
            [_("This will take effect on next restart.")] = { _("Restart Fern to apply this?"),
                _("This will take effect on next restart.") },
        }
        for title, texts in pairs({
            [_("Default page turns")] = {
                "The default (★) for newly opened books is right-to-left (RTL) page turning.\n\nWould you like to change it?",
                "The default (★) for newly opened books is left-to-right (LTR) page turning.\n\nWould you like to change it?" },
            [_("Default for document-related dialogs")] = {
                "The default (★) for newly opened books is to Invert document-related dialogs.\n\nWould you like to change it?",
                "The default (★) for newly opened books is not to Invert document-related dialogs.\n\nWould you like to change it?" },
        }) do
            for _i, question in ipairs(texts) do known[_(question)] = { title, _("For new books.") } end
        end
    end
    local entry = known[trim(text)]
    if entry then return entry[1], entry[2] end
end

local STAR = "%s*%(★%)"

-- "Default" questions mark the current choice with a star. Drawn as rows
-- with a check. A tap saves, as the stock button does.
local function defaults(dialog, row)
    if #row ~= 3 then return end
    local first, second = label(row[2]):find(STAR), label(row[3]):find(STAR)
    if (first ~= nil) == (second ~= nil) then return end
    local list = {}
    for i = 2, 3 do
        local b = row[i]
        local text = label(b)
        local name = text:gsub(STAR, "")
        if name == _("LTR") then name = _("Left to right") elseif name == _("RTL") then name = _("Right to left") end
        list[#list + 1] = { setmetatable({ text = name, refresh = false,
            checked_func = function() return text:find(STAR) ~= nil end, no_refresh_checkmark = true, _fern_real = b },
            { __index = b }) }
        if text:find(STAR) then list.now = b end
    end
    return list
end

-- A held preset asks what to do with it. Drawn as its sheet.
local function presetName(dialog)
    local before, after = _("What would you like to do with preset '%1'?"):match("^(.-)%%1(.*)$")
    local text = dialog.text
    if not before or not dialog.other_buttons or #text <= #before + #after then return end
    if text:sub(1, #before) ~= before or after ~= "" and text:sub(-#after) ~= after then return end
    return text:sub(#before + 1, -#after - 1)
end

-- The stock Button behind a relabelled row still answers for its state.
local function liveRows(dialog)
    local buttons = dialog._fern_table
    return buttons and buttons.buttons_layout or {}
end

function F.embedQuestion(dialog, movable)
    local lists
    return newView(dialog, movable, {
        rows = function() return liveRows(dialog) end, hosted = dialog._added_widgets,
        back = function(view)
            if view.defaults then return press(view, liveRows(dialog)[1][1]) end
            dialog:onClose()
        end,
        describe = function(view)
            local rows = liveRows(dialog)
            local title, text = wording(dialog.text)
            if not title then title, text = F.question(dialog.text) end
            lists = dialog.choice1_text and defaults(dialog, rows[1])
            view.defaults = lists and true or nil
            if lists then
                text = text and trim((text:gsub(STAR, "")))
                return { title = title or _("Default setting"), keys = lists.now,
                    buildBody = body{ sub = text, rows = lists } }
            end
            local m = W.metrics()
            local main = dialog.other_buttons and dialog.other_buttons_first and #rows or 1
            local cancel, ok = rows[main][1], rows[main][2]
            local preset = presetName(dialog)
            if preset and ok then
                local names = { [label(ok)] = _("Update with current settings") }
                local list = {}
                for _i, row in ipairs(rows) do
                    for _j, b in ipairs(row) do
                        if b ~= cancel then
                            list[#list + 1] = { names[label(b)] and setmetatable({ text = names[label(b)], _fern_real = b }, { __index = b }) or b }
                        end
                    end
                end
                return { title = preset, keys = true, buildBody = body{ rows = ordered(list, { names[label(ok)], _("Rename") }) } }
            end
            local list, others = { leaving(view, cancel) }, {}
            for i, row in ipairs(rows) do
                if i ~= main then
                    others[#others + 1] = row
                    for _j, b in ipairs(row) do list[#list + 1] = action(view, b) end
                end
            end
            for i = 2, #rows[main] do list[#list + 1] = action(view, rows[main][i]) end
            local rest = {}
            for i = 1, #list - 1 do rest[i] = list[i].button end
            if ok then list[#list].primary = answersIt(list[#list].button, rest) or nil end
            local inner = m.width - 2 * (m.edge + m.inset)
            local stacked = not fits(view, list, inner, m)
            local pair = { list[1], ok and list[#list] or nil }
            if stacked and #list > 3 and fits(view, pair, inner, m) then
                list, stacked = pair, false
            else
                others = nil
            end
            if stacked then -- one below the other, the main answer first and the way out last
                local order = { list[1] }
                for i = #list, 2, -1 do table.insert(order, list[i].primary and 1 or #order, list[i]) end
                return { buildBody = body{ head = title, text = text, hosted = dialog._added_widgets, stack = order } }
            end
            local spec = { title = title, body = text, actions = list }
            if others or dialog._added_widgets then
                spec.body = nil
                spec.buildBody = body{ text = text, rows = others, hosted = dialog._added_widgets, footer = true }
            end
            return spec
        end })
end

-- ── Choices ─────────────────────────────────────────────────────────────
local function screenshot(dialog)
    local from = _("Screenshot saved to:")
    if type(dialog.title) == "string" and dialog.title:sub(1, #from) == from then
        return _("Screenshot saved"), trim(dialog.title:sub(#from + 1)):match("([^/]+)$")
    end
end

-- A menu that opens beside its button takes only the width of its rows.
local function menuWidth(view, dialog, rows, m)
    if not dialog.anchor then return end
    local widest = 0
    local lines = flatten(rows, landscape() and 6 or 8)
    local icons = hasIcon(lines) and 78 or 0
    for _i, line in ipairs(lines) do
        local width = 0
        for j, b in ipairs(line) do
            local own = view:textWidth(tostring(b.text or ""), m.text) + (b.checked_func and 64 or 0)
                + ((#line == 1 or j == 1) and icons or 0) + (#line > 1 and 2 * SIDE or 0)
            width = width + (b._fern_asked and max(b._fern_asked, leastWidth(view, b, m.text)) or max(own, #line > 1 and CELL or 0))
        end
        widest = max(widest, width)
    end
    if dialog.title then widest = max(widest, 640) end
    return max(560, min(m.width, widest + 2 * (m.edge + m.inset) + 12))
end

-- The widths a caller gave its buttons: stock gives every Button one.
local function askedWidths(dialog)
    local buttons, at = dialog._fern_table, 0
    for _i, row in ipairs(buttons and buttons.buttons or {}) do
        if #row > 0 then
            at = at + 1
            for j, b in ipairs(row) do
                local button = buttons.buttons_layout[at] and buttons.buttons_layout[at][j]
                if button then button._fern_asked = b.width end
            end
        end
    end
end

-- A choice's title is often a name: only its lines and its question part it.
local function heading(text)
    text = trim(text)
    if not text:find("\n") and chars(text) <= LONGEST and text:sub(-1) ~= "?" then return text end
    return F.question(text, text:find("\n") ~= nil)
end

function F.embedChoice(dialog)
    askedWidths(dialog)
    local view = newView(dialog, dialog.movable, {
        rows = function() return liveRows(dialog) end, hosted = dialog._added_widgets,
        back = function() if dialog.dismissable ~= false then dialog:onClose() end end,
        describe = function(self)
            local m, rows = W.metrics(), {}
            for i, row in ipairs(liveRows(dialog)) do rows[i] = row end
            local all = rows
            local last = rows[#rows] or {}
            local exit, footer = nil, nil
            for _i, b in ipairs(last) do if isExit(b) and live(b) then exit = b end end
            local list, named_all = {}, true -- an icon and a value in force are drawn as rows
            for _i, b in ipairs(last) do if label(b) == "" or b.checked_func then named_all = false end end
            if exit and named_all and #last <= 3 then
                local main = mainOf(last)
                for i, b in ipairs(last) do list[i] = action(self, b, b == main) end
            elseif #rows == 1 and named_all and #last <= 3 and not dialog._added_widgets then
                for i, b in ipairs(last) do list[i] = action(self, b) end
            elseif #last == 1 and label(last[1]) == _("Apply") then
                list[1] = action(self, last[1], true)
            end
            if #list > 0 and fits(self, list, m.width - 2 * (m.edge + m.inset), m) then
                footer, all = list, {}
                for i = 1, #rows - 1 do all[i] = rows[i] end
            end
            local title, text, sub, saved
            if dialog.title then
                title, sub = screenshot(dialog)
                saved = title ~= nil
                if title then all = ordered(all, { _("View"), _("Set as wallpaper"), _("Set as book cover") }) end
                if dialog._fern_sub then title, sub = dialog.title, dialog._fern_sub end
                if not title then title, text = heading(dialog.title) end
            end
            local leaves = dialog.dismissable ~= false
            local own = false
            for _i, row in ipairs(rows) do
                for _j, b in ipairs(row) do own = own or isExit(b) and live(b) end
            end
            -- FernWindow puts a × beside every title. A choice that has to be
            -- made, or that has its own Cancel among the rows, has none.
            local head
            if title and not (footer and exit) and (own or not leaves) then head, title = title, nil end
            if not title and not head and not own and leaves and dialog.title then
                footer = footer or {}
                if #footer < 3 then
                    table.insert(footer, 1, { label = _("Close"), run = function() self.onBack() end })
                end
            end
            local spec = { title = title, actions = footer, width = menuWidth(self, dialog, all, m), keys = saved }
            if #all == 0 and not head and not sub and not dialog._added_widgets then
                spec.body = text
            else
                spec.buildBody = body{ head = head, sub = sub, text = text, hosted = dialog._added_widgets,
                    rows = #all > 0 and all or nil, footer = footer ~= nil }
            end
            return spec
        end })
    -- A caller that fits its content to the screen measures these two parts.
    local group, buttons = dialog.title_group, dialog.buttontable
    if group and buttons then
        local size = buttons:getSize()
        -- They add stock's padding around it, which this window has inside.
        local padding = 2 * Size.padding.fullscreen
        function group.getSize() return Geom:new{ w = view:getSize().w, h = view:getSize().h - size.h - padding } end
    end
    -- Callers that open the same list again put it back where it was.
    function dialog:getScrolledOffset() return { x = 0, y = 0, page = self._fern_row_page } end
    function dialog:setScrolledOffset(at)
        if at and at.page and at.page ~= self._fern_row_page then
            self._fern_row_page = at.page
            view.stale = true
        end
    end
    return view
end

-- Run `fn` and change what the next window of `class` is made from.
local function next_window(class, change, fn, ...)
    local own = rawget(class, "new")
    local make = class.new
    class.new = function(self, o)
        class.new = own
        return change(make, self, o)
    end
    local done, result = pcall(fn, ...)
    class.new = own
    if not done then error(result, 0) end
    return result
end

-- The text viewer's menu has a name, and its switches have boxes.
function F.viewerMenu(show, viewer, ...)
    return next_window(require("ui/widget/buttondialog"), function(make, class, o)
        o.title, o.anchor = o.title or _("Text options"), nil -- in the middle, not under its button
        local dialog = make(class, o)
        for i, row in ipairs(liveRows(dialog)) do
            local switch = o.buttons[i][1].checked_func
            row[1][switch and "_fern_switch" or "_fern_opens"] = true
            row[1]._fern_value = not switch or nil
        end
        dialog.movable[1].stale = true
        return dialog
    end, show, viewer, ...)
end

function F.viewerFind(find, viewer, ...)
    return next_window(require("ui/widget/inputdialog"), function(make, class, o)
        o.title = _("Find")
        return make(class, o)
    end, find, viewer, ...)
end

-- A held text field: stock shows the clipboard in a text viewer over a block
-- of buttons. Here its actions are rows, under the start of what it holds.
function F.clipboard(viewer)
    local rows = {}
    for i, row in ipairs(viewer.buttons_table) do
        rows[i] = {}
        for j, b in ipairs(row) do
            -- the pin, which opens the saved snippets
            rows[i][j] = b.text == "\u{F435}" and setmetatable({ text = _("Snippets") }, { __index = b }) or b
        end
    end
    local start, count = {}, 0
    for char in viewer.text:gsub("%s+", " "):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        count = count + 1
        if count > 60 then start[count] = "…" break end
        start[count] = char
    end
    local all = _("Show whole text")
    if count > 60 then
        rows[#rows + 1] = { { text = all, callback = function()
            UIManager:show(require("ui/widget/textviewer"):new{ title = viewer.title, text = viewer.text,
                modal = true, stop_events_propagation = true })
        end } }
    end
    local dialog = require("ui/widget/buttondialog"):new{
        title = viewer.title, _fern_sub = table.concat(start), modal = true,
        stop_events_propagation = true, -- a hold beside it must not reach the field under it
        buttons = ordered(rows, { all, _("Copy all"), _("Copy line"), _("Copy word"), _("Select"), _("Paste"), _("Snippets") }),
    }
    local first = count > 60 and liveRows(dialog)[1]
    if first then first[1]._fern_opens, dialog.movable[1].stale = true, true end
    return dialog
end

-- ── Stock windows that stay stock widgets ───────────────────────────────
-- The width inside the frame's line.
function F.width() return min(1072, Screen:getWidth() - 64) - 2 * W.metrics().edge end

function F.frame(frame, radius)
    if not frame or frame._fern_window then return end
    local m = W.metrics()
    frame._fern_window = true
    frame.radius, frame.bordersize = radius or m.radius, m.edge
    frame.background, frame.color = tone("paper"), tone("edge", true)
    local paint = frame.paintTo
    frame.paintTo = function(f, bb, x, y)
        paint(f, bb, x, y)
        local size, out = f:getSize(), f.margin or 0
        draw(bb, x + out, y + out, size.w - 2 * out, size.h - 2 * out, "edge", f.radius, f.bordersize)
    end
end

-- Stock keeps room for its own small icons beside a title. In the text viewer
-- the title ends before FernWindow's: ×, the menu and Find.
local HEAD_ICON, HEAD_SIDE, HEAD_LEFT = 96, 12, 38
local function hasFind(viewer)
    if viewer.add_default_buttons or not viewer.buttons_table then return true end
    for _i, row in ipairs(viewer.buttons_table) do
        for _j, b in ipairs(row) do if b.id == "find" then return true end end
    end
    return false
end
local function titleRoom(bar)
    local viewer = bar.show_parent
    if type(viewer) ~= "table" or not (bar.width and bar.button_padding) then return end
    local icon = G_defaults:readSetting("DGENERIC_ICON_SIZE")
    local icons, reserved = 1 + (bar.left_icon and 1 or 0) + (hasFind(viewer) and 1 or 0), 0
    if bar.left_icon then reserved = Screen:scaleBySize(icon * bar.left_icon_size_ratio) + bar.button_padding end
    if bar.close_callback or bar.right_icon then
        reserved = reserved + Screen:scaleBySize(icon * bar.right_icon_size_ratio) + bar.button_padding
    end
    return math.ceil((HEAD_LEFT + HEAD_SIDE + icons * HEAD_ICON + 12 - reserved) / 2)
end

function F.title(bar, small)
    bar.title_face = face(small and 44 or 54, "NotoSerif-Bold.ttf")
    bar.title_h_padding = small and titleRoom(bar) or 36
    if small then bar._fern_header = false end -- the other title bars' icons and padding are not for this one
    bar.title_top_padding = small and 40 or 34
    bar.bottom_line_color = tone("line", true)
    bar.info_text_face = face(36)
    bar.info_text_h_padding = 36
    bar.bottom_v_padding = 14
end

-- Which button is the main action: the one Enter runs, else the main answer
-- of the row that has the way out.
local function primaryOf(rows)
    for _i, row in ipairs(rows) do
        for _j, b in ipairs(row) do if b.is_enter_default then return b end end
    end
    for i = #rows, 1, -1 do
        local row, exit = rows[i], false
        for _j, one in ipairs(row) do exit = exit or one.id == "close" or isExit(one) end
        if exit and #row > 1 then return mainOf(row) end
    end
end

-- Before stock builds a dialog's buttons: FernWindow's height, type and gap.
-- The caller's own tables stay as they are.
function F.prepare(buttons)
    if buttons._fern_prepared then return end
    buttons._fern_prepared = true
    local m = W.metrics()
    local rows, primary = {}, primaryOf(buttons.buttons or {})
    local form = buttons.show_parent
    local editor = form and form._fern_editor
    -- Two rows above the landscape keyboard must leave four lines of text.
    local height = editor and 78 or m.height
    local input = form and type(form.input) == "string" and form.input
    for i, row in ipairs(buttons.buttons or {}) do
        rows[i] = {}
        local values = 0
        for _j, b in ipairs(row) do if label(b) == "true" or label(b) == "false" then values = values + 1 end end
        for j, b in ipairs(row) do
            local arrow = form and form._fern_fulltext and ({ ["◁"] = "←", ["▷"] = "→" })[b.text]
            local main = b == primary or (editor and b.id == "save") or false
            rows[i][j] = setmetatable({
                text = arrow,
                _fern_current = values > 1 and label(b) == input or nil, -- the value in force
                font_face = b.font_face or "cfont",
                font_size = b.font_size or face(arrow and 54 or m.button).orig_size,
                font_bold = main or arrow ~= nil,
                height = b.height or height - 2 * Size.padding.buttontable,
                _fern_primary = main, _fern_plain = b._fern_plain,
            }, { __index = b })
        end
    end
    buttons.buttons = rows
    buttons.sep_width = editor and 8 or m.gap
    local width = buttons.show_parent and buttons.show_parent.width
    if width and buttons.width and buttons.width > width - 72 then buttons.width = width - 72 end
end

-- The first and last row of a mask that has a letter in it.
local function inkRows(mask)
    local w, h = mask:getWidth(), mask:getHeight()
    local function empty(y)
        for x = 0, w - 1 do
            if mask:getPixel(x, y):getColor8().a > 0 then return false end
        end
        return true
    end
    local top, bottom = 0, h - 1
    while top < bottom and empty(top) do top = top + 1 end
    while bottom > top and empty(bottom) do bottom = bottom - 1 end
    return top, bottom
end

-- Stock draws a label that needs two lines as a white block, which hides the
-- box under it. Only its letters are painted here: white letters on black are
-- the mask, and the label's own color goes through it. Stock changes that
-- color when it enables or disables the button. The letters get smaller
-- until they fit in `height`, and are kept inside it.
local function lettersOnly(text, height)
    local BB = require("ffi/blitbuffer")
    local render = text._renderText
    if type(render) ~= "function" or rawget(text, "_renderText") then return end
    function text:_renderText(...)
        local color = self.fgcolor
        self.fgcolor, self.bgcolor = BB.COLOR_WHITE, BB.COLOR_BLACK
        render(self, ...)
        self.fgcolor = color
    end
    local top, bottom
    local function make()
        text:free(true)
        text.line_with_ellipsis = nil
        text:init()
        top, bottom = inkRows(text._bb)
    end
    make()
    while bottom - top + 1 > height and text.face.orig_size > 10 do
        text.face = Font:getFace(text.face.orig_font, text.face.orig_size - 1)
        make()
    end
    -- The button centers the block, not its letters.
    local above = floor((text:getSize().h - height) / 2)
    local shift = max(0, above - top) - max(0, bottom + 1 - above - height)
    function text:paintTo(bb, x, y)
        self.dimen.x, self.dimen.y = x, y
        local blit = BB.isColor8(self.fgcolor) and bb.colorblitFrom or bb.colorblitFromRGB32
        blit(bb, self._bb, x, y + shift, 0, 0, self.width, self._bb:getHeight(), self.fgcolor)
    end
end

-- After stock built them: FernWindow's boxes, painted inside the space stock
-- gives each Button, which keeps its size, label and taps.
function F.dress(buttons)
    local m = W.metrics()
    local earlier = not buttons._fern_prepared -- a full-screen editor: gray boxes on white
    local function part(n) return floor(n * min(Screen:getWidth(), Screen:getHeight()) / 500 + 0.5) end
    local function gray(id) return Theme.color(Theme.resolved()[id], false) end
    local gap, corner, line = 0, m.corner, m.line
    if earlier then gap, corner, line = max(2, part(3)), part(5), max(1, part(1)) end
    local entry = {}
    local at = 0
    for _i, row in ipairs(buttons.buttons or {}) do
        if #row > 0 then
            at = at + 1
            for j, b in ipairs(row) do
                local button = buttons.buttons_layout and buttons.buttons_layout[at] and buttons.buttons_layout[at][j]
                if button then entry[button] = b end
            end
        end
    end
    local function box(button)
        local frame, own = button.frame, entry[button] or {}
        local paint = frame.paintTo
        frame.background = earlier and gray("pair") or tone("paper")
        frame.paintTo = function(f, bb, x, y)
            if button._fern_hidden then return end
            local shown = f.background
            if earlier then
                local size = f:getSize()
                local w, h = size.w - 2 * gap, size.h - 2 * gap
                bb:paintRoundedRect(x + gap, y + gap, w, h, gray("pair_line"), corner)
                bb:paintRoundedRect(x + gap + line, y + gap + line, w - 2 * line, h - 2 * line, shown or gray("pair"),
                    max(0, corner - line))
                f.background = nil -- stock would fill the gaps too
                paint(f, bb, x, y)
                f.background = shown
                return
            end
            local size, on = f:getSize(), button.enabled ~= false
            local filled = own._fern_primary and on
            local w, h = size.w - 2 * gap, size.h - 2 * gap
            if not own._fern_plain then
                draw(bb, x + gap, y + gap, w, h, filled and "fill" or own._fern_current and "tint" or "paper", corner)
                if not filled then draw(bb, x + gap, y + gap, w, h, on and "edge" or "rule", corner, own._fern_current and 6 or line) end
            end
            local text = button.label_widget
            if text and text.fgcolor then
                text.fgcolor = tone(filled and "white" or own.id == "page_count" and "muted" or not on and "disabled"
                    or own._fern_plain and "muted" or "ink", true)
            end
            f.background = nil -- stock would fill the corners too
            paint(f, bb, x, y)
            f.background = shown
        end
    end
    local function paper(widget)
        if type(widget) == "table" and widget.background and #widget == 0 and widget.dimen then
            widget.paintTo = function() end -- the window's own color shows
        end
    end
    for _i, row in ipairs(buttons.container or {}) do
        paper(row)
        for _j, part in ipairs(type(row) == "table" and row or {}) do
            paper(part)
            if type(part) == "table" and part.frame and not part._fern_box then
                part._fern_box = true
                local init, setText, padding = part.init, part.setText, part.padding_h
                local room = earlier and gap + 2 * line or gap + corner
                local function tooWide(button)
                    return button.text and button.width and button.padding_h and button.padding_h < room
                        and button.label_widget:getSize().w > button.width - 2 * room
                end
                local function finish(button)
                    -- A label wider than the box takes stock's own way out
                    -- (smaller text, then two lines) at the box's width.
                    if tooWide(button) then
                        button.padding_h = room
                        button.label_widget:free()
                        init(button)
                    end
                    lettersOnly(button.label_widget, button.frame:getSize().h - 2 * gap - 2 * line - 6)
                    box(button)
                end
                -- A new text or width builds the button anew.
                function part:init(...)
                    self.padding_h = padding
                    init(self, ...)
                    finish(self)
                end
                -- Stock changes only the label when the width stays.
                function part:setText(...)
                    setText(self, ...)
                    if tooWide(self) then
                        self.label_widget:free()
                        self:init()
                    end
                end
                finish(part)
            end
        end
    end
    if buttons._fern_prepared and buttons.container and not buttons.container._fern_foot then
        buttons.container._fern_foot = true
        table.insert(buttons.container, require("ui/widget/verticalspan"):new{ width = 24 })
        if buttons.container.resetLayout then buttons.container:resetLayout() end
    end
end

-- ── Text fields ─────────────────────────────────────────────────────────
-- One field per line, options under them, the buttons last. In landscape the
-- keyboard leaves less than half the height, so the title, Cancel and the
-- main action share the first line, several fields share lines, and options
-- stand side by side.
local PAD, GAP = 36, 18

-- With a real keyboard, stock shows the on-screen one only when it is asked
-- for: nothing covers the form.
local function keyboardCovers()
    return not ((Device:hasKeyboard() or Device:hasScreenKB())
        and G_reader_settings:nilOrFalse("virtual_keyboard_enabled"))
end

-- A class with its own init makes another window from the title and buttons of
-- the form once the form is ready, as "Open … with:" does.
local function makesOwnWindow(form)
    local class = package.loaded[form.fields and "ui/widget/multiinputdialog" or "ui/widget/inputdialog"]
    return form.init ~= class.init
end

local function rowsOf(form)
    local rows = form.dialog_frame and form.dialog_frame[1]
    if type(rows) == "table" and rows[1] == form.title_bar and #rows >= 4 and rows.resetLayout then return rows end
end

local function keyboardTop(form)
    local input = form._input_widget
    local keyboard = input and input.keyboard and keyboardCovers() and input:getKeyboardDimen()
    if keyboard and keyboard.h > 0 then return Screen:getHeight() - keyboard.h end
end

-- Several fields each have their name above them: the caller's, else the hint.
-- An example in the hint stays in the empty field.
local function nameFields(form)
    if form._fern_named or not form.fields or #form.fields < 2 then return end
    form._fern_named = true
    local fields = {}
    for i, field in ipairs(form.fields) do
        fields[i] = field
        local hint = trim(tostring(field.hint or ""))
        if (field.description or "") == "" and hint ~= "" and not hint:find("^%a+://%S+$") then
            local name = hint:match("^[^\n]+")
            name = name:match("^(.-),%s.*/") or name
            fields[i] = setmetatable({ description = name:gsub("^%l", string.upper), hint = name == hint and "" or hint },
                { __index = field })
        end
    end
    form.fields = fields
end

-- Before stock builds the form.
function F.startForm(form)
    if form.fullscreen then return end
    local row = form.buttons and form.buttons[1]
    if row and #row == 4 and row[4].is_enter_default and form.title == _("Enter text to search for")
            and (row[4].text == "◁" or row[4].text == "▷") then
        form._fern_fulltext = true
    end
    nameFields(form)
    if form._fern_width == nil then
        form._fern_width = rawget(form, "width") or 0
        if rawget(form, "input_face") == nil then form.input_face = face(38) end
    end
    local own = makesOwnWindow(form)
    form._fern_header = not own and landscape() and keyboardCovers() or nil
    form.width = min(form._fern_header and 1560 or max(1072, form._fern_width), Screen:getWidth() - 64)
        - 2 * W.metrics().edge
    form.text_width = form.width - 2 * PAD
    form.input_margin, form.input_padding = 0, 18
    form.border_size, form.button_padding = W.metrics().edge, PAD
end

local function rebuildBar(bar)
    bar:clear()
    for name in pairs(bar) do
        if type(name) == "string" and name:match("^_initial_") then bar[name] = nil end
    end
    bar:init()
end

-- The text above a field that says what it is for.
local function rowText(row)
    local child = row[1]
    local text = type(child) == "table" and not child.initTextBox and child[1]
    return type(text) == "table" and type(text.text) == "string" and text.line_height_px and text or nil
end

-- Options take the text size of the form, unless their caller chose one.
local function checkFace(child)
    return child.initCheckButton and rawget(child, "face") == nil and face(36) or nil
end

-- A row is a container with one field, text, check or rule. Fit both to the
-- given width, in the text size less `less`.
local function fitRow(row, width, form, less, single, height)
    local child = row[1]
    if not (row.dimen and type(child) == "table") then return end
    row.dimen.w = width
    if child.initCheckButton or child.initTextBox then
        local own = child._fern_face or checkFace(child) or child.face
        local wanted = child.initTextBox and (height or form.orig_text_height) or false
        if child._fern_width ~= width or less ~= (child._fern_less or 0) or single ~= (child._fern_single or false)
            or wanted ~= (child._fern_wanted or false) then
            child._fern_width = width
            child._fern_face, child._fern_less, child._fern_single, child._fern_wanted = own, less, single, wanted
            child.face = less == 0 and own or Font:getFace(own.orig_font, own.orig_size - less)
            -- A field's line and padding stand outside its text.
            if child.initTextBox then child.margin = 0 end
            child.width = child.initTextBox and width - 2 * (child.padding + child.bordersize) or width
            if child.initCheckButton then
                child:initCheckButton(child.checked)
            else
                child.height = wanted or nil
                child:initTextBox()
                local line = single and not height and child:getText() ~= "" and child:getLineHeight()
                if line and child.height > line then
                    child.height = line
                    child:initTextBox()
                end
            end
        end
    elseif rowText(row) then
        local text = rowText(row)
        local own = text._fern_face or face(34)
        local pad = 2 * (child.bordersize or 0)
        child.padding, child.margin = 0, 0
        if text._fern_face == nil or text.width ~= width - pad or less ~= (text._fern_less or 0) then
            child[1] = TextBoxWidget:new{ text = text.text, width = width - pad,
                face = less == 0 and own or Font:getFace(own.orig_font, own.orig_size - less),
                fgcolor = tone("muted"), _fern_face = own, _fern_less = less }
            text:free()
        end
    elseif child.dimen and child[1] and child[1].background and child[1].dimen then
        child.dimen.w, child[1].dimen.w = width, width
        if form._fern_fulltext then
            child.dimen.h, child[1].dimen.h, child[1].background = 3, 3, tone("rule", true)
        end
    end
    row.dimen.h = child:getSize().h
end

-- The buttons take a new width in place: callers hold on to them.
local function fitButtons(form, width)
    local buttons = form.button_table
    if not (buttons and buttons.container) or buttons.width == width then return end
    buttons.width = width
    for _i, row in ipairs(buttons.container) do
        if row.dimen and row.background then
            row.dimen.w = width
        elseif #row > 0 then
            local count = floor((#row + 1) / 2)
            for _j, button in ipairs(row) do
                if button.label_widget then
                    button.width = floor((width - buttons.sep_width * (count - 1)) / count)
                    button.label_widget:free()
                    button:init()
                end
            end
            row:resetLayout()
        end
    end
    buttons.container:resetLayout()
end

-- Three rows of buttons beside the title leave no room for a field with help
-- or for several fields. The row with the way out stays there, the others share
-- a line under the fields. Three rows of one button each are one row there.
local function splitButtons(form)
    local rows, main, rest, single = form.button_table.buttons_layout or {}, nil, {}, {}
    if not form._fern_header or #rows < 3 or not (form.description or form.fields and #form.fields > 1) then return end
    for i, row in ipairs(rows) do
        for _j, b in ipairs(row) do if isExit(b) then main = row end end
        single[i] = #row == 1 and row[1] or nil
    end
    if not main then return end
    if #rows == 3 and #single == 3 then main, rows = single, {} end
    for _i, row in ipairs(rows) do
        if row ~= main then for _j, b in ipairs(row) do rest[#rest + 1] = b end end
    end
    form._fern_split = { main = main, rest = rest }
end

local function setWidth(button, width)
    if button.width == width then return end
    button.width = width
    button.label_widget:free()
    button:init()
end

local function headerWidth(form)
    local widest, most = 0, 1
    for _i, row in ipairs(form._fern_split and { form._fern_split.main } or form.button_table.buttons_layout or {}) do
        most = max(most, #row)
        for _j, b in ipairs(row) do
            local text = TextWidget:new{ text = label(b), face = face(38), bold = b.text_font_bold }
            widest = max(widest, text:getSize().w)
            text:free()
        end
    end
    local each = max(190, min(420, widest + 2 * (W.metrics().corner + 14)))
    return min(floor(form.width * 0.64), most * each + (most - 1) * GAP)
end

-- What belongs together, first to last: a field with the text above it and
-- its "Show password", an option, or something else a caller added.
local function blocksOf(rows)
    local blocks, open = {}, nil
    for i = 2, #rows - 2 do
        local row = rows[i]
        local child = row[1]
        if type(child) == "table" then
            local last = blocks[#blocks]
            if rowText(row) then
                open = { kind = "field", row }
                blocks[#blocks + 1] = open
            elseif child.initTextBox then
                if open then table.insert(open, row) else blocks[#blocks + 1] = { kind = "field", row } end
                blocks[#blocks].field, open = child, nil
            elseif last and last.field and last.field._password_toggle == child then
                table.insert(last, row)
            else
                open = nil
                blocks[#blocks + 1] = { kind = child.initCheckButton and "check" or "other", row }
            end
        end
    end
    return blocks
end

local function checkWidth(check, less)
    local own = check._fern_face or checkFace(check) or check.face
    local text = TextWidget:new{ text = check.text,
        face = less == 0 and own or Font:getFace(own.orig_font, own.orig_size - less) }
    local width = text:getSize().w + (check._checkmark and check._checkmark:getSize().w or 60) + 12
    text:free()
    return width
end

-- Measure and place everything for one set of choices. Returns the height.
local function place(form, rows, blocks, want)
    local W_, inner = form.width, form.width - 2 * PAD
    local at, y = {}, 0
    local bar, buttons, split = form.title_bar, rows[#rows], form._fern_split
    if split then
        local main = split.main
        local each = main[1]:getSize()
        local head = max(134, bar:getHeight(), each.h)
        at[#at + 1] = { bar, 0, floor((head - bar:getHeight()) / 2) }
        for i, b in ipairs(main) do
            at[#at + 1] = { b, W_ - PAD - (#main - i + 1) * each.w - (#main - i) * GAP, floor((head - each.h) / 2) }
        end
        y, form._fern_rule = head + 3, head
    elseif form._fern_header then
        local head = max(134, bar:getHeight(), buttons:getSize().h)
        at[#at + 1] = { bar, 0, floor((head - bar:getHeight()) / 2) }
        at[#at + 1] = { buttons, W_ - PAD - buttons.dimen.w, floor((head - buttons:getSize().h) / 2) + 3 }
        y, form._fern_rule = head + 3, head
    else
        at[1], y, form._fern_rule = { bar, 0, 0 }, bar:getHeight(), nil
    end
    y = y + (form._fern_header and want.gap or 10)
    local info = form._fern_info
    if info then
        at[#at + 1] = { info, PAD, y }
        y = y + info:getSize().h + want.gap
    end
    local i = 1
    while i <= #blocks do
        local kind, stop = blocks[i].kind, i
        while blocks[stop + 1] and blocks[stop + 1].kind == kind do stop = stop + 1 end
        local columns = 1
        if kind == "field" then columns = min(want.fields, stop - i + 1)
        elseif kind == "check" and form._fern_header or kind == "check" and want.pack then
            for n = min(4, stop - i + 1), 2, -1 do
                local width, all = floor((inner - (n - 1) * GAP) / n), true
                for j = i, stop do all = all and checkWidth(blocks[j][1][1], want.less) <= width end
                if all then columns = n break end
            end
        end
        local width = floor((inner - (columns - 1) * GAP) / columns)
        for first = i, stop, columns do
            local tallest = 0
            for c = 0, columns - 1 do
                local block = blocks[first + c]
                if block and first + c <= stop then
                    local top = y
                    for _k, row in ipairs(block) do
                        fitRow(row, kind == "other" and inner or width, form, want.less, want.single,
                            row[1] == block.field and want.height or nil)
                        at[#at + 1] = { row, PAD + c * (width + GAP), top }
                        top = top + row:getSize().h
                    end
                    tallest = max(tallest, top - y)
                end
            end
            y = y + tallest + want.gap
        end
        i = stop + 1
    end
    local strip = form._fern_strip
    if strip then
        strip.x, strip.y, strip.w = PAD, y - want.gap + 4, inner
        y = y + strip:getSize().h + 8
    end
    if split and #split.rest > 0 then
        local count = min(4, #split.rest)
        local width = floor((inner - (count - 1) * GAP) / count)
        for i, b in ipairs(split.rest) do
            setWidth(b, width)
            at[#at + 1] = { b, PAD + (i - 1) % count * (width + GAP), y }
            if i % count == 0 or i == #split.rest then y = y + b:getSize().h + want.gap end
        end
    end
    if form._fern_header then
        y = y + 8
    else
        y = y - want.gap + 6
        at[#at + 1] = { buttons, 0, y }
        y = y + buttons:getSize().h
    end
    form._fern_places = at
    rows._size = { w = W_, h = y }
    return y
end

local function paint(form, rows, bb, x, y)
    rows:getSize()
    local mirrored = require("ui/bidi").mirroredUILayout()
    for _i, part in ipairs(form._fern_places) do
        local px = part[2]
        if mirrored then px = form.width - px - part[1]:getSize().w end
        part[1]:paintTo(bb, x + px, y + part[3])
    end
    if form._fern_split then -- where the buttons beside the title are, for a caller that asks
        local all
        for _i, b in ipairs(form._fern_split.main) do all = all and b.dimen and all:combine(b.dimen) or all or b.dimen end
        form.button_table.dimen = all
    end
    if form._fern_rule then draw(bb, x, y + form._fern_rule - 3, form.width, 3, "line") end
    if form._fern_strip then form._fern_strip:paintTo(bb, x + form._fern_strip.x, y + form._fern_strip.y) end
end

-- After stock built the form, and after each option its caller adds.
function F.arrange(form)
    local rows = rowsOf(form)
    if not rows or form.fullscreen or makesOwnWindow(form) then return end
    rows.getSize, rows.paintTo = nil, nil
    local bar, buttons = form.title_bar, rows[#rows]
    local inner = form.width - 2 * PAD
    if form._fern_info then form._fern_info:free(); form._fern_info = nil end
    form._fern_split = nil
    if form._fern_header then
        splitButtons(form)
        local width = headerWidth(form)
        if form._fern_split then
            local main = form._fern_split.main
            for _i, b in ipairs(main) do setWidth(b, floor((width - (#main - 1) * GAP) / #main)) end
        else
            fitButtons(form, width)
            buttons.dimen.w, buttons.dimen.h = form.button_table:getSize().w, form.button_table:getSize().h
        end
        if form.description then
            form._fern_info = TextBoxWidget:new{ text = form.description, face = face(34), width = inner }
        end
        bar.width, bar.with_bottom_line, bar.info_text = form.width - PAD - width, false, nil
        bar.title_top_padding, bar.bottom_v_padding = 0, 0
        bar.title_multilines, bar.title_shrink_font_to_fit = true, false
        -- The title keeps one line in a smaller size before it takes two.
        for _i, size in ipairs({ 54, 46, 40, 34, 28 }) do
            bar.title_face = face(size, "NotoSerif-Bold.ttf")
            rebuildBar(bar)
            local lines = bar.title_widget.vertical_string_list
            if not lines or #lines <= (size > 34 and 1 or 2) then break end
        end
    else
        buttons.dimen.w = form.width
        fitButtons(form, inner)
        buttons.dimen.h = form.button_table:getSize().h
    end
    local blocks, fields = blocksOf(rows), 0
    for _i, block in ipairs(blocks) do if block.kind == "field" then fields = fields + 1 end end
    local limit = (keyboardTop(form) or Screen:getHeight()) - 2 * form.dialog_frame.bordersize
    local want = { fields = 1, less = 0, gap = GAP, single = false }
    local height = place(form, rows, blocks, want)
    -- What gives way before a button does: fields share lines, a filled field
    -- shows one line and scrolls, gaps close, then the text gets smaller.
    while height > limit do
        if want.fields < min(4, fields) then want.fields = want.fields + 1
        elseif not want.pack then want.pack = true
        elseif not want.single then want.single = true
        elseif want.gap > 6 then want.gap = want.gap - 6
        elseif want.less < 6 then want.less = want.less + 1
        elseif form._fern_info and form._fern_info.face.orig_size > 10 then
            local small = Font:getFace(form._fern_info.face.orig_font, form._fern_info.face.orig_size - 1)
            form._fern_info:free()
            form._fern_info = TextBoxWidget:new{ text = form.description, face = small, width = inner }
        else break end
        height = place(form, rows, blocks, want)
    end
    -- A note shows three lines, a review all the height that is free.
    local input = not form.fields and form._input_widget
    if input and input.getLineHeight and (form.use_available_height or form.allow_newline and not form.orig_text_height) then
        local line = input:getLineHeight()
        local free = limit - height
        local lines = floor((input.height + free) / line)
        if not form.use_available_height then lines = min(lines, max(3, floor(input.height / line))) end
        if lines >= 1 and lines * line ~= input.height then
            want.height = lines * line
            place(form, rows, blocks, want)
        end
    end
    rows.getSize = function(group)
        if not group._size then place(form, group, blocksOf(group), want) end
        return group._size
    end
    rows.paintTo = function(group, bb, x, y) paint(form, group, bb, x, y) end
end

-- A caller that rejects what was typed says why under the field. The main
-- action waits until the text changes.
function F.fail(form, text)
    local input = form._input_widget
    local rows = rowsOf(form)
    if not (input and rows) then return end
    local main
    for _i, row in ipairs(form.button_table.buttons or {}) do
        for _j, b in ipairs(row) do if b._fern_primary then main = b end end
    end
    local button
    for _i, row in ipairs(form.button_table.buttons_layout or {}) do
        for _j, b in ipairs(row) do if main and label(b) == trim(main.text or "") then button = b end end
    end
    local box = TextBoxWidget:new{ text = text, face = face(34), width = form.width - 2 * PAD - 60,
        bgcolor = tone("warning") }
    form._fern_strip = { getSize = function() return Geom:new{ w = 0, h = box:getSize().h + 28 } end,
        paintTo = function(strip, bb, x, y)
            local h = strip:getSize().h
            draw(bb, x, y, strip.w, h, "warning")
            draw(bb, x, y, 6, h, "ink")
            box:paintTo(bb, x + 30, y + 14)
        end }
    if button then button:disable() end
    if not form._fern_watches then
        form._fern_watches = true
        local edited = input.edit_callback
        input.edit_callback = function(...)
            if edited then edited(...) end
            if form._fern_strip and input:getText() ~= form._fern_failed then
                form._fern_strip = nil
                if button then button:enable() end
                F.arrange(form)
                UIManager:setDirty("all", "ui")
            end
        end
    end
    form._fern_failed = input:getText()
    F.arrange(form)
    UIManager:setDirty("all", "ui")
end

-- ── Text viewer ─────────────────────────────────────────────────────────
function F.startViewer(viewer)
    viewer.width = viewer.width or min(Screen:getWidth() - 104, 1576)
    viewer._fern_serif = true
end

-- Its text is in the serif of the titles, unless Monospace font is on.
local function serif(widget)
    local viewer = widget.dialog
    return type(viewer) == "table" and viewer._fern_serif and not viewer.monospace_font
end
do
    local ok, Scroll = pcall(require, "ui/widget/scrolltextwidget")
    local init = ok and type(Scroll) == "table" and Scroll.init
    if init then
        function Scroll:init(...)
            if serif(self) then self.face = Font:getFace("NotoSerif-Regular.ttf", self.face.orig_size) end
            return init(self, ...)
        end
    end
end
-- A web page's own files are looked for beside it, so only a text without a
-- file can take the font from KOReader's folder.
local serif_css = [[
@font-face { font-family: 'Fern Serif'; src: url('NotoSerif-Regular.ttf'); }
@font-face { font-family: 'Fern Serif'; src: url('NotoSerif-Italic.ttf'); font-style: italic; }
@font-face { font-family: 'Fern Serif'; src: url('NotoSerif-Bold.ttf'); font-weight: bold; }
@font-face { font-family: 'Fern Serif'; src: url('NotoSerif-BoldItalic.ttf'); font-style: italic; font-weight: bold; }
body { font-family: 'Fern Serif'; }
]]
local function pageText()
    local ok, Scroll = pcall(require, "ui/widget/scrollhtmlwidget")
    local init = ok and type(Scroll) == "table" and not Scroll._fern_serif and Scroll.init
    if not init then return end
    Scroll._fern_serif = true
    function Scroll:init(...)
        if serif(self) then
            if self.html_resource_directory then
                self.css = (self.css or "") .. "\nbody { font-family: serif; }"
            else
                self.html_resource_directory = "fonts/noto"
                self.css = (self.css or "") .. "\n" .. serif_css
            end
        end
        return init(self, ...)
    end
end
F.pageText = pageText

-- Stock's default row (Find ⇱ ⇲ Close) becomes a pager. Find goes to the
-- header, where × is the way out.
function F.viewerButtons(buttons)
    local viewer, rows = buttons.show_parent, {}
    for i, row in ipairs(buttons.buttons or {}) do
        local by = {}
        for _j, b in ipairs(row) do if b.id then by[b.id] = b end end
        if by.bottom and by.top and by.find then
            viewer._fern_find = by.find
            local function turn(delta) return function() viewer.scroll_widget:scrollText(delta) end end
            local function plain(b) b._fern_plain = true return b end
            rows[i] = {
                plain(setmetatable({ text = "«" }, { __index = by.top })),
                plain{ text = "←", id = "page_back", callback = turn(-1) },
                plain{ text = "1 / 1", id = "page_count", enabled = false },
                plain{ text = "→", id = "page_next", callback = turn(1) },
                plain(setmetatable({ text = "»" }, { __index = by.bottom })),
            }
        else
            rows[i] = row
        end
    end
    buttons.buttons = rows
end

local function headIcon(button, name, x, y, size)
    button.width, button.height = 52, 52
    button.padding = floor((size - 52) / 2)
    button.padding_top, button.padding_left = button.padding, button.padding
    button.padding_right, button.padding_bottom = button.padding, button.padding
    button.overlap_align, button.overlap_offset = nil, { x, y }
    button:free()
    button:init()
    local image = require("ui/widget/iconwidget"):new{ file = menu_icons .. name .. ".svg", width = 52, height = 52, alpha = true }
    button.image, button.horizontal_group[2] = image, image
    button.horizontal_group:resetLayout()
    button.button:resetLayout()
    button:update()
end

local function updatePager(viewer)
    local by, sw = viewer.button_table.button_by_id, viewer.scroll_widget
    if not by.page_count then return end
    local page, pages
    local text = sw.text_widget
    if text and text.getVisibleHeightRatios then
        local low, high = text:getVisibleHeightRatios()
        local part = max(0.0001, high - low)
        pages = max(1, math.ceil(1 / part - 0.001))
        page = high >= 1 and pages or min(pages, floor(low / part + 0.5) + 1)
    else
        local html = sw.htmlbox_widget or {}
        page, pages = html.page_number or 1, html.page_count or 1
    end
    if viewer._fern_page == page and viewer._fern_pages == pages then return end
    viewer._fern_page, viewer._fern_pages = page, pages
    by.page_count:setText(page .. " / " .. pages, by.page_count.width)
    by.page_back:enableDisable(page > 1)
    by.page_next:enableDisable(page < pages)
    for _i, id in ipairs({ "top", "page_back", "page_count", "page_next", "bottom" }) do
        if by[id] then by[id]._fern_hidden = pages == 1 or nil end
    end
    for _i, id in ipairs({ "page_back", "page_count", "page_next" }) do by[id]:refresh() end
end

function F.viewer(viewer)
    local bar, find = viewer.titlebar, viewer._fern_find
    if type(bar) ~= "table" or not bar.right_button then return end
    local size = HEAD_ICON
    local y = max(0, floor((bar.title_group:getSize().h + bar.title_top_padding - size) / 2))
    local x = viewer.width - size - HEAD_SIDE
    headIcon(bar.right_button, "x", x, y, size)
    if find then
        x = x - size
        local search = require("ui/widget/iconbutton"):new{ icon = "appbar.search", show_parent = viewer,
            allow_flash = false, callback = function() find.callback() end, hold_callback = function() find.hold_callback() end }
        headIcon(search, "search", x, y, size)
        table.insert(bar, search)
        viewer._fern_search = search
        -- Stock renames its Find button once there is something to find next.
        local by = viewer.button_table.button_by_id
        by.find = by.find or { width = 0, setText = function() end, refresh = function() end,
            enable = function() end, disable = function() end }
    end
    if bar.left_button then headIcon(bar.left_button, "menu", x - size, y, size) end
    if bar.inner_title_group then
        bar.inner_title_group[1].width = HEAD_LEFT
        bar.inner_title_group:resetLayout()
        bar.title_group:resetLayout()
    end
    local sw = viewer.scroll_widget
    local page = sw and sw.htmlbox_widget
    if page and page._render then -- its white page takes the window's color
        local render = page._render
        function page:_render()
            local new = not self.bb
            render(self)
            if new and self.bb then
                self.bb:multiplyRectRGB(0, 0, self.bb:getWidth(), self.bb:getHeight(), tone("paper"))
            end
        end
        if page.freeBb then page:freeBb() end
    end
    if find and sw and sw.v_scroll_bar then
        sw.v_scroll_bar.paintTo = function() end -- the pager says where the text is
        local scrolled = sw.scroll_callback
        sw.scroll_callback = function(...)
            if scrolled then scrolled(...) end
            updatePager(viewer)
        end
        updatePager(viewer)
    end
end

package.loaded.fern_fields = F
return F
