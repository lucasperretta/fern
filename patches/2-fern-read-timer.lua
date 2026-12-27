--[[
Reading timer's windows in Fern's design: Alarm, Interval and the question when an interval ends.

The stock plugin keeps the timer, its settings, its messages and every callback. It builds these
three windows from two widgets, and this patch hands it Fern's window in their place. Without
Fern's shared parts, or after a fault, the stock window opens. The plugin's texts get Fern's name
for it. Remove this file to go back.
]]
local dir = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local has_hook, hooks = pcall(require, "userpatch")
local loaded, W, N = pcall(function()
    return package.loaded.fern_window or dofile(dir .. "FernWindow.lua"),
        package.loaded.fern_number or dofile(dir .. "FernNumber.lua")
end)
if not (has_hook and type(hooks.registerPatchPluginFunc) == "function" and loaded and W and N) then return end

local Font = require("ui/font")
local Screen = require("device").screen
local Box = require("ui/widget/textboxwidget")
local Text = require("ui/widget/textwidget")
local logger = require("logger")
local _ = require("gettext")
local N_ = _.ngettext
local T = require("ffi/util").template
local floor, max, min = math.floor, math.max, math.min

local CHOICES, LONGEST = { 15, 30, 60 }, 23 * 60 + 59

local function points(px) return max(8, floor(px * 100 / Screen:scaleBySize(100) + 0.5)) end

local function length(minutes)
    if minutes >= 60 and minutes % 60 == 0 then return T(_("%1 h"), minutes / 60) end
    return T(_("%1 min"), minutes)
end

local function button(win, id, label, x, y, w, h, o)
    local active = o.enabled ~= false
    if o.on then win:rect(x, y, w, h, "warning", 18) end
    win:rect(x, y, w, h, o.on and "accent" or active and "edge" or "rule", 18, o.on and 6 or 3)
    local box = win:box(label, o.size, w - 20, { align = "center", bold = o.on,
        fg = active and "ink" or "disabled", bg = o.on and "warning" or "paper" })
    win:place(box, x + 10, y + (h - box:getSize().h) / 2)
    win:target(id, x, y, w, h, o.run, active, o.hold)
end

-- One number with − and +. A tap on the number opens Fern's number window.
-- f: { id, label, get, set, min, max, wrap, hold, format, width, button, gap }
local function stepper(win, f, cx, y, m)
    local value, shown = f.get(), f.format(f.get())
    local label = Text:new{ text = shown, face = Font:getFace("NotoSerif-Bold.ttf", points(m.pairText)) }
    local width = max(f.width, label:getSize().w + 8)
    label:free()
    local left = cx - floor(width / 2)
    local function to(delta)
        local n = value + delta
        if f.wrap then return (n - f.min) % (f.max - f.min + 1) + f.min end
        return max(f.min, min(f.max, n))
    end
    local function change(delta)
        return function()
            f.set(to(delta))
            win:refresh()
        end
    end
    for _i, sign in ipairs({ -1, 1 }) do
        local x = sign < 0 and left - f.gap - f.button or left + width + f.gap
        button(win, (sign < 0 and "minus:" or "plus:") .. f.id, sign < 0 and "−" or "+", x, y, f.button, 104,
            { size = m.digit, enabled = to(sign) ~= value, run = change(sign), hold = change(sign * f.hold) })
    end
    local number = win:box(shown, m.pairText, width, { serif = true, align = "center" })
    win:place(number, left, y + (104 - number:getSize().h) / 2)
    win:target("value:" .. f.id, left, y, width, 104, function()
        N.edit({ label = f.label, get = f.get, min = f.min, max = f.max, set = function(n)
            if win.closed then return end
            f.set(n)
            win:refresh()
        end }, win)
    end)
end

-- The switches the plugin adds below the numbers. Each keeps its own callback.
local function switches(win, list, x, y, width)
    for i, check in ipairs(list) do
        local top = y + (i - 1) * 88
        win:icon(dir .. "kobo-menu-icons/ink/" .. (check.checked and "boxcheck" or "box") .. ".svg", 50, x + 8, top + 19, "accent")
        local face = Font:getFace("cfont", points(38))
        -- At most two lines, which a row of 88 has room for.
        local text = Box:new{ text = check.text, face = face, width = width - 88, line_height = 0.2,
            height = 2 * floor(1.2 * face.size + 0.5), height_adjust = true, height_overflow_show_ellipsis = true,
            fgcolor = win:color("ink"), bgcolor = win:color("paper") }
        win:place(text, x + 80, top + (88 - text:getSize().h) / 2)
        win:target("switch:" .. i, x, top, width, 88, function()
            check.checked = not check.checked
            check.callback()
            win:refresh()
        end)
    end
    return #list * 88
end

-- s is what the plugin asks the stock time window for. Only an interval names its longest hours.
local function timeWindow(s)
    local interval = s.hour_max ~= nil
    local hour, minute = s.hour or 0, s.min or 0
    local list, total = {}, min(LONGEST, hour * 60 + minute)
    if total == 0 then total = 30 end
    local function body(win, x, y, width, m)
        local h
        if interval then
            local each = floor((width - 32) / 3)
            for i, choice in ipairs(CHOICES) do
                button(win, "preset:" .. choice, length(choice), x + (i - 1) * (each + 16), y + 30, each, 90,
                    { size = 35, on = choice == total, run = function()
                        if choice == total then return end
                        total = choice
                        win:refresh()
                    end })
            end
            stepper(win, { id = "interval", label = s.title_text, min = 1, max = LONGEST, hold = 10,
                get = function() return total end, set = function(n) total = n end,
                format = function(n) return T(_("%1 min"), n) end, width = 210, button = 112, gap = 34 },
                x + floor(width / 2), y + 154, m)
            h = 292
        else
            local half = floor(width / 2)
            for i, f in ipairs({
                { id = "hours", label = _("Hours"), max = 23, hold = 4,
                    get = function() return hour end, set = function(n) hour = n end },
                { id = "minutes", label = _("Minutes"), max = 59, hold = 10,
                    get = function() return minute end, set = function(n) minute = n end },
            }) do
                f.min, f.wrap, f.width, f.button, f.gap = 0, true, 104, 96, 18
                f.format = function(n) return string.format("%02d", n) end
                local left = x + (i - 1) * half
                local label = win:box(f.label, m.text, half - 12, { bold = true, align = "center" })
                win:place(label, left + 6, y + 26)
                stepper(win, f, left + floor(half / 2), y + 110, m)
            end
            h = 248
        end
        return h + switches(win, list, x, y + h, width)
    end
    local win = W.frame{ title = s.title_text, icon = dir .. "kobo-menu-icons/ink/timer.svg", buildBody = body,
        onClose = function() for _i, check in ipairs(list) do check:free() end end,
        actions = {
            { label = _("Cancel"), cancel = true, id = "cancel" },
            W.primary(s.ok_text, function()
                if interval then hour, minute = floor(total / 60), total % 60 end
                s.callback({ hour = hour, min = minute })
            end),
        } }
    -- What the plugin calls to add its switches before it shows the window.
    function win:getAddedWidgetAvailableWidth() return self.dimen.w end
    function win:addWidget(check)
        list[#list + 1] = check
        self:layout()
    end
    return win
end

local function endQuestion(s)
    local timer = hooks.getUpValue(s.ok_callback, "self")
    local minutes = timer and floor((timer.last_interval_time or 0) / 60) or 0
    local title, more = s.text:match("^([^\n]*)\n*(.*)$")
    local set = minutes > 0 and T(N_("You set this timer 1 minute ago.", "You set this timer %1 minutes ago.", minutes), minutes)
    if more ~= "" then set = set and more .. "\n\n" .. set or more end
    return W.frame{ title = title, body = set or nil, actions = {
        { label = s.ok_text, id = "repeat", run = s.ok_callback },
        -- Closing the window any other way is Done too, as in the stock question.
        { label = s.cancel_text, id = "done", primary = true, cancel = true, run = s.cancel_callback },
    } }
end

-- Put Fern's window where the plugin's own file asks for a stock widget.
local function replace(fn, name, build)
    local stock, index = hooks.getUpValue(fn, name)
    if type(stock) ~= "table" or not index then return end
    hooks.replaceUpValue(fn, index, setmetatable({ new = function(_class, spec)
        local ok, win = pcall(build, spec)
        if ok then return win end
        logger.warn("Fern Reading timer:", win)
        return stock:new(spec)
    end }, { __index = stock }))
end

-- The plugin's English texts that name it. A language that translates them keeps its own.
local NAMES = {
    ["Read timer"] = _("Reading timer"),
    ["Read timer (%1)"] = _("Reading timer (%1)"),
    ["Read timer: set alarm"] = _("Reading timer: set alarm"),
    ["Read timer: set interval"] = _("Reading timer: set interval"),
    ["Read timer: start"] = _("Reading timer: start"),
    ["Read timer: start if not running"] = _("Reading timer: start if not running"),
    ["Read timer: stop"] = _("Reading timer: stop"),
    ["on read timer expiry"] = _("on reading timer expiry"),
}
local function named(text) return NAMES[text] or text end

local function rename(plugin)
    local words, index = hooks.getUpValue(plugin.init, "_")
    if words then hooks.replaceUpValue(plugin.init, index, function(text) return named(words(text)) end) end
    -- The first book or Home listed the actions before this patch met the plugin.
    local actions = hooks.getUpValue(require("dispatcher").registerAction, "settingsList") or {}
    for _i, id in ipairs({ "show_alarm", "show_timer", "start_timer", "start_timer_not_running", "stop_timer" }) do
        if actions[id] then actions[id].title = named(actions[id].title) end
    end
end

-- Manage plugins, also while the plugin is off.
local PluginLoader = require("pluginloader")
local manage = PluginLoader.genPluginManagerSubItem
function PluginLoader:genPluginManagerSubItem(...)
    for _i, plugins in ipairs({ self:loadPlugins() }) do
        for _j, plugin in ipairs(plugins) do
            if plugin.name == "readtimer" then plugin.fullname = named(plugin.fullname) end
        end
    end
    return manage(self, ...)
end

local has_plugin, H = pcall(dofile, dir .. "FernPlugin.lua")
hooks.registerPatchPluginFunc("readtimer", function(plugin)
    local show = has_plugin and H.get(plugin, "onShowTimer")
    if not show or plugin.fern_windows or type(plugin.init) ~= "function" then return end
    plugin.fern_windows = true
    rename(plugin)
    replace(show, "DateTimeWidget", timeWindow)
    replace(plugin.init, "ConfirmBox", endQuestion)
end)
