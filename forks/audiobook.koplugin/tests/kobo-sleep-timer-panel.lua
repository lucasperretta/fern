-- The sleep timer picker as the Audio tab's Sleep timer row opens it (R18
-- U9, Fern round 4): it opens over the panel, and the panel's row shows the
-- result when it closes.
--   * no timer running: the picker has Set and Cancel only;
--   * a timer running: the picker also has "Stop timer", which closes it,
--     stops the timer at once, redraws the row ("Off") and offers the shared
--     Undo with the time left; the Undo puts the same end time back and the
--     row redraws again;
--   * Set starts the timer and redraws the row;
--   * a panel closed meanwhile is not redrawn;
--   * without Fern's Undo, Stop timer still stops (no question).
-- Usage: luajit tests/kobo-sleep-timer-panel.lua <audiobook.koplugin>
local root = assert(arg[1]) .. "/"
local noop = function() end
local clock = 1000000
local shown, closed, undos = {}, {}, {}
local on_screen = {}
local UI = {
    scheduleIn = noop, unschedule = noop, nextTick = noop, setDirty = noop,
    show = function(_, w) shown[#shown + 1] = w; on_screen[w] = true end,
    close = function(_, w) closed[#closed + 1] = w; on_screen[w] = nil end,
    isWidgetShown = function(_, w) return on_screen[w] == true end,
}
local widget = { new = function(_, o) return o end }
package.loaded.device = { isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end }
package.loaded.logger = setmetatable({}, { __index = function() return noop end })
package.loaded.audiobook_gettext = function(s) return s end
package.loaded["ui/widget/container/widgetcontainer"] = { extend = function(_, o) return o end }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/time"] = { now = function() return 0 end, s = function(s) return s end }
package.loaded["ui/widget/infomessage"] = widget
package.loaded["ui/widget/menu"] = widget
package.loaded["ui/widget/datetimewidget"] = widget
local function template(s, ...)
    local args = { ... }
    return (s:gsub("%%(%d)", function(i) return tostring(args[tonumber(i)]) end))
end
package.loaded["ffi/util"] = { template = template }
os.time = function() return clock end

local App = dofile(root .. "main.lua")
local function bind(fn, key, value)
    for i = 1, 80 do
        local name = debug.getupvalue(fn, i)
        if name == key then debug.setupvalue(fn, i, value); return end
        if not name then break end
    end
    error("missing test binding: " .. key)
end
-- Module locals set by Audiobook:init(); every function shares them.
bind(App._showSleepTimerDialog, "UIManager", UI)
bind(App._stopSleepTimerWithUndo, "T", template)

local store = {}
local plugin = setmetatable({
    getSetting = function(_, k, d) if store[k] == nil then return d end return store[k] end,
    setSetting = function(_, k, v) store[k] = v end,
}, { __index = App })

-- The panel: shown, and counting its in-place redraws.
local menu = { redraws = 0 }
function menu:updateItems() self.redraws = self.redraws + 1 end
on_screen[menu] = true

local Undo = { show = function(spec) undos[#undos + 1] = spec end }
package.loaded.kobo_undo = Undo

-- 1. No timer: Set and Cancel only.
plugin:_showSleepTimerDialog(menu)
local picker = shown[#shown]
assert(picker.title_text == "Sleep timer" and picker.extra_text == nil, "no Stop timer without a timer")
assert(picker.hour == 0 and picker.min == 15, "opens at the default 15 min")

-- 2. Set starts the timer and redraws the row.
-- (DateTimeWidget calls callback(self, self) with its own hour and min.)
picker.hour, picker.min = 0, 30
picker:callback(picker)
assert(plugin:getSleepTimerRemaining() == 30 * 60, "Set starts the timer")
assert(menu.redraws == 1, "the row redraws in place after Set")

-- 3. A running timer: Stop timer stops it at once, with the Undo.
clock = clock + 5 * 60
plugin:_showSleepTimerDialog(menu)
picker = shown[#shown]
assert(picker.extra_text == "Stop timer" and picker.hour == 0 and picker.min == 30,
    "a running timer: Stop timer, at the last value")
picker.extra_callback(picker)
assert(closed[#closed] == picker, "Stop timer closes the picker")
assert(plugin:getSleepTimerRemaining() == 0, "the timer stops at once")
assert(menu.redraws == 2, "the row redraws (Off)")
assert(#undos == 1 and undos[1].text == "Timer stopped · 25 min left", "the Undo says the time left: "
    .. tostring(undos[1] and undos[1].text))
undos[1].undo()
assert(plugin:getSleepTimerRemaining() == 25 * 60, "the Undo puts the same end time back")
assert(menu.redraws == 3, "the row redraws again after the Undo")

-- 4. The panel closed meanwhile: nothing redraws it.
on_screen[menu] = nil
plugin:_showSleepTimerDialog(menu)
shown[#shown].extra_callback(shown[#shown])
assert(menu.redraws == 3, "a closed panel is not redrawn")

-- 5. Without Fern's Undo: Stop timer still stops, with no question.
package.loaded.kobo_undo = nil
plugin:_startSleepTimer(20)
local count = #shown
plugin:_showSleepTimerDialog(nil)
shown[#shown].extra_callback(shown[#shown])
assert(#shown == count + 1 and plugin:getSleepTimerRemaining() == 0, "stopped, no confirmation shown")

print("Sleep timer picker over the panel: Set and Stop timer redraw the row, Undo puts the timer back: passed.")
