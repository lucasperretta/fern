-- Bug hunt reproduction (audiobook batch): the player's volume debounce
-- (audiobookplayer.lua:2696-2702) stores UIManager:scheduleIn's return value
-- as the timer handle, but stock UIManager:scheduleIn returns nothing
-- (frontend/ui/uimanager.lua:335-340). The handle is always nil, so no
-- earlier apply is ever cancelled. Every apply that sees a new level restarts
-- the Kobo decode pipeline (MediaEngine:setVolume -> forced seek,
-- mediaengine.lua:4337-4348).
-- Three page-button volume presses 0.5 s apart while narration plays should
-- give one apply (0.6 s after the last press). Runs the real
-- AudiobookPlayer:_applyVolume on a virtual clock with a stock-shaped
-- scheduleIn (no return value, unschedule by function).
-- Run: luajit tests/bug-hunt/audiobook-volume-debounce.lua <audiobook fork>
-- Fails on today's code (exit 1).
local root = assert(arg[1], "pass the audiobook fork dir")
local noop = function() end

local function class(base)
    local t = {}
    t.__index = t
    setmetatable(t, { __index = base })
    function t:extend(o) local c = class(self); for k, v in pairs(o) do c[k] = v end; return c end
    function t:new(o) o = setmetatable(o or {}, self); if o.init then o:init() end; return o end
    return t
end
local Widget = class()

local now, tasks = 0, {}
local UI = { event_handlers = {} }
function UI:scheduleIn(delay, fn) tasks[#tasks + 1] = { at = now + delay, fn = fn } end -- returns nothing, like stock
function UI:unschedule(fn) for i = #tasks, 1, -1 do if tasks[i].fn == fn then table.remove(tasks, i) end end end
function UI:setDirty() end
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

package.loaded["logger"] = setmetatable({}, { __index = function() return noop end })
package.loaded["device"] = { isKobo = function() return true end, isAndroid = function() return false end,
    isKindle = function() return false end, screen = { scaleBySize = function(_, n) return n end } }
package.loaded["ui/uimanager"] = UI
package.loaded["ui/size"] = { border = { thin = 1 }, padding = {} }
package.loaded["audiobook_gettext"] = function(s) return s end
package.loaded["ffi/util"] = { template = function(s) return s end }
package.loaded["ffi/blitbuffer"] = { COLOR_WHITE = 255 }
table.insert(package.loaders, function(name)
    if name:match("^ui/") then return function() return Widget end end
end)
local Player = dofile(root .. "/audiobookplayer.lua")

-- MediaEngine:setVolume restarts the pipeline whenever the level changed.
local engine_level, restarts, applies = 100, 0, 0
local bar = setmetatable({ volume_pct = 100, on_volume = function(pct)
    applies = applies + 1
    if pct ~= engine_level then engine_level = pct; restarts = restarts + 1 end
end }, { __index = Player })

bar:_applyVolume(-10); advance(0.5)
bar:_applyVolume(-10); advance(0.5)
bar:_applyVolume(-10); advance(2)

print(("3 presses 0.5 s apart: %d applies, %d pipeline restarts, final level %d%%"):format(applies, restarts, engine_level))
local ok = restarts == 1 and engine_level == 70
print(ok and "PASS (bug not reproduced)" or "BUG REPRODUCED: the debounce never cancelled an earlier apply")
os.exit(ok and 0 or 1)
