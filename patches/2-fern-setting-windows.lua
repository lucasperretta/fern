-- Settings opened from the panel, a gesture or an attached keyboard.
-- The native providers still own the clock, sleep, power and gesture bindings.
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local ok, W = pcall(function() return package.loaded.fern_window or dofile(dir .. "FernWindow.lua") end)
if not ok or not W or not W.frame then return end
local UI = require("ui/uimanager")
local Screen = require("device").screen
local _ = require("gettext")
local S = {}

-- Keep the provider's translated title when the shorter one is absent.
local function heading(original, short)
    local text, provider = _(short), _(original)
    if text == short and provider ~= original then return provider end
    return text
end

local function cancel(run)
    return { id = "cancel", label = _("Cancel"), cancel = true, run = run }
end

-- The plugin pauses automatic sleep before it asks. Dismissing the
-- question must release only the temporary pause, never an active hold.
function S.keep(o)
    -- In this three-way question the provider puts Turn off in the
    -- cancel slot. Only an explicit tap on that action changes the schedule.
    local other = o.other_buttons and o.other_buttons[1]
    if o.text == _("Night mode") and o.ok_text == _("Turn on") and o.cancel_text == _("Turn off")
            and other and #other == 1 and other[1].text == _("Cancel") and #o.other_buttons == 1
            and o.ok_callback and o.cancel_callback and not other[1].callback then
        return W.frame{ title = o.text, actions = { cancel(),
            { id = "off", label = o.cancel_text, run = o.cancel_callback },
            W.primary(o.ok_text, o.ok_callback) } }
    end
    if o.ok_text ~= _("Stay alive") or o.cancel_text ~= _("Close") or o.other_buttons
            or type(o.ok_callback) ~= "function" or type(o.cancel_callback) ~= "function" then return end
    local share = require("pluginshare")
    if share.keepalive then
        return W.frame{ title = _("Turn off Keep alive?"),
            body = _("The Kobo can sleep automatically again."),
            actions = { cancel(), W.primary(_("Turn off"), o.cancel_callback) } }
    end
    return W.frame{ title = _("Keep the Kobo awake?"),
        body = _("The Kobo won’t sleep until you turn this off."),
        actions = { cancel(o.cancel_callback), W.primary(o.ok_text, o.ok_callback) },
        onClose = function(reason)
            -- The book and its menu may already be gone. No menu callback.
            if reason ~= "primary" and not share.keepalive then share.pause_auto_suspend = false end
        end }
end

-- Selecting a warning policy is a draft. Only Apply may call its provider.
function S.night(o)
    local rows = o.radio_buttons
    if o.title_text ~= _("Night mode changed") or type(rows) ~= "table" or #rows ~= 4
            or type(o.callback) ~= "function" or o.extra_callback or o.close_callback or o.cancel_callback then return end
    local selected = 1
    for i, row in ipairs(rows) do
        if #row ~= 1 or type(row[1].provider) ~= "function" or row[1].enabled == false then return end
        if row[1].checked then selected = i end
    end
    local function body(win, x, y, w, m, room)
        local top = y
        local info = win:box(_("Auto warmth might change it again."), m.text, w-16)
        win:place(info, x+8, y+30)
        y = y + 40 + info:getSize().h
        for i, row in ipairs(rows) do
            local active = selected == i
            local text = i == 4 and _("Stop Auto warmth from changing Night mode") or row[1].text
            local box = win:box(text, m.text, w-78, { bg = active and "warning" or "paper" })
            local h = math.max(107, box:getSize().h + 28)
            if active then
                win:rect(x-20, y, w+40, h, "warning")
                win:icon(dir.."kobo-menu-icons/ink/check.svg", 44, x+w-52, y+(h-44)/2, "selection")
            end
            win:place(box, x+8, y+(h-box:getSize().h)/2)
            win:target("answer"..i, x-20, y, w+40, h, function()
                if selected ~= i then selected = i; win:refresh() end
            end)
            y = y + h
            if i < #rows then win:rect(x, y, w, m.line, "rule"); y = y + m.line end
        end
        assert(y-top <= room, "Auto warmth choices need more space")
        return y-top
    end
    return W.frame{ title = o.title_text, buildBody = body, actions = {
        cancel(), W.primary(_("Apply"), function() o.callback(rows[selected][1]) end),
    } }
end

-- The plugin attaches onMultiswipe after construction. Keep that method,
-- its raw directions, duplicate checks and live submenu rebuild. It closes
-- the recorder itself only after a successful Save.
function S.recorder(o)
    if o.title ~= _("Multiswipe recorder") or o.input_hint ~= _("Make a multiswipe gesture") then return end
    local keys = o.buttons[1]
    if #o.buttons ~= 1 or #keys ~= 2 or keys[1].id ~= "close" or not keys[2].is_enter_default
            or type(keys[1].callback) ~= "function" or type(keys[2].callback) ~= "function" then return end
    local directions = ""
    local win = W.frame{ title = o.title, buildBody = function(v, x, y, w, m, room)
        local hint = v:box(_("Swipe anywhere on the screen."), m.text, w-16, { fg = "muted" })
        v:place(hint, x+8, y+30)
        local top = hint:getSize().h + 80
        local arrows = v:box(directions, 72, w, { align = "center" })
        arrows = v:limitText(arrows, room-top-50)
        v:place(arrows, x, y+top)
        return top + math.max(90, arrows:getSize().h) + 50
    end, actions = { cancel(), W.primary(keys[2].text, nil, function() return directions ~= "" end) } }
    local activate, gesture = win.activate, win.onGesture
    function win:activate(id, held)
        if id ~= "primary" then return activate(self, id, held) end
        if not self.closed and not held and self._raw_multiswipe then keys[2].callback() end
        return true
    end
    function win:onGesture(ev)
        if ev.ges == "multiswipe" and self.onMultiswipe then
            if not self.closed then self:onMultiswipe(nil, ev) end
            return true
        end
        return gesture(self, ev)
    end
    local arrows = { ["➡"]="→", ["⬅"]="←", ["⬆"]="↑", ["⬇"]="↓",
        ["⬈"]="↗", ["⬉"]="↖", ["⬊"]="↘", ["⬋"]="↙" }
    function win:setInputText(text)
        directions = text:gsub("%S+", arrows):gsub(" ", "   ")
        self:refresh()
    end
    function win:onBack()
        if not self.closed then keys[1].callback() end
        return true
    end
    return win
end

function S.overview(o)
    local nav = package.loaded.fern_navigation
    if not nav or not nav.View or (o.title ~= _("Gestures in reader") and o.title ~= _("Gestures in file browser"))
            or o.value_overflow_align ~= "right" or o.close_callback then return end
    local title = o.title == _("Gestures in reader") and _("Gestures in a book") or o.title
    return nav.View:new{ full = true, spec = { title = title, list = function(v, x, w)
        local rows = {}
        for i, pair in ipairs(o.kv_pairs) do
            if pair[2] == " " and not pair.callback then
                rows[i] = v:section(pair[1], x, w)
            else
                local detail
                if v:lines(pair[2], 31, w-16, 4) > 3 or v:lines(pair[1], 38, w-16, 3) > 2 then
                    detail = function()
                        UI:show(require("ui/widget/textviewer"):new{ title = pair[1], text = pair[2] })
                    end
                end
                rows[i] = v:row({ id = "gesture"..i, text = pair[1], sub = pair[2],
                    rule = not pair.separator, run = pair.callback or detail, hold = detail }, x, w)
            end
        end
        return rows, { "list", _("No gestures assigned") }
    end } }
end

function S.coordinate(text, low, high)
    text = text:gsub("−", "-"):gsub(",", ".")
    if not text:match("^%s*[+-]?%d*%.?%d+%s*$") then return end
    local n = tonumber(text)
    if n and n >= low and n <= high then return n end
end

function S.pair(o)
    if o.title_text == _("Battery level alert thresholds") then
        o.title_text = heading("Battery level alert thresholds", "Battery alert levels")
        -- Each tap rebuilds both pickers. Constrain the next edit to the
        -- current draft, even after number entry or restoring the defaults.
        local update, apply = require("ui/widget/doublespinwidget").update, o.callback
        function o:update(low, high)
            low, high = low or self.left_value, high or self.right_value
            if low > high then
                if high == self.left_max then low = high else high = low end
            end
            self.left_max, self.right_min = high, low
            return update(self, low, high)
        end
        o.callback = function(low, high)
            if low <= high then return apply(low, high) end
        end
    elseif o.title_text ~= _("Sleep screen flashes") and o.title_text ~= _("Portrait mosaic mode")
            and o.title_text ~= _("Landscape mosaic mode") then
        return S.coordinates(o)
    end
    o.left_precision, o.right_precision = o.left_precision or "%d", o.right_precision or "%d"
    o.cancel_text, o.ok_text = _("Cancel"), _("Set")
end

function S.coordinates(o)
    if o.title_text ~= _("Set location") or o.left_text ~= _("Latitude") or o.right_text ~= _("Longitude")
            or type(o.callback) ~= "function" or o.extra_callback or o.cancel_callback or o.close_callback then return end
    local Multi = require("ui/widget/multiinputdialog")
    local form, closed
    local function close()
        if not closed then UI:close(form) end
    end
    -- Both coordinates are committed together. Do not put an older pair
    -- back after another window has changed or removed either setting.
    local function current()
        return G_reader_settings:readSetting("autowarmth_latitude"),
            G_reader_settings:readSetting("autowarmth_longitude")
    end
    local original_lat, original_lon = current()
    local function canSave()
        if closed or not form then return false end
        local lat, lon = current()
        if lat ~= original_lat or lon ~= original_lon then return false end
        local fields = form:getFields()
        return S.coordinate(fields[1], o.left_min, o.left_max) ~= o.left_value
            or S.coordinate(fields[2], o.right_min, o.right_max) ~= o.right_value
    end
    local function save()
        if not canSave() then return end
        local fields = form:getFields()
        local lat = S.coordinate(fields[1], o.left_min, o.left_max)
        local lon = S.coordinate(fields[2], o.right_min, o.right_max)
        if not lat or not lon then
            return W.notice{ text = not lat and _("Latitude must be between −90 and 90.")
                or _("Longitude must be between −180 and 180.") }
        end
        close()
        o.callback(lat, lon)
    end
    form = Multi:new{ title = heading("Set location", "Coordinates"), fields = {
        { description = o.left_text, text = tostring(o.left_value), input_type = "number" },
        { description = o.right_text, text = tostring(o.right_value), input_type = "number" },
    }, buttons = {{ { text = _("Cancel"), id = "close", callback = close },
        { text = _("Save"), id = "save", enabled = false, enabled_func = canSave,
            is_enter_default = true, callback = save } }} }
    local function watch()
        for _, field in ipairs(form.input_fields or {}) do
            local edit = field.edit_callback
            field.edit_callback = function(...)
                if edit then edit(...) end
                local button = form.button_table:getButtonById("save")
                local enabled = canSave()
                if button and button.enabled ~= enabled then
                    button:enableDisable(enabled)
                    UI:setDirty(form, "ui", button.dimen)
                end
            end
        end
    end
    watch()
    local shown, done, init = form.onShow, form.onCloseWidget, form.init
    function form:init(...)
        init(self, ...)
        watch()
    end
    function form:onShow()
        shown(self)
        self:onShowKeyboard()
    end
    function form:onCloseWidget()
        closed = true
        return done(self)
    end
    return form
end

-- Keep the actual date pickers together: they adjust February as the month
-- and year change. Sleep timeouts can also be days/hours or minutes/seconds.
local function labelTime(clock)
    local column = clock.date_frame and clock.date_frame[1]
    local center = column and column[2]
    local group = center and center[1]
    if not group or not group.resetLayout or not column.resetLayout then return end
    local names = { year = _("Year"), month = _("Month"), day = clock.year and _("Day") or _("Days"),
        hour = _("Hours"), min = _("Minutes"), sec = _("Seconds") }
    local fields = {}
    for _, key in ipairs{ "year", "month", "day", "hour", "min", "sec" } do
        if clock[key] then
            local picker = clock[key.."_widget"]
            if group[2*#fields+1] ~= picker then return end
            fields[#fields+1] = { picker, names[key] }
        end
    end
    if #fields < 2 or #group ~= #fields*2-1 then return end
    local Vertical = require("ui/widget/verticalgroup")
    local Text = require("ui/widget/textwidget")
    local Font = require("ui/font")
    local face = Font:getFace("tfont", math.floor(3800 / Screen:scaleBySize(100)))
    local h = center.dimen.h + 60
    if column:getSize().h + 110 > Screen:getHeight() then return end
    for i, field in ipairs(fields) do
        group[2*i-1] = Vertical:new{
            Text:new{ text = field[2], face = face, max_width = field[1]:getSize().w }, field[1] }
    end
    group:resetLayout()
    center.dimen.h = h
    column:resetLayout()
end

local function adjust(name, fn)
    local found, class = pcall(require, "ui/widget/"..name)
    if not found or not class.new or rawget(class, "_fern_settings") then return end
    local native = class.new
    class._fern_settings = true
    function class:new(o, ...)
        if self == class and type(o) == "table" and not o._plugin_chrome then
            local complete, result = pcall(fn, o)
            if complete and result then return result end
            if not complete then require("logger").warn("Fern settings:", name, result) end
        end
        return native(self, o, ...)
    end
end

adjust("keyvaluepage", S.overview)
adjust("confirmbox", S.keep)
adjust("radiobuttonwidget", S.night)
adjust("doublespinwidget", S.pair)
adjust("inputdialog", function(o)
    if o.title == _("'Exit sleep screen' message") then o.title = heading("'Exit sleep screen' message", "Exit message")
    elseif o.title == _("Enter action name") then o.title = heading("Enter action name", "Action name")
    elseif o.title == _("Location name") and o.buttons and o.buttons[1] and o.buttons[1][2]
            and o.buttons[1][2].text == _("OK") then o.buttons[1][2].text = _("Save")
    else return S.recorder(o) end
end)
adjust("multiinputdialog", function(o)
    if o.title == _("Enter a custom text") and o.fields and #o.fields == 2 then
        o.title = heading("Enter a custom text", "Custom text")
        local keys = o.buttons and o.buttons[1]
        if keys and #keys == 3 and keys[1].id == "close" and keys[2].text == _("Info") then
            keys[1], keys[2] = keys[2], keys[1]
        end
        o.fields[1].description, o.fields[2].description = _("Text"), heading("Number of repetitions:", "Repetitions")
    end
end)
adjust("spinwidget", function(o)
    if o.title_text == _("Set custom screen DPI") then
        o.title_text, o.info_text = heading("Set custom screen DPI", "Custom screen DPI"), _("Restart Fern to see the change.")
    elseif o.title_text == _("Set maximum stretch limit") then o.title_text = heading("Set maximum stretch limit", "Stretch limit")
    elseif o.title_text == _("Container opacity") then o.title_text = heading("Container opacity", "Message opacity")
    elseif o.title_text == _("Item font size") and o.value_min == 8 and o.value_max == 36 then
        o.title_text = heading("Item font size", "Footer text size")
    elseif o.title_text == _("Increase frontlight brightness") then
        o.title_text = heading("Increase frontlight brightness", "Increase brightness by")
    elseif o.value and o.title_text == require("ffi/util").template(_("Books per row (%1)"), o.value) then
        o.title_text = _("Books per row")
    elseif o.title_text ~= _("Double tap interval") and o.title_text ~= _("Dim to percentage")
            and o.title_text ~= _("Altitude") then return end
    o.precision = o.precision or "%d"
    o.cancel_text, o.ok_text = _("Cancel"), _("Set")
end)
adjust("numberpickerwidget", function(o)
    local clock = o.show_parent
    if clock and clock._fern_unpadded then
        o.precision = o.precision or "%d"
        if clock._fern_stop_at_limits then o.wrap = false end
    end
end)
adjust("datetimewidget", function(o)
    if o.ok_text ~= _("Set timeout") and o.title_text ~= _("Set date") and o.title_text ~= _("Set time") then return end
    if o.title_text == _("Timeout for autosuspend") then o.title_text = heading("Timeout for autosuspend", "Automatic sleep") end
    o._fern_unpadded = true
    o._fern_stop_at_limits = o.ok_text == _("Set timeout") or o.title_text == _("Set date")
    o.cancel_text, o.ok_text = _("Cancel"), _("Set")
    local make = require("ui/widget/datetimewidget").createLayout
    if type(make) ~= "function" or o.createLayout then return end
    function o:createLayout(...)
        make(self, ...)
        labelTime(self)
    end
end)

-- Show bottom menu. Keep native widgets, gesture ranges and focus order.
-- ConfigDialog rebuilds its rows on a tab change. The progress buttons
-- are also recreated after each choice.
local function progressStyle(item, F, m)
    local index = 0
    item.buttonprogress_frame.background = F.tone("paper")
    for _, child in ipairs(item.buttonprogress_content) do
        local button = child.frame and child or child[1]
        if button and button.frame then
            local preset = button.text == ""
            if preset then index = index + 1 end
            local frame = button.frame
            frame.invert = false
            frame.radius = math.min(m.corner, math.floor(button.width / 4))
            frame.background = F.tone(button.preselect and "fill" or "paper")
            frame.color = F.tone(preset and index == item.default_position and "ink" or "step", true)
        end
    end
end

-- Native icons are cached on white. Let the paper and active tab show through.
local function transparent(icon)
    if icon and not icon.alpha then
        icon:free()
        icon.alpha = true
    end
end

local function styleOption(item, F, m)
    if item.toggle_content then
        item.fgcolor, item.bgcolor = F.tone("fill"), F.tone("paper")
        item.toggle_frame.background, item.toggle_frame.color = item.bgcolor, F.tone("edge", true)
        item.toggle_frame.radius = m.corner
        for _, line in ipairs(item.toggle_content) do
            for _, cell in ipairs(line) do cell.radius = m.corner - m.line end
        end
        item:update()
    elseif item.buttonprogress_content then
        local update = item.update
        function item:update(...)
            update(self, ...)
            progressStyle(self, F, m)
        end
        progressStyle(item, F, m)
    elseif item.underline_container then
        -- The provider uses the underline to record selection or focus.
        transparent(item.icon)
        local white = require("ffi/blitbuffer").COLOR_WHITE
        local paint = item.paintTo
        function item:paintTo(bb, x, y)
            local line = self.underline_container
            local color = line.color
            local active = color ~= white
            if active then F.draw(bb, x, y, self.dimen.w, self.dimen.h, "tint", m.corner) end
            line.color = F.tone(active and "selection" or "paper", true)
            paint(self, bb, x, y)
            line.color = color
        end
    end
end

local function styleBottom(dialog)
    local F = package.loaded.fern_fields
    if not F or not F.draw or not F.tone then return end
    local m = W.metrics()
    local panel, tabs = dialog.config_panel, dialog.config_menubar
    local rows = panel[1][1]
    local left = require("ui/widget/container/leftcontainer").paintTo
    local paper = F.tone("paper")
    dialog.dialog_frame.background, dialog.dialog_frame.color = paper, F.tone("edge", true)
    panel.background, tabs.background = paper, paper
    for i = 2, #rows - 1 do
        local row = rows[i]
        if #row > 1 then
            row[1][1].frame.background = paper
            row[1].paintTo = function(label, bb, x, y)
                local pad = math.min(m.corner, math.max(0, label.dimen.w - label[1]:getSize().w))
                left(label, bb, x + pad, y)
            end
        end
        for _, item in ipairs(row[#row][1]) do styleOption(item, F, m) end
        if i < #rows - 1 then
            local paint = row.paintTo
            function row:paintTo(bb, x, y)
                paint(self, bb, x, y)
                local size = self:getSize()
                F.draw(bb, x + m.corner, y + size.h - m.line, size.w - 2*m.corner, m.line, "rule")
            end
        end
    end
    -- Reuse the real IconButtons so taps and key focus follow their new positions.
    local mirrored = require("ui/bidi").mirroredUILayout()
    for _, icon in ipairs(tabs.menu_items) do
        transparent(icon.image)
        icon.allow_flash = false
    end
    tabs[1].paintTo = function(strip, bb, x, y)
        local size, icons = strip:getSize(), tabs.menu_items
        local slot = size.w / #icons
        F.draw(bb, x, y, size.w, m.line, "edge")
        for i, icon in ipairs(icons) do
            local center = math.floor(x + slot * ((mirrored and #icons+1-i or i) - 0.5))
            local box = icon:getSize()
            if i == dialog.panel_index then
                local width = math.floor(slot) - 2*m.corner
                F.draw(bb, center - math.floor(width/2), y+3*m.line, width, size.h-5*m.line, "tint", m.corner)
                F.draw(bb, center - math.floor(width/2), y, width, 2*m.line, "selection")
            end
            icon:paintTo(bb, center - math.floor(box.w/2), y + math.floor((size.h-box.h)/2))
        end
    end
end

adjust("configdialog", function(o)
    local update = require("ui/widget/configdialog").update
    if not o.covers_footer or not o.config_options or type(update) ~= "function" or o.update then return end
    function o:update(...)
        update(self, ...)
        styleBottom(self)
    end
end)
return S
