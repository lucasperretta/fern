-- The UI manager, on a clock that only moves when the test says so.
-- Default: a recorder that takes plain tables as widgets (recorder.lua). ui = "stock": stock's own UIManager,
-- for tests with real widgets. Both answer the same helpers:
--   ui.windows()       what is shown, bottom first       ui.shown(text)  is a window with that text shown
--   ui.tick()          run what is due now               ui.advance(s)   move the clock, running tasks on time
--   ui.reset()         forget windows, tasks, records    ui.refreshes    every setDirty call; ui.events every broadcast
--   ui.wait(done, s)   let real time pass (process.lua), on the same clock, until done() is true: tasks run
--                      when they fall due; an error after s seconds (10)
return function(T)
    return function(k, o)
        local manager = o.ui == "stock" and require("ui/uimanager") or T.use("recorder")(k)
        package.loaded["ui/uimanager"] = manager
        local ui = { manager = manager, refreshes = {}, events = {} }
        local setDirty = manager.setDirty
        function manager.setDirty(self, widget, mode, region, ...)
            ui.refreshes[#ui.refreshes + 1] = { widget = widget, mode = mode, region = region }
            return setDirty(self, widget, mode, region, ...)
        end
        local broadcastEvent = manager.broadcastEvent
        function manager.broadcastEvent(self, event)
            ui.events[#ui.events + 1] = event
            return broadcastEvent(self, event)
        end
        function ui.windows()
            local list = {}
            for i, window in ipairs(manager._window_stack) do list[i] = window.widget end
            return list
        end
        function ui.shown(text)
            for _, widget in ipairs(ui.windows()) do if widget.text == text then return true end end
            return false
        end
        function ui.tick() manager:_checkTasks() end
        function ui.advance(seconds)
            assert(not o.now, "ui.advance moves the test's own clock, and this test brought another")
            local stop = k.clock + seconds * 1000000
            while true do
                local task = manager._task_queue[#manager._task_queue]
                if not task or task.time > stop then break end
                k.clock = math.max(k.clock, task.time)
                manager:_checkTasks()
            end
            k.clock = math.max(k.clock, stop)
        end
        function ui.wait(done, seconds)
            local process = T.use("process")
            local last = process.now()
            local stop = last + (seconds or 10) * 1000000
            while not done() do
                if not o.now then -- the test's own clock goes on with the time that passes here
                    local now = process.now()
                    k.clock, last = k.clock + now - last, now
                end
                manager:_checkTasks()
                if not done() then
                    assert(process.now() < stop, "timed out waiting")
                    process.usleep(2000)
                end
            end
        end
        function ui.reset()
            for _, list in ipairs({ manager._window_stack, manager._task_queue, ui.refreshes, ui.events, k.screen_refreshes }) do
                for i = #list, 1, -1 do list[i] = nil end
            end
            manager.silent_mode = nil
            if o.ui == "stock" then -- and the repaints it had not made yet
                manager._dirty, manager._refresh_stack, manager._refresh_func_stack, manager.refresh_count = {}, {}, {}, 0
            end
        end
        return ui
    end
end
