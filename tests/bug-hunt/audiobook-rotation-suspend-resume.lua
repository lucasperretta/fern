-- Bug hunt reproduction (audiobook batch): a rotation shortly before sleep
-- restarts narration that onSuspend has paused and released.
--   main.lua:5594-5609  onSetRotationMode: pause, then scheduleIn(0.5) resume if paused
--   main.lua:4955-4991  onSuspend: pause + releasePausedPulse, _paused_by_suspend = true
--   mediasync.lua:1459  MediaSync:resume checks neither _bt_suspended nor _paused_by_suspend
-- On Kobo the Suspend event is broadcast and the kernel suspend only follows
-- suspend_wait_timeout (15 s) later (stock generic/device.lua:457-491), so the
-- 0.5 s task runs in between. The real plugin handlers run on a virtual clock;
-- MediaSync is a stand-in with the real state rules (pause/resume only from
-- PLAYING/PAUSED).
-- Run: luajit tests/bug-hunt/audiobook-rotation-suspend-resume.lua <audiobook fork>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir")
local noop = function() end

local now, tasks = 0, {}
local UI = {}
function UI:scheduleIn(delay, fn) tasks[#tasks + 1] = { at = now + delay, fn = fn } end
function UI:nextTick(fn) self:scheduleIn(0, fn) end
function UI:unschedule(fn)
    for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i) end end
end
function UI:setDirty() end
function UI:getTime() return now end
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

local Device = {
    isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end,
    screen = { getScreenMode = function() return "landscape" end, getWidth = function() return 1680 end,
        getHeight = function() return 1264 end, getRotationMode = function() return 1 end },
}
package.loaded['ui/uimanager'] = UI
package.loaded['ui/time'] = { to_ms = function(v) return v * 1000 end }
package.loaded['logger'] = setmetatable({}, { __index = function() return noop end })
package.loaded['device'] = Device
for _, k in ipairs({ 'ui/event', 'ui/geometry', 'ui/widget/infomessage' }) do package.loaded[k] = {} end
package.loaded['ui/widget/container/widgetcontainer'] = { extend = function(_, t) return t end }
package.loaded['audiobook_gettext'] = function(s) return s end
local original_dofile = dofile
dofile = function(path) if path:match('/utils.lua$') then return {} end return original_dofile(path) end
local Plugin = dofile(root .. '/main.lua')
-- init() normally assigns these shared upvalues.
for _, fn in ipairs({ Plugin.onSetRotationMode, Plugin.onSuspend }) do
    for i = 1, 60 do
        local name = debug.getupvalue(fn, i)
        if not name then break end
        if name == "UIManager" then debug.setupvalue(fn, i, UI) end
        if name == "Device" then debug.setupvalue(fn, i, Device) end
    end
end

local log = {}
local engine = { released = 0 }
function engine:releasePausedPulse() self.released = self.released + 1 end
local ms = { STATE = { PLAYING = "playing", PAUSED = "paused" }, state = "playing", media_engine = engine,
    playback_bar = { visible = true, onSetDimensions = noop } }
function ms:isPlaying() return self.state == "playing" end
function ms:isPaused() return self.state == "paused" end
function ms:pause() if self.state == "playing" then self.state = "paused"; log[#log + 1] = ("%.1f pause"):format(now) end end
function ms:resume() if self.state == "paused" then self.state = "playing"; log[#log + 1] = ("%.1f resume (spawns Pulse worker)"):format(now) end end

local plugin = setmetatable({ _init_ok = true, media_sync = ms,
    _closeHeadphonePicker = noop, _closeAudiobookStartNotice = noop, _cancelBluetoothWork = noop },
    { __index = Plugin })

plugin:onSetRotationMode()   -- t = 0.0: device turns while narration plays
advance(0.3)
plugin:onSuspend()           -- t = 0.3: power button / cover close
advance(1.0)                 -- KOReader keeps running tasks until the kernel suspend (15 s later)

print("events: " .. table.concat(log, "; ") .. "; releasePausedPulse calls: " .. engine.released)
local ok = ms.state ~= "playing"
print(ok and "PASS (bug not reproduced)"
    or "BUG REPRODUCED: narration is playing again after onSuspend paused and released it (_paused_by_suspend="
        .. tostring(plugin._paused_by_suspend) .. ", _media_was_playing=" .. tostring(plugin._media_was_playing) .. ")")
os.exit(ok and 0 or 1)
