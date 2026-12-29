-- Stock UIManager's input turn, with a display and prequeued key at the device edge.
-- The task and widget recorder is the same one used by the Wi-Fi host tests.
return function(T)
    local process = T.use("process")
    local Event = require("ui/event")
    local k = T.k
    local stock = dofile(T.stock() .. "/frontend/ui/uimanager.lua")
    local function noop() end

    return function(trigger, label, sample)
        local event = Event:new("KeyPress", { key = "LPgFwd" })
        local key_ms, repaint_ms, began
        local queue = k.ui.manager
        local input = {
            _checkTasks = function() return queue:_checkTasks() end,
            _window_stack = { true }, _zeromqs = {},
            _repaint = function() repaint_ms = (process.now() - began) / 1000 end,
            _standbyTransition = noop,
            event_hook = stock.event_hook,
            handleInputEvent = stock.handleInputEvent,
            processZMQs = stock.processZMQs,
            event_handlers = { __default__ = function(delivered)
                assert(delivered == event, "the queued forward page button reached input dispatch")
                key_ms = (process.now() - began) / 1000
            end },
        }
        local old_wait = rawget(k.device.input, "waitEvent")
        k.device.input.waitEvent = function() return { event } end
        local original_open = io.open
        local reads = 0
        io.open = function(path, mode)
            if not mode or mode:sub(1, 1) == "r" then reads = reads + 1 end
            return original_open(path, mode)
        end
        collectgarbage("collect")
        collectgarbage("stop")
        local heap, redraws = collectgarbage("count"), #k.ui.refreshes
        began = process.now()
        trigger()
        stock.handleInput(input)
        local growth = collectgarbage("count") - heap
        collectgarbage("restart")
        io.open = original_open
        k.device.input.waitEvent = old_wait
        print(("%s %d: forward dispatch %.3f ms, repaint phase %.3f ms, %d read opens, %.1f KiB Lua heap growth, %d dirty calls")
            :format(label, sample, assert(key_ms), assert(repaint_ms), reads, growth, #k.ui.refreshes - redraws))
        return key_ms
    end
end
