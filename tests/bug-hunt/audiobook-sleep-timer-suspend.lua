-- Bug hunt reproduction (audiobook batch): "Put device to sleep when timer
-- ends" calls the low-level Device:suspend() (main.lua:3661-3665) instead of
-- UIManager:suspend(). On Kobo, Device:suspend is only the kernel step
-- (stock frontend/device/kobo/device.lua:1361-1409); the normal path is
-- UIManager:suspend() -> Suspend event handler -> Device:onPowerEvent, which
-- broadcasts Suspend to every widget (including this plugin's onSuspend),
-- shows the screensaver, turns off Wi-Fi and the frontlight and only then
-- schedules Device:suspend.
-- Runs the real sleep-timer check on a virtual clock and records which path
-- it takes. Run: luajit tests/bug-hunt/audiobook-sleep-timer-suspend.lua <audiobook fork>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir")
local noop = function() end

local calls = {}
local now, tasks = 0, {}
local UI = {}
function UI:scheduleIn(delay, fn) tasks[#tasks + 1] = { at = now + delay, fn = fn } end
function UI:unschedule(fn) for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i) end end end
function UI:show() end
function UI:setDirty() end
function UI:suspend() calls[#calls + 1] = "UIManager:suspend (Suspend event, screensaver, then kernel)" end
local function advance(seconds)
    local stop = now + seconds
    while true do
        table.sort(tasks, function(a, b) return a.at < b.at end)
        local t = tasks[1]
        if not t or t.at > stop then break end
        table.remove(tasks, 1); now = t.at; t.fn()
    end
    now = stop
end
local Device = { isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end }
function Device:suspend() calls[#calls + 1] = "Device:suspend (kernel step only, no Suspend event)" end

package.loaded['ui/uimanager'] = UI
package.loaded['ui/time'] = { to_ms = function(v) return v * 1000 end }
package.loaded['logger'] = setmetatable({}, { __index = function() return noop end })
package.loaded['device'] = Device
for _, k in ipairs({ 'ui/event', 'ui/geometry' }) do package.loaded[k] = {} end
package.loaded['ui/widget/infomessage'] = { new = function(_, o) return o end }
package.loaded['ui/widget/container/widgetcontainer'] = { extend = function(_, t) return t end }
package.loaded['audiobook_gettext'] = function(s) return s end
local original_dofile = dofile
dofile = function(path) if path:match('/utils.lua$') then return {} end return original_dofile(path) end
local Plugin = dofile(root .. '/main.lua')
for i = 1, 60 do
    local name = debug.getupvalue(Plugin._scheduleSleepTimerCheck, i)
    if not name then break end
    if name == "UIManager" then debug.setupvalue(Plugin._scheduleSleepTimerCheck, i, UI) end
    if name == "Device" then debug.setupvalue(Plugin._scheduleSleepTimerCheck, i, Device) end
    if name == "InfoMessage" then debug.setupvalue(Plugin._scheduleSleepTimerCheck, i, package.loaded['ui/widget/infomessage']) end
end

local plugin_suspend_ran = false
local plugin = setmetatable({
    _sleep_timer_end = os.time(),
    getSetting = function(_, key, default) if key == "sleep_timer_suspend_device" then return true end return default end,
    _cancelSleepTimer = function(self) self._sleep_timer_end = nil end,
    stopReadAlong = noop,
    onSuspend = function() plugin_suspend_ran = true end,
}, { __index = Plugin })
plugin:_scheduleSleepTimerCheck()
advance(6)

print("suspend path taken: " .. (calls[1] or "none"))
local ok = calls[1] and calls[1]:find("^UIManager:suspend") ~= nil
print(ok and "PASS (bug not reproduced)"
    or "BUG REPRODUCED: the sleep timer bypassed the Suspend event (plugin onSuspend ran: "
        .. tostring(plugin_suspend_ran) .. ", no screensaver, no frontlight/Wi-Fi handling)")
os.exit(ok and 0 or 1)
